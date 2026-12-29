import os
import SwiftUI
import UIKit

@MainActor
protocol KeyPlaneDelegate: AnyObject {
    /// `slips` are the letters around it, when a finger typed one.
    func keyPlane(_ view: KeyPlaneView, tapped key: Key, slips: [KeySlip])
    /// For each touch that begins, and once no key is held any more.
    func keyPlane(_ view: KeyPlaneView, touched isDown: Bool)
    /// False while composing: the letters aren't in the field yet.
    func keyPlaneMayMoveCursor(_ view: KeyPlaneView) -> Bool
    func keyPlane(_ view: KeyPlaneView, movedCursorBy steps: Int)
    func keyPlane(_ view: KeyPlaneView, globe event: UIEvent)
    func keyPlaneMicDown(_ view: KeyPlaneView)
    /// `dx` is how far the finger has slid sideways.
    func keyPlane(_ view: KeyPlaneView, micMovedBy dx: CGFloat)
    func keyPlane(_ view: KeyPlaneView, micUpAfter held: TimeInterval, cancelled: Bool)
    /// VoiceOver has no long press of its own.
    func keyPlaneSpeakCommand(_ view: KeyPlaneView)
}

/// Draws every key and follows every finger. One view rather than a view per
/// key: fast two-thumb typing overlaps touches, and the order they are
/// handled in has to be ours.
final class KeyPlaneView: UIView {
    weak var delegate: KeyPlaneDelegate?

    var plane: KeyPlane? {
        didSet { if plane != oldValue { planeChanged(from: oldValue) } }
    }

    private struct Press {
        var key: Key
        let startX: CGFloat
        let started: TimeInterval
        /// The last cursor step, in points from the start; nil until a drag
        /// on the space bar begins.
        var cursorAnchor: CGFloat?
        /// The finger slid off a key that acts on release.
        var left = false
    }

    private var presses: [UITouch: Press] = [:]
    private var repeatTimer: Timer?
    private var repeatCount = 0
    private let bubble = KeyBubble()
    private var elements: [KeyElement]?
    private let memory = TypingMemory()
    private lazy var bias = memory.touchBias
    private var unsavedTouches = 0

    /// For Instruments: how long a key takes from release to done.
    private static let signposter = OSSignposter(subsystem: "com.type4me.ios.keyboard", category: "Typing")

    private static let dragStart: CGFloat = 10
    private static let dragStep: CGFloat = 9
    private static let slideOff: CGFloat = 20

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The system passes touches to a keyboard only where it has drawn
        // something, so the gaps between keys get an invisible fill.
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        isOpaque = false
        clipsToBounds = false
        isMultipleTouchEnabled = true
        contentMode = .redraw
        layer.contentsFormat = .RGBA8Uint
        addSubview(bubble)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self, UITraitLegibilityWeight.self]) { (view: KeyPlaneView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil { saveBias() }
    }

    private func saveBias() {
        guard unsavedTouches > 0 else { return }
        unsavedTouches = 0
        memory.touchBias = bias
    }

    /// The letters the finger may have meant, given where this user's fingers
    /// land. The touch itself then counts toward that too.
    private func slips(from key: Key, at point: CGPoint) -> [KeySlip] {
        guard let layout = plane?.layout, let offset = layout.offset(from: key, at: point) else { return [] }
        let slips = layout.slips(from: key, at: point, bias: bias)
        bias.add(offset)
        unsavedTouches += 1
        // The system may end a keyboard without a word.
        if unsavedTouches == 50 { saveBias() }
        return slips
    }

    private func planeChanged(from old: KeyPlane?) {
        if let plane, let old, old.layout == plane.layout {
            // The same elements stay, so VoiceOver doesn't lose its place.
            for (index, face) in plane.faces.enumerated() where face != old.faces[index] {
                redraw(plane.layout.keys[index])
                if let elements { describe(elements[index], plane.layout.keys[index], face) }
            }
            return
        }
        elements = nil
        guard let plane else { return }
        setNeedsDisplay()
        // A finger can outlive its key: 123 becomes ABC under it.
        let keys = Set(plane.layout.keys.map(\.key))
        for (touch, press) in presses where !keys.contains(press.key) {
            presses[touch] = nil
            if press.key == .delete { stopRepeating() }
        }
        // SwiftUI is updating; nothing it shows may change now.
        DispatchQueue.main.async { [weak self] in self?.reportLifted() }
        bubble.hide()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { return }
        dropPresses()
    }

    private func dropPresses() {
        let mic = presses.values.contains { $0.key == .mic }
        presses = [:]
        stopRepeating()
        bubble.hide()
        if mic { delegate?.keyPlane(self, micUpAfter: 0, cancelled: true) }
        reportLifted()
    }

    /// Last, after what the touch did.
    private func reportLifted() {
        if presses.isEmpty { delegate?.keyPlane(self, touched: false) }
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            // A letter still held was meant before this one.
            commitHeldKeys()
            guard let plane, let index = plane.index(at: touch.location(in: self)) else { continue }
            let key = plane.layout.keys[index].key
            presses[touch] = Press(key: key, startX: touch.location(in: nil).x, started: touch.timestamp)
            redraw(key)
            KeyFeedback.play(key.feedback)
            switch key {
            case .character:
                showBubble(for: key)
            case .delete:
                delegate?.keyPlane(self, tapped: .delete, slips: [])
                startRepeating()
            case .shift, .numbers, .symbols, .letters:
                delegate?.keyPlane(self, tapped: key, slips: [])
            case .globe:
                if let event { delegate?.keyPlane(self, globe: event) }
            case .mic:
                delegate?.keyPlaneMicDown(self)
            case .language, .emoji, .space, .enter, .cancelRecording, .finishRecording:
                break
            }
            if presses[touch] != nil { delegate?.keyPlane(self, touched: true) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard var press = presses[touch], let plane else { continue }
            let point = touch.location(in: self)
            let dx = touch.location(in: nil).x - press.startX
            switch press.key {
            case .character:
                guard let index = plane.index(at: point) else { continue }
                let key = plane.layout.keys[index].key
                guard key != press.key, case .character = key else { continue }
                let old = press.key
                press.key = key
                presses[touch] = press
                redraw(old)
                redraw(key)
                showBubble(for: key)
            case .space:
                if press.cursorAnchor == nil {
                    guard abs(dx) > Self.dragStart, delegate?.keyPlaneMayMoveCursor(self) == true else { continue }
                    press.cursorAnchor = dx > 0 ? Self.dragStart : -Self.dragStart
                    redraw(.space)
                }
                let anchor = press.cursorAnchor ?? 0
                let steps = Int(((dx - anchor) / Self.dragStep).rounded(.towardZero))
                if steps != 0 {
                    press.cursorAnchor = anchor + CGFloat(steps) * Self.dragStep
                    delegate?.keyPlane(self, movedCursorBy: steps)
                }
                presses[touch] = press
            case .mic:
                delegate?.keyPlane(self, micMovedBy: dx)
            case .globe:
                if let event { delegate?.keyPlane(self, globe: event) }
            case .language, .emoji, .enter, .cancelRecording, .finishRecording:
                guard let placed = plane.layout.keys.first(where: { $0.key == press.key }) else { continue }
                let left = !placed.touch.insetBy(dx: -Self.slideOff, dy: -Self.slideOff).contains(point)
                guard left != press.left else { continue }
                press.left = left
                presses[touch] = press
                redraw(press.key)
            case .shift, .delete, .numbers, .symbols, .letters:
                break
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let press = presses[touch] else { continue }
            if press.key == .globe, let event { delegate?.keyPlane(self, globe: event) }
            finish(touch, press, at: touch.timestamp)
        }
        reportLifted()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let press = presses.removeValue(forKey: touch) else { continue }
            redraw(press.key)
            switch press.key {
            case .delete: stopRepeating()
            case .mic: delegate?.keyPlane(self, micUpAfter: touch.timestamp - press.started, cancelled: true)
            case .globe: if let event { delegate?.keyPlane(self, globe: event) }
            default: bubble.hide()
            }
        }
        reportLifted()
    }

    private func commitHeldKeys() {
        for (touch, press) in presses.sorted(by: { $0.value.started < $1.value.started }) {
            switch press.key {
            case .character, .space: finish(touch, press, at: touch.timestamp)
            default: break
            }
        }
    }

    private func finish(_ touch: UITouch, _ press: Press, at time: TimeInterval) {
        presses[touch] = nil
        redraw(press.key)
        switch press.key {
        case .character:
            commit(press.key, slips: slips(from: press.key, at: touch.location(in: self)))
            bubble.hide(after: 0.06)
        case .space:
            if press.cursorAnchor == nil { commit(.space) }
        case .language, .emoji, .enter, .cancelRecording, .finishRecording:
            if !press.left { commit(press.key) }
        case .delete:
            stopRepeating()
        case .mic:
            delegate?.keyPlane(self, micUpAfter: time - press.started, cancelled: false)
        case .shift, .numbers, .symbols, .letters, .globe:
            break
        }
    }

    private func commit(_ key: Key, slips: [KeySlip] = []) {
        Self.signposter.withIntervalSignpost("Key") {
            _ = delegate?.keyPlane(self, tapped: key, slips: slips)
        }
    }

    // MARK: - Delete repeats while held

    private func startRepeating() {
        stopRepeating()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.repeatDelete(every: 0.08) }
        }
    }

    private func repeatDelete(every interval: TimeInterval) {
        repeatCount = 0
        repeatTimer?.invalidate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                KeyFeedback.play(.delete)
                self.delegate?.keyPlane(self, tapped: .delete, slips: [])
                self.repeatCount += 1
                // About two seconds in, delete speeds up.
                if interval > 0.04, self.repeatCount == 20 { self.repeatDelete(every: 0.04) }
            }
        }
    }

    private func stopRepeating() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    // MARK: - Drawing

    private func redraw(_ key: Key) {
        guard let placed = plane?.layout.keys.first(where: { $0.key == key }) else { return }
        redraw(placed)
    }

    private func redraw(_ placed: KeyLayout.Placed) {
        setNeedsDisplay(placed.face.insetBy(dx: -2, dy: -2))
    }

    private func showBubble(for key: Key) {
        guard let plane, let index = plane.layout.keys.firstIndex(where: { $0.key == key }),
              case .text(let text, _, _) = plane.faces[index].label else { return }
        bubble.show(text, over: plane.layout.keys[index].face, in: bounds)
    }

    override func draw(_ rect: CGRect) {
        guard let plane else { return }
        for (placed, face) in zip(plane.layout.keys, plane.faces) where placed.face.insetBy(dx: -2, dy: -2).intersects(rect) {
            let press = presses.values.first { $0.key == placed.key && !$0.left }
            draw(face, in: placed.face, pressed: press != nil, movingCursor: press?.cursorAnchor != nil)
        }
    }

    private func draw(_ face: KeyPlane.Face, in rect: CGRect, pressed: Bool, movingCursor: Bool) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if !face.enabled { context.setAlpha(0.4) }
        context.beginTransparencyLayer(in: rect.insetBy(dx: -2, dy: -2), auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }

        TypingColor.edge.setFill()
        UIBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: 1), cornerRadius: TypingMetrics.keyRadius).fill()
        face.style.fill(pressed: pressed).setFill()
        let shape = UIBezierPath(roundedRect: rect, cornerRadius: TypingMetrics.keyRadius)
        shape.fill()
        if traitCollection.accessibilityContrast == .high {
            TypingColor.ink.setStroke()
            shape.stroke()
        }

        let ink = face.style.ink
        if movingCursor {
            KeyGlyph.symbol("arrow.left.and.right", ink, in: rect)
            return
        }
        switch face.label {
        case .text(let text, let size, let bold): KeyGlyph.text(text, size: size, weight: bold ? .semibold : .regular, ink, in: rect)
        case .symbol(let name): KeyGlyph.symbol(name, ink, in: rect)
        case .language(let language): KeyGlyph.language(language, ink, in: rect)
        case .mic(let state): KeyGlyph.mic(state, in: rect)
        }
        if face.underlined {
            ink.setFill()
            UIBezierPath(roundedRect: CGRect(x: rect.midX - 7, y: rect.midY + 12, width: 14, height: 2), cornerRadius: 1).fill()
        }
    }

    // MARK: - VoiceOver

    override var accessibilityElements: [Any]? {
        get {
            if let elements { return elements }
            guard let plane else { return nil }
            let made = zip(plane.layout.keys, plane.faces).map { placed, face in
                let element = KeyElement(accessibilityContainer: self)
                element.accessibilityIdentifier = placed.key.identifier
                element.accessibilityFrameInContainerSpace = placed.face
                element.activate = { [weak self] in self?.activate(placed.key) }
                describe(element, placed, face)
                return element
            }
            elements = made
            return made
        }
        set {}
    }

    private func describe(_ element: KeyElement, _ placed: KeyLayout.Placed, _ face: KeyPlane.Face) {
        element.accessibilityLabel = placed.key.spokenName(face)
        var traits: UIAccessibilityTraits = .keyboardKey
        if !face.enabled { traits.insert(.notEnabled) }
        if placed.key == .shift, face.style == .letter { traits.insert(.selected) }
        element.accessibilityTraits = traits
        guard placed.key == .mic else { return }
        element.accessibilityCustomActions = face.enabled ? [UIAccessibilityCustomAction(name: L("说命令", "Speak a command")) { [weak self] _ in
            guard let self else { return false }
            self.delegate?.keyPlaneSpeakCommand(self)
            return true
        }] : nil
    }

    private func activate(_ key: Key) {
        switch key {
        case .mic:
            // A short press, as with the finger.
            delegate?.keyPlaneMicDown(self)
            delegate?.keyPlane(self, micUpAfter: 0, cancelled: false)
        default:
            KeyFeedback.play(key.feedback)
            commit(key)
        }
    }
}

private final class KeyElement: UIAccessibilityElement {
    var activate: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        activate?()
        return activate != nil
    }
}

private extension Key {
    var feedback: KeyFeedback.Kind {
        switch self {
        case .character, .space: return .character
        case .delete: return .delete
        default: return .modifier
        }
    }

    var identifier: String {
        if case .character(let text) = self { return "key.\(text)" }
        return "key.\(self)"
    }

    func spokenName(_ face: KeyPlane.Face) -> String {
        switch self {
        case .character(let text): return text
        case .shift: return face.label == .text("'", size: 23)
            ? L("分隔音节", "Separate syllables")
            : (face.underlined ? L("大写锁定", "Caps Lock") : "Shift")
        case .delete: return L("删除", "Delete")
        case .numbers: return L("数字和标点", "Numbers and punctuation")
        case .symbols: return L("更多符号", "More symbols")
        case .letters: return L("字母", "Letters")
        case .language:
            return face.label == .language(.chinese) ? L("中文，切换到英文", "Chinese, switch to English") : L("英文，切换到中文", "English, switch to Chinese")
        case .emoji: return L("表情", "Emoji")
        case .globe: return L("下一个键盘", "Next keyboard")
        case .space:
            return L("空格", "Space")
        case .mic: return L("听写", "Dictate")
        case .cancelRecording: return L("取消", "Cancel")
        case .finishRecording: return L("完成", "Done")
        case .enter:
            if case .text(let text, _, _) = face.label { return text }
            return L("换行", "Return")
        }
    }
}

private extension KeyPlane.Style {
    func fill(pressed: Bool) -> UIColor {
        switch self {
        case .letter: return pressed ? TypingColor.keyPressed : TypingColor.key
        case .function: return pressed ? TypingColor.functionPressed : TypingColor.function
        case .submit: return pressed ? TypingColor.submitPressed : TypingColor.submit
        case .recording, .command: return TypingColor.recordingKey
        }
    }

    var ink: UIColor {
        switch self {
        case .letter, .function: return TypingColor.ink
        case .submit, .recording, .command: return .white
        }
    }
}

/// What is drawn on the key faces.
@MainActor
private enum KeyGlyph {
    private static var symbols: [String: UIImage] = [:]

    static func text(_ text: String, size: CGFloat, weight: UIFont.Weight, _ ink: UIColor, in rect: CGRect) {
        let string = text as NSString
        var size = size
        var attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink]
        while string.size(withAttributes: attributes).width > rect.width - 6, size > 11 {
            size -= 1
            attributes[.font] = UIFont.systemFont(ofSize: size, weight: weight)
        }
        let measured = string.size(withAttributes: attributes)
        string.draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2), withAttributes: attributes)
    }

    static func symbol(_ name: String, _ ink: UIColor, in rect: CGRect) {
        let image = symbols[name] ?? UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular))
        guard let image else { return }
        symbols[name] = image
        image.withTintColor(ink.resolvedColor(with: .current), renderingMode: .alwaysOriginal)
            .draw(at: CGPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2))
    }

    /// The language in use is larger and comes first; one character alone
    /// could mean "this is Chinese" or "press for Chinese".
    static func language(_ language: InputLanguage, _ ink: UIColor, in rect: CGRect) {
        let (current, other) = language == .chinese ? ("中", "英") : ("英", "中")
        let string = NSMutableAttributedString(
            string: current,
            attributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: ink]
        )
        string.append(NSAttributedString(
            string: other,
            attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: ink, .kern: 0]
        ))
        let measured = string.size()
        string.draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
    }

    /// Drawn rather than an SF Symbol, which can't colour the capsule and
    /// the stand separately.
    static func mic(_ state: KeyPlane.MicState, in rect: CGRect) {
        let origin = CGPoint(x: rect.midX, y: rect.midY - 12.5)
        let ink = state == .recording ? UIColor.white : TypingColor.ink
        let capsule = CGRect(x: origin.x - 4.75, y: origin.y, width: 9.5, height: 15.5)
        switch state {
        case .ready, .recording:
            (state == .ready ? TypingColor.voice : .white).setFill()
            UIBezierPath(roundedRect: capsule, cornerRadius: 4.75).fill()
        case .unavailable:
            ink.setStroke()
            let outline = UIBezierPath(roundedRect: capsule.insetBy(dx: 0.9, dy: 0.9), cornerRadius: 3.85)
            outline.lineWidth = 1.8
            outline.stroke()
        }
        let stand = UIBezierPath()
        stand.addArc(withCenter: CGPoint(x: origin.x, y: origin.y + 11.5), radius: 8, startAngle: 0, endAngle: .pi, clockwise: true)
        stand.move(to: CGPoint(x: origin.x, y: origin.y + 19.5))
        stand.addLine(to: CGPoint(x: origin.x, y: origin.y + 24))
        stand.move(to: CGPoint(x: origin.x - 4, y: origin.y + 24))
        stand.addLine(to: CGPoint(x: origin.x + 4, y: origin.y + 24))
        stand.lineWidth = 1.8
        stand.lineCapStyle = .round
        ink.setStroke()
        stand.stroke()
    }
}

/// The letter under the finger, shown above it.
private final class KeyBubble: UIView {
    private let label = UILabel()
    private var hiding: DispatchWorkItem?

    private static let size = CGSize(width: 52, height: 50)

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = TypingColor.key
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        label.frame = bounds
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 28)
        label.textColor = TypingColor.ink
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func show(_ text: String, over key: CGRect, in bounds: CGRect) {
        hiding?.cancel()
        label.text = text
        // The top row's bubble stays inside the bar: nothing can be drawn
        // above the keyboard.
        frame.origin = CGPoint(
            x: min(max(key.midX - Self.size.width / 2, 1), bounds.width - Self.size.width - 1),
            y: max(key.minY - Self.size.height - 2, 1 - TypingMetrics.barHeight)
        )
        isHidden = false
    }

    func hide(after delay: TimeInterval = 0) {
        hiding?.cancel()
        guard delay > 0 else {
            isHidden = true
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.isHidden = true }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

struct KeyPlaneRepresentable: UIViewRepresentable {
    let plane: KeyPlane
    let delegate: KeyPlaneDelegate

    func makeUIView(context: Context) -> KeyPlaneView {
        let view = KeyPlaneView(frame: .zero)
        view.delegate = delegate
        view.plane = plane
        return view
    }

    func updateUIView(_ view: KeyPlaneView, context: Context) {
        view.delegate = delegate
        view.plane = plane
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyPlaneView, context: Context) -> CGSize? {
        plane.layout.size
    }
}
