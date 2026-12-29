import SwiftUI

extension KeyboardModel {
    /// A tap on a chip opens a panel that shows what would be sent, and to
    /// whom. Sending it and changing the field are taps in there.
    func take(_ chip: AssistChip, _ typing: TypingModel) {
        guard typing.choose(chip) else { return }
        switch chip {
        case .correct: rewriter?.prepare(.correct)
        case .translate: rewriter?.prepare(.translate)
        case .rewrite: rewriter?.prepare(Self.lastRewriteStyle)
        case .reply: previewReply()
        case .quickPhrases: break
        case .undo: undoLastInsertion()
        case .redo: redoUndoneInsertion()
        }
    }

    func correct(_ typing: TypingModel) {
        guard !hasSelection, let proofreader else {
            typing.open(.rewrite)
            rewriter?.prepare(.correct)
            return
        }
        typing.open(.proofread)
        proofreader.open()
    }

    func translate(_ typing: TypingModel) {
        typing.open(.rewrite)
        rewriter?.prepare(.translate)
    }

    func rewrite(_ typing: TypingModel) {
        typing.open(.rewrite)
        rewriter?.prepare(Self.lastRewriteStyle)
    }

    func reply(_ typing: TypingModel) {
        typing.open(.reply)
        previewReply()
    }

    private static var lastRewriteStyle: RewriteStyle {
        SharedSettings.lastRewriteStyle.flatMap(RewriteStyle.init(rawValue:)) ?? .polite
    }
}

/// Always at the left end, on both layers. Never wider or narrower, so that
/// the words beside it stay put.
struct AssistantButton: View {
    let typing: TypingModel
    var proofreader: Proofreader?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 50

    var body: some View {
        Button { typing.toggleAssistant() } label: {
            symbol
                .foregroundStyle(Color(TypingColor.ink))
                .frame(width: Self.width, height: 34)
                .contentShape(Rectangle().inset(by: -7))
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .glassEffect(.regular.tint(KB.keyTint).interactive(), in: Capsule())
        .overlay(alignment: .topTrailing) {
            if found > 0, !typing.showsAssistant {
                Text("\(found)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(TypingColor.selected))
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Color(TypingColor.selection), in: Capsule())
                    .offset(x: 2, y: -3)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(typing.showsAssistant ? L("关闭 AI 助手", "Close AI Assistant") : L("AI 助手", "AI Assistant"))
        .accessibilityValue(found > 0 ? ProofreadBar.found(found) : "")
        .accessibilityHint(typing.showsAssistant ? "" : L("纠错、改写、回复、翻译、快捷短语和语音命令", "Correct, rewrite, reply, translate, quick phrases and voice commands"))
        .accessibilityIdentifier("typing.assistant")
    }

    private var found: Int { proofreader?.edits.count ?? 0 }

    /// The sparkles turn blue and breathe while the text model is asked.
    @ViewBuilder
    private var symbol: some View {
        let sparkles = Image(systemName: "sparkles").font(.system(size: 17, weight: .medium))
        if typing.showsAssistant {
            Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
        } else if !typing.isAskingModel {
            sparkles
        } else if reduceMotion {
            sparkles.foregroundStyle(Color(TypingColor.accentOnPlate))
        } else {
            sparkles.foregroundStyle(Color(TypingColor.accentOnPlate)).phaseAnimator([false, true]) { content, exhaled in
                content.opacity(exhaled ? 0.5 : 1).scaleEffect(exhaled ? 0.9 : 1)
            } animation: { _ in .easeInOut(duration: 1.1) }
        }
    }
}

/// What fits the text or the copy right now, as one icon at the end of the
/// bar. Its room is kept while there is none, so nothing beside it moves.
struct AssistChipButton: View {
    let model: KeyboardModel
    let typing: TypingModel

    static let width: CGFloat = 44

    var body: some View {
        ZStack {
            if let chip = typing.chip {
                Button { model.take(chip, typing) } label: {
                    Image(systemName: chip.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(TypingColor.ink))
                        .frame(width: Self.width, height: TypingMetrics.barHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(KeyPressStyle(feedback: .modifier))
                .accessibilityLabel(chip.title)
                .accessibilityHint(chip.hint)
                .accessibilityIdentifier("typing.chip.\(chip)")
            }
        }
        .frame(width: Self.width, height: TypingMetrics.barHeight)
    }
}

extension AssistChip {
    var title: String {
        switch self {
        case .correct: return L("纠错", "Correct")
        case .translate: return L("翻译", "Translate")
        case .rewrite: return L("改写", "Rewrite")
        case .reply: return L("回复", "Reply")
        case .quickPhrases: return L("快捷短语", "Quick Phrases")
        case .undo: return L("撤销", "Undo")
        case .redo: return L("重做", "Redo")
        }
    }

    var symbol: String {
        switch self {
        case .correct: return "text.badge.checkmark"
        case .translate: return "translate"
        case .rewrite: return "wand.and.sparkles"
        case .reply: return "arrowshape.turn.up.left"
        case .quickPhrases: return "text.quote"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        }
    }

    var hint: String {
        switch self {
        case .correct: return L("改正选中的或刚打的文字里的错字、拼音手误和语法。先看会发送什么，点了发送才会发出，替换前还能预览", "Fixes typos, pinyin slips and grammar in what you selected or just typed. Shows what would be sent, sends it only when you tap Send, and you see the result before anything is replaced")
        case .translate, .rewrite: return L("先看会发送什么、发给谁。点了发送才会发出，替换前还能预览", "Shows what would be sent, and to whom. It's sent only when you tap Send, and you see the result before anything is replaced")
        case .reply: return L("先看会发送什么、发给谁。点了发送才会读取剪贴板；草稿点了才插入，不会替你发消息", "Shows what would be sent, and to whom. The clipboard is read only when you tap Send, and a draft goes in only when you tap it. No message is sent for you")
        case .quickPhrases: return L("在本机，不会发送", "On this iPhone. Nothing is sent")
        case .undo, .redo: return ""
        }
    }
}

/// The name of a panel, beside the button that closes it.
struct PanelTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color(TypingColor.ink))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Over the assistant, in place of the words. What isn't about the text is up
/// here as icons.
struct AssistantHeading: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        HStack(spacing: 0) {
            if let notice = model.notice {
                NoticeLine(notice: notice)
            } else {
                PanelTitle(text: L("AI 助手", "AI Assistant"))
                if typing.surface == .typing {
                    icon("mic.fill", L("大麦克风", "Big Mic")) { typing.show(.voice) }
                        .accessibilityIdentifier("typing.voicePanel")
                } else if typing.isEnabled {
                    icon("keyboard", L("打字", "Typing")) { typing.show(.typing) }
                }
                icon("keyboard.chevron.compact.down", L("收起键盘", "Hide keyboard")) { model.dismissKeyboard() }
                    .accessibilityIdentifier("keyboard.hide")
            }
            icon("gearshape", L("打开 \(Brand.name) 设置", "Open \(Brand.name) Settings")) { model.openSettings() }
                .accessibilityIdentifier("assistant.settings")
        }
        .padding(.trailing, 4)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .frame(width: 44, height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityLabel(label)
    }
}

/// Everything the keyboard can do besides typing and dictating. Drawn over the
/// keys: a system menu may be cut off at the keyboard's edge. All of it fits,
/// so nothing scrolls. What is written for you comes first and says what it
/// does; the voice command stands apart.
struct AssistantPanel: View {
    let model: KeyboardModel
    let typing: TypingModel

    private static let rowHeight: CGFloat = 52
    private var found: Int { model.proofreader?.edits.count ?? 0 }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                card(.correct, found > 0 ? L("\(ProofreadBar.found(found))，点开查看", "\(ProofreadBar.found(found)). Tap to see") : L("改正刚打的或选中的文字。先看再发送", "Fixes what you typed or select. Review, then send"), symbolColor: TypingColor.voice) { model.correct(typing) }
                card(.rewrite, L("更礼貌或更简短。先看再发送", "Politer or shorter. Review, then send")) { model.rewrite(typing) }
                card(.reply, L("用复制的内容拟草稿。先看再发送", "Drafts from what you copied. Review, then send")) { model.reply(typing) }
            }
            HStack(spacing: 6) {
                tile(.translate) { model.translate(typing) }
                tile(.quickPhrases, detail: L("本机", "On device")) { typing.open(.quickPhrases) }
            }
            .frame(height: Self.rowHeight)
            command
                .frame(height: Self.rowHeight)
                .padding(.top, 4)
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func card(_ chip: AssistChip, _ detail: String, symbolColor: UIColor = TypingColor.ink, action: @escaping () -> Void) -> some View {
        button(chip, action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: chip.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(symbolColor))
                    Text(chip.title)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(TypingColor.secondary))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func tile(_ chip: AssistChip, detail: String? = nil, action: @escaping () -> Void) -> some View {
        button(chip, action: action) { row(chip.title, detail: detail, symbol: chip.symbol) }
    }

    private func button(_ chip: AssistChip, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action, label: label)
            .buttonStyle(PanelTileStyle())
            .accessibilityLabel(chip.title)
            .accessibilityHint(chip.hint)
            .accessibilityIdentifier("assistant.\(chip)")
    }

    private var command: some View {
        Button {
            // The panel stays, with the explanation above it.
            guard model.hasFullAccess else {
                model.explainFullAccess()
                return
            }
            typing.willRecord()
            model.startCommand()
        } label: {
            row(L("说出命令", "Speak a Command"), symbol: VoiceMode.command.symbol, symbolColor: TypingColor.voice)
        }
        .buttonStyle(PanelTileStyle())
        .accessibilityLabel(L("说出命令", "Speak a Command"))
        .accessibilityHint(L("也可以按住麦克风", "Or hold the mic"))
        .accessibilityIdentifier("assistant.command")
    }

    private func row(_ title: String, detail: String? = nil, symbol: String, symbolColor: UIColor = TypingColor.ink) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color(symbolColor))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(TypingColor.secondary))
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Looks and darkens like a key.
struct PanelTileStyle: ButtonStyle {
    var feedback = KeyFeedback.Kind.modifier

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(TypingColor.ink))
            .panelSurface(configuration.isPressed ? TypingColor.keyPressed : TypingColor.key)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(feedback) }
            }
    }
}

/// The panels both layers have, as tall as the keys.
struct AssistPanels: View {
    let model: KeyboardModel
    let typing: TypingModel
    let panel: TypingModel.Panel

    var body: some View {
        switch panel {
        case .candidates: EmptyView()
        case .assistant: AssistantPanel(model: model, typing: typing)
        case .rewrite: RewritePanel(model: model, typing: typing)
        case .proofread: ProofreadPanel(model: model, typing: typing)
        case .reply: ReplyPanel(model: model, typing: typing)
        case .quickPhrases: QuickPhrasePanel(model: model, typing: typing)
        case .review: ReviewPanel(model: model, typing: typing)
        }
    }
}

/// Once, for who had the mic on something it no longer does. Nothing around
/// the cursor is sent before this was answered.
struct ChangeNotice: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
            button(L("设置", "Settings")) {
                model.confirmChangeNotice()
                model.openSettings()
            }
            button(L("知道了", "Got It")) { model.confirmChangeNotice() }
        }
        .padding(.horizontal, 8)
        .frame(height: TypingMetrics.barHeight)
    }

    /// Translate only works with AI Assist on.
    private var text: String {
        model.rewriter != nil
            ? L("现在轻点就是听写，按住可以说命令。要翻译，打完字点左边的 ✦。", "Tap the mic to dictate, hold it for a command. To translate, type and then tap ✦ on the left.")
            : L("现在轻点就是听写。要用翻译和命令，先在设置里打开「AI 辅助」。", "Tap the mic to dictate. For Translate and commands, turn on AI Assist in Settings first.")
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 30)
                .surface(TypingColor.key, in: Capsule())
                .frame(minWidth: 44)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }
}
