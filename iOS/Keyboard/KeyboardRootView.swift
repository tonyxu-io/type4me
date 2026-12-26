import SwiftUI
import UIKit

struct KeyboardRootView: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel
    let typingKeys: TypingKeys
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let surface = typing.surface
        let showsCommand = model.showsCommand
        return GeometryReader { proxy in
            let wide = horizontalSizeClass == .regular && verticalSizeClass == .regular
            let lane = KeyboardLane(proxy: proxy, wide: wide)
            Group {
                switch surface {
                case .typing: TypingView(model: model, typing: typing, keys: typingKeys, width: lane.width)
                case .voice: voiceLayer
                }
            }
                // Kept underneath: a finger may still be on the mic.
                .opacity(showsCommand ? 0 : 1)
                .allowsHitTesting(!showsCommand)
                .accessibilityHidden(showsCommand)
                .overlay {
                    if showsCommand {
                        VoiceCommandPanel(model: model).transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: showsCommand)
                .frame(width: lane.width)
                .offset(x: lane.minX)
                // For folding. Elsewhere the width changes only when the
                // keyboard opens or turns, which the system animates.
                .animation(wide ? .smooth(duration: 0.3) : nil, value: lane)
        }
        .frame(height: KeyboardMetrics.height)
        // The keys keep their place while the system moves and sizes the view.
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .vertical)
        .id(model.language)
        // Transparent on purpose: iOS 26 draws the keyboard plate (with its
        // rounded top) behind the extension, and painting our own grey on
        // top of it left a visible seam under that rounded edge.
        .background(Color.clear)
    }

    /// The mic, with the same panels over it as the typing layer.
    private var voiceLayer: some View {
        let panel = typing.panel
        return keyboard
            .opacity(panel == nil ? 1 : 0)
            .allowsHitTesting(panel == nil)
            .accessibilityHidden(panel != nil)
            .overlay {
                if let panel {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            AssistantButton(typing: typing)
                                .padding(.leading, 6)
                            heading(panel)
                                .frame(maxWidth: .infinity)
                        }
                        .frame(height: TypingMetrics.barHeight)
                        AssistPanels(model: model, typing: typing, panel: panel)
                            .frame(height: TypingMetrics.keysHeight)
                    }
                    // As in `TypingView`: touches are dropped where nothing is drawn.
                    .background(Color.white.opacity(0.001))
                }
            }
    }

    @ViewBuilder
    private func heading(_ panel: TypingModel.Panel) -> some View {
        if panel == .reply, let replier = model.replier {
            ReplyHeading(replier: replier)
        } else if let notice = model.notice {
            NoticeLine(notice: notice)
        } else {
            Text(panel == .quickPhrases ? AssistChip.quickPhrases.title : panel == .rewrite ? AssistChip.rewrite.title : L("AI 助手", "AI Assistant"))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .padding(.trailing, AssistantButton.width)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var keyboard: some View {
        VStack(spacing: 0) {
            if model.hasFullAccess {
                VStack(spacing: 0) {
                    topBar
                        .frame(height: 60)
                        .padding(.horizontal, 8)
                        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.phase)
                        .animation(.easeInOut(duration: 0.2), value: model.notice)
                        .animation(.easeInOut(duration: 0.2), value: model.clipboardSuggestion)
                    micArea
                        .frame(maxHeight: .infinity)
                }
                // The caption has no container: it sits in light rising
                // from the orb, and uses the room above the orb as well as
                // the top bar.
                .background(alignment: .top) {
                    if let captionPhase {
                        VoiceAura(phase: captionPhase, level: model.level, isCommand: model.isCommand)
                            .frame(width: Caption.auraWidth, height: Caption.auraHeight)
                            .offset(y: Caption.auraTop)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .top) {
                    if let captionPhase {
                        RecordingCaption(phase: captionPhase, meter: model.meter)
                            .padding(.top, Caption.topInset)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: captionPhase == nil)
            } else {
                fullAccessNotice
                    .frame(maxHeight: .infinity)
            }
            // Recording and processing leave only the orb and the two
            // targets beside it; the row keeps its room so nothing shifts.
            // Edges line up with the buttons above (8 + 4).
            keyRow
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .opacity(model.phase == .idle ? 1 : 0)
                .allowsHitTesting(model.phase == .idle)
                .overlay {
                    if case .recording = model.phase {
                        VoiceModePill(mode: model.voiceMode).transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: model.phase == .idle)
        }
    }

    // MARK: Top bar

    @ViewBuilder
    private var topBar: some View {
        if captionPhase != nil {
            // The caption is drawn over the top bar and the room below it.
            Color.clear
        } else if let notice = model.notice, notice.kind == .info {
            Text(notice.text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(KB.ink)
                .padding(.horizontal, 18)
                .frame(height: 36)
                .glassEffect(.regular.tint(KB.keyTint), in: Capsule())
                .frame(maxWidth: .infinity)
                .transition(.opacity)
        } else if model.correction == .none, let text = model.clipboardSuggestion {
            // Takes the whole row, buttons and all, like the system
            // keyboard's paste suggestion; typing anything puts it away.
            ClipboardSuggestionButton(
                text: text,
                reply: typing.chips.contains(.reply) ? { model.take(.reply, typing) } : nil,
                paste: { model.pasteClipboardSuggestion() },
                dismiss: { model.putCopyAway() }
            )
            .padding(.horizontal, 4)
            .transition(.opacity)
        } else {
            HStack(spacing: 4) {
                AssistantButton(typing: typing)
                Group {
                    if model.correction != .none {
                        CorrectionChip(model: model, typing: typing)
                    } else if model.awaitsChangeNotice {
                        ChangeNotice(model: model)
                    } else {
                        AssistChips(model: model, typing: typing)
                    }
                }
                .frame(maxWidth: .infinity)
                OpenAppButton { model.openSettings() }
            }
            .animation(.easeInOut(duration: 0.2), value: model.correction == .none)
            .padding(.horizontal, 4)
            .transition(.opacity)
        }
    }

    /// Recording and processing always show the caption; afterwards it stays
    /// briefly to say "done" or carry an error, like the Mac floating bar.
    private var captionPhase: RecordingCaptionPhase? {
        switch model.phase {
        case .recording(let locked):
            if model.isPreparing, model.shownText.isEmpty { return .preparing }
            return .recording(text: model.shownText, locked: locked)
        case .processing:
            return .processing(text: model.liveText, label: model.processingLabel)
        case .idle:
            guard let notice = model.notice else { return nil }
            switch notice.kind {
            case .success: return .done(message: notice.text)
            case .error: return .error(message: notice.text)
            case .info: return nil
            }
        }
    }

    // MARK: Mic area

    private var micArea: some View {
        HStack(alignment: .center) {
            // While recording the side keys are cancel, which the held
            // finger can also slide to, and done.
            // Undo only makes sense once text has landed.
            ZStack {
                if case .recording = model.phase {
                    SlideTargetKey(
                        systemImage: "xmark",
                        title: L("取消", "Cancel"),
                        pull: model.cancelPull,
                        armed: model.isCancelling,
                        tint: Bar.recording
                    ) {
                        model.cancelFromKey()
                    }
                    .transition(.blurReplace)
                } else if model.canRedo {
                    SideKey(systemImage: "arrow.uturn.forward", title: L("重做", "Redo"), enabled: model.phase == .idle) {
                        model.redoUndoneInsertion()
                    }
                    .transition(.blurReplace)
                } else {
                    SideKey(systemImage: "arrow.uturn.backward", title: L("撤销", "Undo"), enabled: model.canUndo && model.phase == .idle) {
                        model.undoLastInsertion()
                    }
                    .transition(.blurReplace)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: model.phase)
            .animation(.easeInOut(duration: 0.18), value: model.canRedo)
            Spacer()
            VStack(spacing: 4) {
                MicButton(model: model)
                Text(micCaption)
                    .font(.system(size: 12, weight: model.isCancelling ? .semibold : .regular))
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(model.isCancelling ? Bar.recording : KB.secondary)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.15), value: model.isCancelling)
                    .lineLimit(1)
            }
            Spacer()
            ZStack {
                switch model.phase {
                case .recording(let locked):
                    SideKey(systemImage: "checkmark", title: L("完成", "Done"), enabled: locked) {
                        model.finishFromKey()
                    }
                    .transition(.blurReplace)
                default:
                    RepeatingKey(
                        systemImage: "delete.left",
                        title: L("删除", "Delete"),
                        action: { model.deleteBackward() },
                        clear: { model.clearAll(afterDeleting: $0) }
                    )
                    .transition(.blurReplace)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: model.phase)
        }
        .padding(.horizontal, 18)
    }

    private var micCaption: String {
        switch model.phase {
        case .recording where model.isCancelling: return L("松手取消", "Let go to cancel")
        case .recording where model.captureNotice != nil: return model.captureNotice ?? ""
        case .recording(locked: true):
            return model.isCommand
                ? L("点光球或完成，先看预览", "Tap the orb or Done for a preview")
                : L("点光球或完成结束", "Tap the orb or Done to finish")
        case .recording: return L("← 取消 · 松手继续说", "← Cancel · Let go, keep talking")
        // With no transcript the caption itself names the step; otherwise
        // it keeps the words on screen and the step is named here.
        case .processing: return model.liveText.isEmpty ? " " : model.processingLabel
        case .idle:
            switch model.micState {
            case .ready:
                switch model.correction {
                case .armed: return L("轻点后说出正确内容", "Tap and say what it should be")
                case .corrected: return L("还不对？轻点再说一次", "Still wrong? Tap and say it again")
                case .none: return L("轻点听写 · 长按命令", "Tap to dictate · Hold for a command")
                }
            case .checking: return L("正在连接 Type4Me…", "Connecting to Type4Me…")
            case .needsApp: return L("点一下打开 Type4Me 开启会话", "Tap to open Type4Me and start")
            }
        }
    }

    // MARK: Bottom row

    private var keyRow: some View {
        HStack(spacing: 6) {
            if model.needsGlobeKey {
                KeyCap(systemImage: "globe", function: true, width: 44) { model.nextKeyboard() }
            }
            if typing.isEnabled {
                KeyCap(title: "ABC", function: true, width: 48) { typing.show(.typing) }
                    .accessibilityLabel(L("打字", "Typing"))
                    .accessibilityIdentifier("voice.typing")
            }
            PunctuationKey(model: model)
            SpaceKey(model: model)
            KeyCap(title: model.returnKeyTitle, function: true, width: 72) { model.returnKey() }
        }
        .frame(height: 44)
    }

    private var fullAccessNotice: some View {
        VStack(spacing: 8) {
            Text(L("需要打开“允许完全访问”", "Turn on “Allow Full Access”"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(KB.ink)
            Text(L(
                "设置 › 通用 › 键盘 › 键盘 › Type4Me › 允许完全访问。\n键盘要通过它和 Type4Me App 通信、联网识别。",
                "Settings › General › Keyboard › Keyboards › Type4Me › Allow Full Access.\nThe keyboard needs it to talk to the Type4Me app and to reach your speech service."
            ))
                .font(.system(size: 13))
                .foregroundStyle(KB.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
    }
}

// MARK: - Pieces

enum KB {
    static let background = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.16, alpha: 1) : UIColor(red: 0.82, green: 0.83, blue: 0.855, alpha: 1) })
    static let key = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white })
    static let functionKey = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.28, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) })
    static let ink = Color(UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 0.075, green: 0.075, blue: 0.075, alpha: 1) })
    static let secondary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.7, alpha: 1) : UIColor(white: 0.3, alpha: 1) })
    static let mic = Color(UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 0.075, green: 0.075, blue: 0.075, alpha: 1) })
    static let micGlyph = Color(UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
    /// Recording keeps the floating-bar black so the button and the caption
    /// read as one object; the orb supplies the colour.
    static let recordingFill = Bar.background
    /// Glass tints: character keys sit slightly brighter than function keys,
    /// the way the system keyboard separates them.
    static let keyTint = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 1, alpha: 0.55) })
    static let functionTint = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.10) : UIColor(white: 1, alpha: 0.12) })
    /// A quiet button inside a glass chip: an ink wash, white on a dark keyboard.
    static let chipButton = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 0.075, alpha: 0.08) })
    static let halo = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.07) })
}

/// Opens Type4Me on its Settings tab. Carries the brand mark: the "4" in the
/// ink colour (black, or white on a dark keyboard) and the red dot.
struct OpenAppButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Image("MarkGlyph")
                    .resizable()
                    .renderingMode(.template)
                    .foregroundStyle(KB.ink)
                Image("MarkDot")
                    .resizable()
            }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .glassEffect(.regular.tint(KB.functionTint).interactive(), in: Circle())
        .accessibilityLabel(L("打开 Type4Me 设置", "Open Type4Me Settings"))
    }
}

/// What was just copied, shown as the system keyboard shows it: the text,
/// and under it what a tap does. The close button takes the "4" button's
/// place and its look, so the row can come back without typing. Reply is at the
/// other end, away from it.
struct ClipboardSuggestionButton: View {
    let text: String
    /// nil where the text model may not be asked.
    let reply: (() -> Void)?
    let paste: () -> Void
    let dismiss: () -> Void

    var body: some View {
        // Side by side, not stacked, so neither steals the other's taps; the
        // slot on the left keeps the text centred.
        HStack(spacing: 0) {
            if let reply {
                AssistChipButton(chip: .reply, action: reply)
            } else {
                Color.clear
                    .frame(width: 44, height: 44)
            }
            Button(action: paste) {
                VStack(spacing: 2) {
                    Text(Self.preview(text))
                        .font(.system(size: 17))
                        .foregroundStyle(KB.ink)
                        .lineLimit(1)
                    Text(L("点按粘贴", "Tap to paste"))
                        .font(.system(size: 12))
                        .foregroundStyle(KB.secondary)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .character))
            .accessibilityLabel(L("粘贴：\(Self.preview(text))", "Paste: \(Self.preview(text))"))
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KB.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .glassEffect(.regular.tint(KB.functionTint).interactive(), in: Circle())
            .accessibilityLabel(L("不显示剪贴板内容", "Dismiss clipboard"))
        }
    }

    /// One line however the copy was laid out; a long copy only needs as
    /// much as fits.
    static func preview(_ text: String) -> String {
        String(text.prefix(200))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// While speaking corrects a selection: what will be corrected and what else
/// can be done with it, then what it became.
struct CorrectionChip: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        HStack(spacing: 0) {
            Text(message)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, 9)
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            if case .corrected(let done) = model.correction, done.canRemember {
                rememberButton(done)
            } else if case .armed = model.correction {
                AssistChips(model: model, typing: typing, only: [.translate, .rewrite])
            }
            Button { model.exitCorrection() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KB.secondary)
                    .frame(width: 36, height: TypingMetrics.barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .accessibilityLabel(L("退出纠正", "Stop correcting"))
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(KB.ink)
        .frame(maxWidth: .infinity)
        .frame(height: TypingMetrics.barHeight)
        .background {
            Capsule().fill(KB.keyTint).frame(height: 38)
        }
    }

    private var message: String {
        switch model.correction {
        case .armed(let request):
            return L("说话可替换「\(Self.short(request.selected))」", "Speak to replace “\(Self.short(request.selected))”")
        case .corrected(let done):
            let word = Self.short(done.replacement)
            return done.count > 1
                ? L("已改为「\(word)」· 共 \(done.count) 处", "Changed to “\(word)” · \(done.count)")
                : L("已改为「\(word)」", "Changed to “\(word)”")
        case .none:
            return ""
        }
    }

    private func rememberButton(_ done: KeyboardModel.Corrected) -> some View {
        Button { model.rememberCorrection() } label: {
            HStack(spacing: 3) {
                Image(systemName: done.remembered ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(done.remembered ? L("已记住", "Saved") : L("记住", "Remember"))
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(KB.ink)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(KB.chipButton, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(done.remembered)
        .accessibilityLabel(done.remembered
            ? L("已记住「\(done.replacement)」", "Remembered “\(done.replacement)”")
            : L("记住「\(done.replacement)」", "Remember “\(done.replacement)”"))
    }

    static func short(_ text: String) -> String {
        text.count > 8 ? String(text.prefix(8)) + "…" : text
    }
}

/// The centre button. Idle it is a solid mic; the moment recording starts it
/// becomes the Mac Liquid Glass orb, which keeps flowing through processing
/// and turns back into the mic when the text lands.
struct MicButton: View {
    @ObservedObject var model: KeyboardModel
    @State private var pressStarted: Date?
    /// Turns false on its own when the system takes the touch away, which
    /// `onEnded` isn't told about.
    @GestureState private var isTouching = false
    @State private var pressed = false
    /// The orb leans a little after the finger, towards cancel.
    @State private var drift: CGFloat = 0

    static let size: CGFloat = 84

    private var isRecording: Bool {
        if case .recording = model.phase { return true }
        return false
    }

    private var isLocked: Bool { model.phase == .recording(locked: true) }
    private var cancelZone: Bool { model.isCancelling }
    private var showsOrb: Bool { model.phase != .idle }

    var body: some View {
        ZStack {
            // Siri-coloured glow behind the orb, breathing with the voice.
            Circle()
                .fill(AngularGradient(
                    colors: model.isCommand ? [Caption.teal, Caption.cyan, Caption.teal] : [
                        Color(red: 0.55, green: 0.36, blue: 1.0),
                        Color(red: 1.0, green: 0.42, blue: 0.75),
                        Color(red: 0.36, green: 0.85, blue: 1.0),
                        Color(red: 0.55, green: 0.36, blue: 1.0),
                    ],
                    center: .center
                ))
                .frame(width: Self.size, height: Self.size)
                .blur(radius: 16)
                .scaleEffect(isRecording && !cancelZone ? 0.95 + CGFloat(model.level) * 0.3 : 0.7)
                .opacity(isRecording && !cancelZone ? 0.25 + Double(model.level) * 0.45 : 0)
                .animation(.easeOut(duration: 0.18), value: model.level)
                .allowsHitTesting(false)

            // Prominent Liquid Glass tinted with the ink colour: the one
            // primary control on the keyboard.
            Color.clear
                .frame(width: Self.size, height: Self.size)
                .glassEffect(
                    model.micState == .needsApp ? .regular.interactive() : .regular.tint(KB.mic).interactive(),
                    in: Circle()
                )
                .overlay(
                    Circle().strokeBorder(KB.ink.opacity(model.micState == .needsApp ? 0.45 : 0), lineWidth: 1.5)
                )
                .scaleEffect(showsOrb ? 0.7 : 1)
                .opacity(showsOrb ? 0 : 1)
                .animation(.easeOut(duration: showsOrb ? 0.12 : 0.25), value: showsOrb)

            // Kept mounted (frozen) while idle so the first press shows a
            // ready frame instead of a blank layer.
            LiquidGlassOrb(meter: model.meter, size: Self.size + 8, isFrozen: !showsOrb)
                .scaleEffect(showsOrb ? 1 : 0.75)
                .opacity(showsOrb ? (cancelZone ? 0.35 : 1) : 0)
                .animation(showsOrb ? .spring(response: 0.3, dampingFraction: 0.68) : .easeIn(duration: 0.15), value: showsOrb)

            overlayGlyph
        }
        .frame(width: Self.size + 8, height: Self.size + 8)
        .offset(x: isLocked ? 0 : drift)
        .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.8), value: drift)
        .scaleEffect(pressed && !showsOrb ? 0.94 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressed)
        .animation(.spring(response: 0.38, dampingFraction: 0.72), value: showsOrb)
        .animation(.easeInOut(duration: 0.15), value: cancelZone)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, isTouching, _ in isTouching = true }
                .onChanged { value in
                    if pressStarted == nil {
                        pressStarted = value.time
                        pressed = true
                        KeyFeedback.prepareCrossing()
                        model.micPressed()
                    }
                    guard isRecording, !isLocked else { return }
                    // Sideways only: cancel sits beside the thumb, where it
                    // can be seen, instead of under it.
                    let dx = value.translation.width
                    drift = max(-14, min(0, dx * 0.2))
                    model.micMoved(by: dx)
                }
                .onEnded { lift(at: $0.time, cancelled: false) }
        )
        .onChange(of: isTouching) { _, isTouching in
            guard !isTouching, let started = pressStarted else { return }
            // After `onEnded`, which comes in the same turn if it comes.
            Task {
                guard pressStarted == started else { return }
                lift(at: Date(), cancelled: true)
            }
        }
        .accessibilityLabel(isRecording
            ? L("结束说话", "Finish talking")
            : (model.correction == .none ? L("听写", "Dictate") : L("说出正确内容", "Say what it should be")))
        .accessibilityAction { tap() }
        .accessibilityActions {
            if model.phase == .idle { Button(L("说命令", "Speak a command")) { model.startCommand() } }
        }
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var overlayGlyph: some View {
        if cancelZone {
            Image(systemName: "xmark")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(KB.ink)
                .transition(.scale.combined(with: .opacity))
        } else if isRecording, model.isCommand {
            Image(systemName: VoiceMode.command.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                .transition(.scale.combined(with: .opacity))
        } else if !showsOrb {
            Image(systemName: model.micState == .needsApp ? "mic" : (model.correction == .none ? "mic.fill" : "pencil"))
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(model.micState == .needsApp ? KB.ink : KB.micGlyph)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private func lift(at time: Date, cancelled: Bool) {
        let held = time.timeIntervalSince(pressStarted ?? time)
        pressStarted = nil
        pressed = false
        drift = 0
        model.micReleased(after: held, cancelled: cancelled)
    }

    private func tap() {
        model.micPressed()
        model.micReleased(after: 0)
    }
}

struct SideKey: View {
    let systemImage: String
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 18, weight: .medium))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(KB.ink.opacity(enabled ? 1 : 0.32))
            .frame(width: 64, height: 56)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .glassEffect(.regular.tint(KB.functionTint).interactive(enabled), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .disabled(!enabled)
    }
}

/// A side key the held mic finger can slide to. It grows and takes its
/// colour as the finger comes closer, and is fully lit once letting go
/// would act. It can be tapped too.
struct SlideTargetKey: View {
    let systemImage: String
    let title: String
    /// 0 at rest, 1 when the finger reaches the threshold.
    let pull: CGFloat
    let armed: Bool
    let tint: Color
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 18, weight: armed ? .bold : .medium))
                Text(title).font(.system(size: 11, weight: armed ? .semibold : .regular))
            }
            .foregroundStyle(armed ? Color.white : KB.ink.opacity(0.55 + 0.45 * pull))
            .frame(width: 64, height: 56)
            .background(shape.fill(tint.opacity(armed ? 0.9 : 0.35 * pull)))
            .contentShape(shape)
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .glassEffect(.regular.tint(KB.functionTint).interactive(), in: shape)
        .scaleEffect(1 + 0.08 * pull + (armed ? 0.06 : 0))
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: pull)
        .animation(.spring(response: 0.22, dampingFraction: 0.6), value: armed)
    }
}

/// Delete key that repeats while held, speeding up after a while. Sliding
/// up turns it into clear, which acts on letting go there.
struct RepeatingKey: View {
    let systemImage: String
    let title: String
    let action: () -> Void
    /// Called with how many deletes the press made before it slid up.
    let clear: (Int) -> Void

    @State private var armed = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: armed ? "xmark" : systemImage).font(.system(size: 18, weight: armed ? .bold : .medium))
            Text(armed ? L("清空", "Clear") : title).font(.system(size: 11, weight: armed ? .semibold : .regular))
        }
        .foregroundStyle(armed ? Color.white : KB.ink)
        .frame(width: 64, height: 56)
        .background(shape.fill(Bar.recording.opacity(armed ? 0.9 : 0)))
        .glassEffect(.regular.tint(KB.functionTint).interactive(), in: shape)
        .scaleEffect(armed ? 1.08 : 1)
        .animation(.spring(response: 0.22, dampingFraction: 0.6), value: armed)
        .contentShape(Rectangle())
        .modifier(KeyRepeat(
            feedback: .delete,
            accelerates: true,
            swipeUp: .init(armed: $armed, action: clear),
            action: action
        ))
        .accessibilityLabel(title)
        .accessibilityHint(L("上划清空全部", "Swipe up to clear everything"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityAction(named: L("清空全部", "Clear all")) { clear(0) }
    }
}

/// A key on the bottom row. Character keys can repeat while held; the rest
/// act once on release, like the system keyboard's return and globe keys.
struct KeyCap: View {
    var title: String? = nil
    var systemImage: String? = nil
    var function = false
    var width: CGFloat? = nil
    var repeats = false
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    var body: some View {
        if repeats {
            face
                .glassEffect(.regular.tint(function ? KB.functionTint : KB.keyTint).interactive(), in: shape)
                .modifier(KeyRepeat(feedback: function ? .modifier : .character, action: action))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
        } else {
            Button(action: action) { face }
                .buttonStyle(KeyPressStyle(feedback: function ? .modifier : .character))
                .glassEffect(.regular.tint(function ? KB.functionTint : KB.keyTint).interactive(), in: shape)
        }
    }

    private var face: some View {
        Group {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 18))
            } else if let title {
                Text(title).font(.system(size: 16))
            }
        }
        .foregroundStyle(KB.ink)
        .frame(maxWidth: width == nil ? .infinity : width, maxHeight: .infinity)
        .frame(width: width)
        .contentShape(shape)
    }
}
