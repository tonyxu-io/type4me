import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController, StagedKeyboard {
    /// Made when the keyboard first comes up, not while it only loads.
    private var model: KeyboardModel?
    private var typing: TypingModel?
    private var host: UIHostingController<KeyboardRootView>?
    private var hostConstraints: [NSLayoutConstraint] = []
    private var probe: WindowProbe?
    /// Tells this controller's lines apart from an earlier or later one's.
    let instance = String(UUID().uuidString.prefix(4))
    /// When it was created, until it first appears.
    private var createdAt: ContinuousClock.Instant? = .now
    private(set) var presence = KeyboardPresence()
    private var timeline = KeyboardTimeline()
    private var heightConstraint: NSLayoutConstraint?
    private var heightKeeper = KeyboardHeightKeeper()
    private var restoring: Task<Void, Never>?
    /// What the system had made of the view just before it went into a window.
    private var sizeBeforeWindow: CGSize?
    private var sawField = false
    private var settling: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var loggedTurnedAway = false

    /// The system may load a keyboard it doesn't show, or not yet. Only the
    /// size is settled here; the keys wait for `prepare`.
    override func viewDidLoad() {
        super.viewDidLoad()
        // There is a mic on every layer, so the system needn't add its own.
        hasDictationKey = true
        fixHeight()
        timeline.reached(.loaded)
        self.probe?.removeFromSuperview()
        let probe = WindowProbe()
        self.probe = probe
        probe.onEnter = { [weak self] in self?.enteringWindow() }
        probe.onMove = { [weak self] in
            // The view may outlive its controller.
            if let self { moved(toWindow: $0) } else { KeyboardStage.shared.handBack() }
        }
        view.addSubview(probe)
        KeyboardDiagnostics.controllerLoaded(
            instance,
            fullAccess: hasFullAccess,
            size: view.bounds.size,
            look: { [weak self] in self?.sighting },
            recover: { [weak self] in self?.recover() }
        )
        // It may have come before the view.
        if sawField { KeyboardDiagnostics.sawField(instance) }
    }

    private func buildKeys() -> (model: KeyboardModel, typing: TypingModel) {
        if let model, let typing { return (model, typing) }
        let model = KeyboardModel(controller: self)
        let typing = TypingModel(target: model, decoder: AOSPPinyinDecoder.shared, prepare: KeyboardDiagnostics.loadDictionary)
        self.model = model
        self.typing = typing
        model.onTextEdited = { [weak model, weak typing] in
            model?.refreshAssist()
            typing?.textEdited(inserted: $0)
        }
        model.onAssistChange = { [weak typing] in typing?.assistContext = $0 }
        model.isTypingBusy = { [weak typing] in
            guard let typing else { return true }
            return typing.isComposing || typing.isComposingWord || typing.learning != nil || typing.panel.map { $0 != .proofread } ?? false
        }
        model.leavesWordAlone = { [weak typing] in typing?.leavesAlone($0) ?? false }
        model.typingLanguage = { [weak typing] in typing?.voiceLanguage }
        let root = KeyboardRootView(
            model: model,
            typing: typing,
            typingKeys: TypingKeys(model: model, typing: typing, controller: self)
        )
        let host = UIHostingController(rootView: root)
        // Only `fixHeight` decides the size. This view is the keyboard, so it
        // mustn't make room for one either.
        host.sizingOptions = []
        host.safeAreaRegions = .container
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        self.host = host
        KeyboardDiagnostics.reached(.built, instance)
        return (model, typing)
    }

    // MARK: - One set of keys

    /// Only `KeyboardStage` calls these two, so that no other keyboard has its
    /// keys in view at the same time.
    func mountKeys() {
        guard let host else { return }
        for child in children where child !== host && child is UIHostingController<KeyboardRootView> { remove(child) }
        guard host.parent !== self || host.view.superview !== view else { return }
        UIView.performWithoutAnimation {
            if host.parent != nil { remove(host) }
            NSLayoutConstraint.deactivate(hostConstraints)
            addChild(host)
            view.addSubview(host.view)
            hostConstraints = [
                host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: view.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ]
            NSLayoutConstraint.activate(hostConstraints)
            host.didMove(toParent: self)
        }
        // Giving way stopped this.
        if view.window != nil { watchUntilShown() }
    }

    func unmountKeys() {
        guard let host, host.parent != nil || host.view.superview != nil else { return }
        settling?.cancel()
        settling = nil
        watching?.cancel()
        watching = nil
        restoring?.cancel()
        restoring = nil
        UIView.performWithoutAnimation { remove(host) }
        KeyboardDiagnostics.gaveWay(instance)
    }

    private func remove(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }

    /// Counted from the views themselves, as proof that the stage works.
    static func roots(in view: UIView) -> Int {
        if view.next is UIHostingController<KeyboardRootView> { return 1 }
        return view.subviews.reduce(0) { $0 + roots(in: $1) }
    }

    /// Before anything is laid out. The system slides the keyboard up at the
    /// height it finds and animates every later one.
    private func fixHeight() {
        view.frame.size.height = KeyboardMetrics.height
        heightConstraint?.isActive = false
        let height = view.heightAnchor.constraint(equalToConstant: KeyboardMetrics.height)
        // Just under required: the system may add a height of its own.
        height.priority = UILayoutPriority(UILayoutPriority.required.rawValue - 1)
        heightConstraint = height
        keepHeightRule()
    }

    /// The system reuses the view and may have changed any of this since.
    private func keepHeightRule() {
        if inputView?.allowsSelfSizing == false { inputView?.allowsSelfSizing = true }
        // The view may first be put in a container as tall as the screen. A
        // flexible height would follow it, as a required constraint that
        // beats ours.
        if view.autoresizingMask.contains(.flexibleHeight) { view.autoresizingMask.remove(.flexibleHeight) }
        if heightConstraint?.isActive == false { heightConstraint?.isActive = true }
    }

    /// For another appearance or window.
    private func startHeightOver() {
        restoring?.cancel()
        restoring = nil
        keepHeightRule()
        heightKeeper.startOver()
        holdHeight()
        heightKeeper.startOver()
    }

    /// The keyboard has one height on every layer, so a screenful, or next to
    /// nothing, is never what was meant.
    @discardableResult
    private func holdHeight() -> Bool {
        guard heightKeeper.shouldCorrect(view.bounds.height) else { return false }
        UIView.performWithoutAnimation { view.frame.size.height = KeyboardMetrics.height }
        return true
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let old = view.bounds.size
        if holdHeight(), view.window != nil, heightKeeper.corrections == 1 {
            KeyboardDiagnostics.heightCorrected(instance, from: old, to: view.bounds.size)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The container can win again after viewWillLayoutSubviews, even
        // after the appearance watchdog has finished.
        restoreHeightIfWrong()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startHeightOver()
        if presence.willAppear() {
            prepare()
        } else {
            KeyboardStage.shared.enter(self)
            readLateField()
        }
        watchUntilShown()
    }

    // MARK: - When the system doesn't say

    private func enteringWindow() {
        sizeBeforeWindow = view.bounds.size
        startHeightOver()
    }

    private func moved(toWindow: Bool) {
        let step = presence.moved(toWindow: toWindow)
        if toWindow {
            timeline.reached(.attached)
            let size = view.bounds.size
            KeyboardDiagnostics.attached(instance, told: presence.wasTold, found: sizeBeforeWindow ?? size, size: size, window: view.window?.bounds.size ?? .zero, top: top)
            // Another one may have come in between the announcement and this.
            if presence.wasTold, presence.isPrepared { KeyboardStage.shared.enter(self) }
            watchUntilShown()
        } else {
            watching?.cancel()
            restoring?.cancel()
            restoring = nil
        }
        switch step {
        case .prepareUnlessTold:
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                self?.prepareIfOverlooked()
            }
        case .leave:
            leave()
            leftScreen()
        case nil:
            if !toWindow { KeyboardStage.shared.leave(self) }
        }
    }

    func prepareIfOverlooked() {
        guard presence.isOverlooked else { return }
        guard !KeyboardStage.shared.turnsAway(self) else {
            if !loggedTurnedAway { KeyboardDiagnostics.turnedAway(instance) }
            loggedTurnedAway = true
            return
        }
        presence.recovered()
        KeyboardDiagnostics.overlooked(instance, hasDocument: proxy.documentID != nil)
        prepare()
        checkAppearance()
    }

    /// All that can be done for a keyboard that is late. Nothing makes the
    /// system show a view it hasn't put in a window; switching to the next
    /// keyboard would also happen to one that was only loaded ahead.
    private func recover() {
        prepareIfOverlooked()
        // The system may have hidden this one because of the other.
        guard !KeyboardStage.shared.isTaken(from: self) else { return }
        for own in [view, host?.view].compactMap({ $0 }) {
            if own.isHidden { own.isHidden = false }
            if own.alpha < 0.01 { own.alpha = 1 }
        }
        if view.window == nil || (visible < 1 && !hasWrongSize) {
            askForHeight()
        } else {
            restoreHeightIfWrong()
        }
    }

    /// Asking for the height it already asks for changes nothing, so this
    /// goes by way of another one.
    private func askForHeight() {
        keepHeightRule()
        UIView.performWithoutAnimation {
            heightConstraint?.constant = KeyboardMetrics.height - 1
            view.superview?.layoutIfNeeded()
            heightConstraint?.constant = KeyboardMetrics.height
            view.frame.size.height = KeyboardMetrics.height
            view.superview?.setNeedsLayout()
            view.superview?.layoutIfNeeded()
        }
    }

    private func watchUntilShown() {
        watching?.cancel()
        watching = Task { [weak self] in
            var watchdog = KeyboardWatchdog()
            while let wait = watchdog.wait {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                let seen = sighting
                act(on: watchdog.looked(isShown: seen.isShown), seen)
            }
        }
    }

    private func act(on step: KeyboardWatchdog.Step, _ seen: KeyboardSighting) {
        switch step {
        case .shown:
            checkAppearance()
            settle()
        case .recover(let isFirst):
            timeline.tries += 1
            if isFirst { KeyboardDiagnostics.recovering(instance, seen) }
            recover()
        case .recovered(let tries):
            KeyboardDiagnostics.recovered(instance, tries: tries)
            checkAppearance()
            settle()
        case .giveUp:
            KeyboardDiagnostics.gaveUp(instance, seen)
            // What can be seen of it should still work.
            if seen.cause == .clipped { settle() }
        }
    }

    /// The part of the view within its window's bounds.
    private var visible: Double {
        guard let window = view.window, view.bounds.width > 0, view.bounds.height > 0 else { return 0 }
        let part = view.convert(view.bounds, to: nil).intersection(window.bounds)
        return part.isNull ? 0 : part.width * part.height / (view.bounds.width * view.bounds.height)
    }

    /// Whether touches on the first, middle and last keys would get to them,
    /// or something lies on top.
    private var reachableKeys: String {
        guard let window = view.window, let keys = keyPlane(in: view), let placed = keys.plane?.layout.keys, !placed.isEmpty else { return "" }
        let asked = [placed[0], placed[placed.count / 2], placed[placed.count - 1]]
        let reached = asked.filter {
            window.hitTest(keys.convert(CGPoint(x: $0.face.midX, y: $0.face.midY), to: nil), with: nil)?.isDescendant(of: keys) == true
        }
        return "\(reached.count)/\(asked.count)"
    }

    private func keyPlane(in view: UIView) -> KeyPlaneView? {
        view as? KeyPlaneView ?? view.subviews.lazy.compactMap { self.keyPlane(in: $0) }.first
    }

    private var top: Double { view.convert(view.bounds, to: nil).minY }

    private var hasWrongSize: Bool {
        KeyboardSighting.isWrongSize(width: view.bounds.width, height: view.bounds.height)
    }

    private func checkAppearance() {
        restoreHeightIfWrong()
        guard !timeline.has(.visible) || KeyboardDiagnostics.isComingUp(instance) else { return }
        let seen = sighting
        guard seen.isShown else { return }
        timeline.reached(.visible)
        if KeyboardDiagnostics.isComingUp(instance) { KeyboardDiagnostics.appeared(instance, seen) }
    }

    private func restoreHeightIfWrong() {
        guard restoring == nil, !KeyboardStage.shared.isTaken(from: self), heightKeeper.canRestore, presence.isPrepared, view.window != nil, hasWrongSize else { return }
        let old = view.bounds.size
        restoring = Task { [weak self] in
            while !Task.isCancelled, let self {
                let seen = sighting
                guard heightKeeper.beginRestore(for: seen) else { break }
                askForHeight()
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled, let self else { return }
            restoring = nil
            guard view.window != nil else { return }
            KeyboardDiagnostics.heightRestored(instance, from: old, to: view.bounds.size, rules: heightRules)
            checkAppearance()
        }
    }

    /// Everything that sets the view's height, to see in the log what won.
    private var heightRules: String {
        view.constraintsAffectingLayout(for: .vertical)
            .filter { ($0.firstItem === view && $0.firstAttribute == .height) || ($0.secondItem === view && $0.secondAttribute == .height) }
            .map { "\(Int($0.constant))@\(Int($0.priority.rawValue))" }
            .joined(separator: ", ")
    }

    var isHidden: Bool {
        var next: UIView? = view
        while let current = next {
            if current.isHidden || current.alpha < 0.01 { return true }
            next = current.superview
        }
        return false
    }

    private var sighting: KeyboardSighting {
        return KeyboardSighting(
            inWindow: view.window != nil,
            hasSuperview: view.superview != nil,
            wasTold: presence.wasTold,
            isPrepared: presence.isPrepared,
            width: view.bounds.width,
            height: view.bounds.height,
            windowHeight: Double(view.window?.bounds.height ?? 0),
            heightRules: heightRules,
            isHidden: isHidden,
            visible: visible,
            reachableKeys: reachableKeys,
            roots: KeyboardStage.shared.roots,
            top: top,
            sawField: sawField,
            hasDocument: proxy.documentID != nil
        )
    }

    // MARK: - On screen

    func keysTouched() { note(.touched) }
    func fieldEdited() { note(.typed) }

    /// These two prove that the keyboard works, so they are in the log at
    /// once, in case the process ends without a word.
    private func note(_ step: KeyboardTimeline.Step) {
        guard presence.isPrepared, let time = timeline.reached(step), step == .touched || step == .answered else { return }
        KeyboardDiagnostics.reached(step, after: time, instance)
    }

    private func noteFieldKnown() {
        if !timeline.has(.fieldKnown), proxy.documentID != nil { note(.fieldKnown) }
    }

    /// Only what the first frame needs. The rest waits for `settle`.
    private func prepare() {
        let start = createdAt ?? .now
        createdAt = nil
        timeline.reached(.prepared)
        let isBack = !KeyboardDiagnostics.isComingUp(instance)
        // The system can't answer this one before it shows the keyboard.
        KeyboardDiagnostics.reached(.appearing, instance, detail: L("地球键\(needsInputModeSwitchKey ? "显示" : "不显示")", "globe key \(needsInputModeSwitchKey ? "shown" : "hidden")"))
        if isBack {
            KeyboardDiagnostics.watch(instance, again: true, look: { [weak self] in self?.sighting }, recover: { [weak self] in self?.recover() })
        }
        if sawField { KeyboardDiagnostics.sawField(instance) }
        let (model, typing) = buildKeys()
        loggedTurnedAway = false
        KeyboardStage.shared.enter(self)
        // Read before `appeared` stamps it. Not reliable without Full Access.
        let usedBefore = hasFullAccess && SharedSettings.keyboardLastSeen != nil
        let typingEnabled = TypingMemory().typingEnabled(choice: SharedSettings.keyboardTyping, hasFullAccess: hasFullAccess)
        model.appeared()
        KeyboardDiagnostics.reached(.settingsRead, instance)
        var options = TypingMemory().options(
            fuzzy: SharedSettings.keyboardFuzzyPairs,
            correctsKeys: SharedSettings.keyboardCorrectsKeys
        )
        options.names = EnglishNames(own: UserContext.merged(own: SharedSettings.keyboardNames, synced: ContextSync.shared.hotwords))
        typing.appeared(
            enabled: typingEnabled,
            usedBefore: usedBefore,
            options: options,
            voiceWorks: hasFullAccess
        )
        // The process may still hold it from when typing was available.
        if !typingEnabled {
            AOSPPinyinDecoder.unload()
            CandidateModel.unload()
        }
        KeyboardDiagnostics.reached(.fieldRead, instance, detail: "\(typing.field.id == nil ? L("还没有文档", "no document yet") + ", " : "")\(typing.surface.rawValue), \(Int(view.bounds.width))×\(Int(view.bounds.height))")
        // The layer just chosen is there when the keyboard slides in.
        UIView.performWithoutAnimation { view.layoutIfNeeded() }
        timeline.reached(.laidOut)
        noteFieldKnown()
        KeyboardDiagnostics.laidOut(instance, after: start.duration(to: .now), size: view.bounds.size)
    }

    /// Whatever the keys can do without for a moment. If `viewDidAppear` never
    /// comes, the watchdog sees to it once the keyboard can be seen.
    private func settle() {
        settling?.cancel()
        settling = nil
        restoreHeightIfWrong()
        readLateField()
        releaseEdgeTouches()
        guard let model, let typing, model.settle() else { return }
        let assistance = model.typingAssistance(isTyping: typing.isEnabled)
        typing.tracer = model.typingTracer
        typing.assist(ranker: assistance.ranker, suggester: assistance.suggester, picks: assistance.picks, corrections: assistance.corrections, typed: assistance.typed, control: assistance.control, local: assistance.local, isWord: assistance.isWord)
    }

    /// The keys may have been set up before there was a document to read.
    private func readLateField() {
        guard presence.isPrepared, let model, let typing, typing.field.id == nil, proxy.documentID != nil else { return }
        noteFieldKnown()
        model.noteField()
        model.refreshReturnKey()
        // Nothing was read, sent or kept until now.
        model.refreshSelection()
        model.refreshAssist()
        typing.fieldChanged()
        model.proofreader?.fieldChanged()
        model.refreshClipboard()
    }

    /// The system's edge gestures hold back touches near the edges, which
    /// makes q, p, 123 and delete feel late.
    private func releaseEdgeTouches() {
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !presence.isPrepared, presence.willAppear() { prepare() }
        releaseEdgeTouches()
        keepHeightRule()
        checkAppearance()
        // Some of it takes a while, so not before this frame is drawn.
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func leave() {
        settling?.cancel()
        settling = nil
        watching?.cancel()
        watching = nil
        restoring?.cancel()
        restoring = nil
        sawField = false
        if timeline.isAppearance { KeyboardDiagnostics.ended(instance, timeline) }
        timeline = KeyboardTimeline()
        KeyboardDiagnostics.appearanceEnded(instance)
        typing?.willDisappear()
        KeyboardStage.shared.leave(self)
    }

    private func leftScreen() {
        guard let model else { return }
        KeyboardDiagnostics.log(L("键盘#\(instance) 消失（\(model.phaseDescription)）", "Keyboard #\(instance) disappeared (\(model.phaseDescription))"))
        model.disappeared()
    }

    override func viewWillDisappear(_ animated: Bool) {
        presence.willDisappear()
        leave()
        super.viewWillDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        leftScreen()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        KeyboardDiagnostics.memoryWarning(instance)
        model?.freeMemory()
    }

    deinit {
        SharedLog.add(L("键盘#\(instance) 释放", "Keyboard #\(instance) released"))
        KeyboardDiagnostics.released(instance)
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        noteField()
        // The system may tell of the field before the keys are there, and
        // while it holds on to a keyboard that has gone. `prepare` reads it.
        guard presence.isPrepared, let model, let typing else { return }
        noteFieldKnown()
        model.noteField()
        model.refreshSelection()
        model.refreshAssist()
        typing.fieldChanged()
        if typing.panel == .rewrite { model.rewriter?.fieldChanged() }
        if typing.panel == .reply { model.replier?.fieldChanged() }
        model.commander?.fieldChanged()
        model.proofreader?.fieldChanged()
        // Copying in the field itself shows up on the next cursor move.
        model.refreshClipboard()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        noteField()
        guard presence.isPrepared, let model, let typing else { return }
        noteFieldKnown()
        note(.answered)
        model.noteField()
        model.noteFieldChange()
        model.refreshReturnKey()
        model.refreshSelection()
        model.refreshAssist()
        typing.fieldChanged()
        if typing.panel == .rewrite { model.rewriter?.fieldChanged() }
        if typing.panel == .reply { model.replier?.fieldChanged() }
        model.commander?.fieldChanged()
        model.proofreader?.fieldChanged()
        model.refreshClipboard()
    }

    private func noteField() {
        sawField = true
        KeyboardDiagnostics.sawField(instance)
    }

    // MARK: - Proxy helpers used by the model

    var proxy: UITextDocumentProxy { textDocumentProxy }

    /// Keyboards may open their own app (App Review 4.4.1), but
    /// `UIApplication.shared` is unavailable to extensions, so the
    /// application instance is found through the responder chain.
    func openContainingApp(_ url: URL, onFailure: @escaping @MainActor () -> Void) {
        let finish: @Sendable (Bool) -> Void = { opened in
            guard !opened else { return }
            Task { @MainActor in onFailure() }
        }
        var responder: UIResponder? = self
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        while let current = responder {
            if let application = current as? UIApplication, application.responds(to: selector) {
                typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
                let implementation = application.method(for: selector)
                let open = unsafeBitCast(implementation, to: OpenURL.self)
                open(application, selector, url as NSURL, NSDictionary(), finish)
                return
            }
            responder = current.next
        }
        guard let extensionContext else { return finish(false) }
        extensionContext.open(url, completionHandler: finish)
    }
}

private extension KeyboardStage {
    var roots: Int {
        let windows = Set(keyboards.compactMap { ($0 as? UIViewController)?.viewIfLoaded?.window })
        return windows.reduce(0) { $0 + KeyboardViewController.roots(in: $1) }
    }
}

enum KeyboardMetrics {
    static let height: CGFloat = KeyboardSighting.expectedHeight
}

/// Says when the keyboard goes into a window, whatever the system says.
private final class WindowProbe: UIView {
    /// Just before the view goes into a window.
    var onEnter: (() -> Void)?
    var onMove: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow != nil { onEnter?() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMove?(window != nil)
    }
}

/// The strip the keys and mic use. On a screen that is regular both ways
/// (iPhone Duo open) they keep a phone keyboard's width instead of spreading
/// across the display, and while the device is partly folded they step to
/// one side of the fold so the mic never rests in the crease.
struct KeyboardLane: Equatable {
    var minX: CGFloat
    var width: CGFloat

    static let maxWidth: CGFloat = 560

    init(proxy: GeometryProxy, wide: Bool) {
        let full = proxy.size.width
        guard wide, full > Self.maxWidth else {
            minX = 0
            width = full
            return
        }
        guard let fold = FoldGeometry.verticalFold(in: proxy, includeInactive: false) else {
            width = Self.maxWidth
            minX = (full - width) / 2
            return
        }
        // The roomier side, the trailing one when they match.
        let leadingRoom = fold.minX
        let trailingRoom = full - fold.maxX
        if trailingRoom >= leadingRoom {
            width = min(Self.maxWidth, trailingRoom)
            minX = fold.maxX + (trailingRoom - width) / 2
        } else {
            width = min(Self.maxWidth, leadingRoom)
            minX = (leadingRoom - width) / 2
        }
    }
}
