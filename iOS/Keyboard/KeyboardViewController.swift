import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    /// Made when the keyboard first comes up, not while it only loads.
    private var model: KeyboardModel?
    private var typing: TypingModel?
    private var host: UIHostingController<KeyboardRootView>?
    /// Tells this controller's lines apart from an earlier or later one's.
    let instance = String(UUID().uuidString.prefix(4))
    /// When it was created, until it first appears.
    private var createdAt: ContinuousClock.Instant? = .now
    private var presence = KeyboardPresence()
    private var heightConstraint: NSLayoutConstraint?
    private var heightKeeper = KeyboardHeightKeeper()
    private var restoring: Task<Void, Never>?
    /// What the system had made of the view just before it went into a window.
    private var sizeBeforeWindow: CGSize?
    private var sawField = false
    private var settling: Task<Void, Never>?
    private var watching: Task<Void, Never>?

    /// The system may load a keyboard it doesn't show, or not yet. Only the
    /// size is settled here; the keys wait for `prepare`.
    override func viewDidLoad() {
        super.viewDidLoad()
        // There is a mic on every layer, so the system needn't add its own.
        hasDictationKey = true
        fixHeight()
        let probe = WindowProbe()
        probe.onEnter = { [weak self] in self?.enteringWindow() }
        probe.onMove = { [weak self] in self?.moved(toWindow: $0) }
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
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        self.host = host
        KeyboardDiagnostics.reached(.built, instance)
        return (model, typing)
    }

    /// Before anything is laid out. The system slides the keyboard up at the
    /// height it finds and animates every later one.
    private func fixHeight() {
        view.frame.size.height = KeyboardMetrics.height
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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startHeightOver()
        if presence.willAppear() { prepare() }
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
            let size = view.bounds.size
            KeyboardDiagnostics.attached(instance, told: presence.wasTold, found: sizeBeforeWindow ?? size, size: size, window: view.window?.bounds.size ?? .zero)
            watchUntilShown()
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
            break
        }
    }

    private func prepareIfOverlooked() {
        guard presence.isOverlooked else { return }
        presence.recovered()
        KeyboardDiagnostics.overlooked(instance)
        prepare()
        // With the wrong size it can't be seen, so not before that is right.
        if hasWrongSize {
            restoreHeightIfWrong()
        } else {
            KeyboardDiagnostics.appeared(instance, size: view.bounds.size)
        }
    }

    /// All that can be done for a keyboard that is late. Nothing makes the
    /// system show a view it hasn't put in a window; switching to the next
    /// keyboard would also happen to one that was only loaded ahead.
    private func recover() {
        prepareIfOverlooked()
        for own in [view, host?.view].compactMap({ $0 }) {
            if own.isHidden { own.isHidden = false }
            if own.alpha < 0.01 { own.alpha = 1 }
        }
        if view.window == nil || isOffScreen {
            askForHeight()
        } else {
            restoreHeightIfWrong()
        }
    }

    /// Asking for the height it already asks for changes nothing, so this
    /// goes by way of another one.
    private func askForHeight() {
        keepHeightRule()
        heightKeeper.startOver()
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
            settle()
        case .recover(let isFirst):
            if isFirst { KeyboardDiagnostics.recovering(instance, seen) }
            recover()
        case .recovered(let tries):
            KeyboardDiagnostics.recovered(instance, tries: tries)
            if KeyboardDiagnostics.isComingUp(instance) { KeyboardDiagnostics.appeared(instance, size: view.bounds.size) }
            settle()
        case .giveUp:
            KeyboardDiagnostics.gaveUp(instance, seen)
        }
    }

    private var isOffScreen: Bool {
        guard let window = view.window else { return false }
        return !view.convert(view.bounds, to: nil).intersects(window.bounds)
    }

    private var hasWrongSize: Bool {
        KeyboardSighting.isWrongSize(width: view.bounds.width, height: view.bounds.height)
    }

    private func restoreHeightIfWrong() {
        guard view.window != nil, hasWrongSize, restoring == nil else { return }
        let old = view.bounds.size
        restoring = Task { [weak self] in
            for _ in 0..<3 {
                self?.askForHeight()
                try? await Task.sleep(for: .milliseconds(300))
                // Cancelled, the next one may be running already.
                guard !Task.isCancelled, let self else { return }
                if view.window == nil || !hasWrongSize { break }
            }
            guard let self else { return }
            restoring = nil
            guard view.window != nil else { return }
            KeyboardDiagnostics.heightRestored(instance, from: old, to: view.bounds.size, rules: heightRules)
            // Not said yet if the system never announced the keyboard.
            if !hasWrongSize, presence.isPrepared, KeyboardDiagnostics.isComingUp(instance) {
                KeyboardDiagnostics.appeared(instance, size: view.bounds.size)
            }
        }
    }

    /// Everything that sets the view's height, to see in the log what won.
    private var heightRules: String {
        view.constraintsAffectingLayout(for: .vertical)
            .filter { ($0.firstItem === view && $0.firstAttribute == .height) || ($0.secondItem === view && $0.secondAttribute == .height) }
            .map { "\(Int($0.constant))@\(Int($0.priority.rawValue))" }
            .joined(separator: ", ")
    }

    private var sighting: KeyboardSighting {
        var isHidden = false
        var next: UIView? = view
        while let current = next {
            if current.isHidden || current.alpha < 0.01 { isHidden = true }
            next = current.superview
        }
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
            isOffScreen: isOffScreen,
            sawField: sawField
        )
    }

    // MARK: - On screen

    /// Only what the first frame needs. The rest waits for `settle`.
    private func prepare() {
        let start = createdAt ?? .now
        createdAt = nil
        let isBack = !KeyboardDiagnostics.isComingUp(instance)
        // The system can't answer this one before it shows the keyboard.
        KeyboardDiagnostics.reached(.appearing, instance, detail: L("地球键\(needsInputModeSwitchKey ? "显示" : "不显示")", "globe key \(needsInputModeSwitchKey ? "shown" : "hidden")"))
        if isBack {
            KeyboardDiagnostics.watch(instance, again: true, look: { [weak self] in self?.sighting }, recover: { [weak self] in self?.recover() })
        }
        if sawField { KeyboardDiagnostics.sawField(instance) }
        let (model, typing) = buildKeys()
        // Read before `appeared` stamps it. Not reliable without Full Access.
        let usedBefore = hasFullAccess && SharedSettings.keyboardLastSeen != nil
        let typingEnabled = TypingMemory().typingEnabled(choice: SharedSettings.keyboardTyping, hasFullAccess: hasFullAccess)
        model.appeared()
        KeyboardDiagnostics.reached(.settingsRead, instance)
        let options = TypingMemory().options(
            fuzzy: SharedSettings.keyboardFuzzyPairs,
            correctsKeys: SharedSettings.keyboardCorrectsKeys
        )
        typing.appeared(
            enabled: typingEnabled,
            usedBefore: usedBefore,
            options: options
        )
        // The process may still hold it from when typing was available.
        if !typingEnabled {
            AOSPPinyinDecoder.unload()
            CandidateModel.unload()
        }
        KeyboardDiagnostics.reached(.fieldRead, instance, detail: "\(typing.surface.rawValue), \(Int(view.bounds.width))×\(Int(view.bounds.height))")
        // The layer just chosen is there when the keyboard slides in.
        UIView.performWithoutAnimation { view.layoutIfNeeded() }
        KeyboardDiagnostics.laidOut(instance, after: start.duration(to: .now), size: view.bounds.size)
    }

    /// Whatever the keys can do without for a moment. If `viewDidAppear` never
    /// comes, the watchdog sees to it once the keyboard can be seen.
    private func settle() {
        settling?.cancel()
        settling = nil
        restoreHeightIfWrong()
        guard let model, let typing, model.settle() else { return }
        let assistance = model.typingAssistance(isTyping: typing.isEnabled)
        typing.assist(ranker: assistance.ranker, suggester: assistance.suggester, picks: assistance.picks, corrections: assistance.corrections, typed: assistance.typed, control: assistance.control, local: assistance.local, isWord: assistance.isWord)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !presence.isPrepared, presence.willAppear() { prepare() }
        // The system's edge gestures hold back touches near the edges,
        // which makes q, p, 123 and delete feel late.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        KeyboardDiagnostics.appeared(instance, size: view.bounds.size)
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
        KeyboardDiagnostics.appearanceEnded(instance)
        typing?.willDisappear()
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
        model.refreshSelection()
        model.refreshAssist()
        typing.fieldChanged()
        if typing.panel == .rewrite { model.rewriter?.fieldChanged() }
        if typing.panel == .reply { model.replier?.fieldChanged() }
        model.commander?.fieldChanged()
        // Copying in the field itself shows up on the next cursor move.
        model.refreshClipboard()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        noteField()
        guard presence.isPrepared, let model, let typing else { return }
        model.noteFieldChange()
        model.refreshReturnKey()
        model.refreshSelection()
        model.refreshAssist()
        typing.fieldChanged()
        if typing.panel == .rewrite { model.rewriter?.fieldChanged() }
        if typing.panel == .reply { model.replier?.fieldChanged() }
        model.commander?.fieldChanged()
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
    func openContainingApp(_ url: URL) {
        var responder: UIResponder? = self
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        while let current = responder {
            if let application = current as? UIApplication, application.responds(to: selector) {
                typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, Any?) -> Void
                let implementation = application.method(for: selector)
                let open = unsafeBitCast(implementation, to: OpenURL.self)
                open(application, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = current.next
        }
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
