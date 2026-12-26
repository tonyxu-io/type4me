import SwiftUI

extension KeyboardModel {
    /// A tap on a chip names what is wanted, so it asks at once. The field
    /// changes only from the panel.
    func take(_ chip: AssistChip, _ typing: TypingModel) {
        guard typing.choose(chip) else { return }
        switch chip {
        case .translate: rewriter?.ask(.translate)
        case .rewrite: rewriter?.ask(SharedSettings.lastRewriteStyle.flatMap(RewriteStyle.init(rawValue:)) ?? .polite)
        case .reply: replier?.ask()
        case .quickPhrases: break
        }
    }

    func translate(_ typing: TypingModel) {
        typing.open(.rewrite)
        rewriter?.ask(.translate)
    }
}

/// Always at the left end, on both layers. Never wider or narrower, so that
/// the words beside it stay put.
struct AssistantButton: View {
    let typing: TypingModel

    static let width: CGFloat = 50

    var body: some View {
        Button { typing.toggleAssistant() } label: {
            Image(systemName: typing.showsAssistant ? "xmark" : "sparkles")
                .font(.system(size: typing.showsAssistant ? 14 : 17, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .frame(width: Self.width, height: 34)
                .overlay(alignment: .topTrailing) {
                    AskingDot(isOn: typing.isAskingModel).padding(.top, 5).padding(.trailing, 7)
                }
                .contentShape(Rectangle().inset(by: -7))
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .glassEffect(.regular.tint(KB.keyTint).interactive(), in: Capsule())
        .accessibilityLabel(typing.showsAssistant ? L("关闭 AI 助手", "Close AI Assistant") : L("AI 助手", "AI Assistant"))
        .accessibilityHint(typing.showsAssistant ? "" : L("改写、回复、翻译、快捷短语和语音命令", "Rewrite, reply, translate, quick phrases and voice commands"))
        .accessibilityIdentifier("typing.assistant")
    }
}

/// Breathes while the text model is asked. There at once and slow to go, so
/// that a quick answer is seen too, and one question after another is one
/// light. Drawn over the button, so nothing moves for it.
private struct AskingDot: View {
    let isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isOn { dot.transition(.opacity) }
        }
        .frame(width: 6, height: 6)
        .animation(.easeOut(duration: isOn ? 0.05 : 0.5), value: isOn)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var dot: some View {
        let circle = Circle().fill(Color(TypingColor.ink))
        if reduceMotion {
            circle
        } else {
            circle.phaseAnimator([1, 0.45]) { content, value in
                content.opacity(value)
            } animation: { _ in .easeInOut(duration: 0.7) }
        }
    }
}

/// What fits the text or the copy right now, at the end of the bar.
struct AssistChips: View {
    let model: KeyboardModel
    let typing: TypingModel
    /// All of them, or those for a selection.
    var only: Set<AssistChip>?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(typing.chips.filter { only?.contains($0) ?? true }, id: \.self) { chip in
                AssistChipButton(chip: chip) { model.take(chip, typing) }
            }
        }
        .fixedSize()
    }
}

struct AssistChipButton: View {
    let chip: AssistChip
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(chip.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(minWidth: 40)
                .frame(height: 30)
                .background(Color(TypingColor.key), in: Capsule())
                .padding(.horizontal, 2)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityHint(chip.hint)
        .accessibilityIdentifier("typing.chip.\(chip)")
    }
}

extension AssistChip {
    var title: String {
        switch self {
        case .translate: return L("翻译", "Translate")
        case .rewrite: return L("改写", "Rewrite")
        case .reply: return L("回复", "Reply")
        case .quickPhrases: return L("快捷短语", "Quick Phrases")
        }
    }

    var symbol: String {
        switch self {
        case .translate: return "translate"
        case .rewrite: return "wand.and.sparkles"
        case .reply: return "arrowshape.turn.up.left"
        case .quickPhrases: return "text.quote"
        }
    }

    var hint: String {
        switch self {
        case .translate, .rewrite: return L("把选中的或光标前的文字发给处理模型，先预览再替换", "Sends the selection, or the text before the cursor, to your text model, with a preview before anything is replaced")
        case .reply: return L("把复制的消息或聊天截图发给处理模型，草稿点了才插入，不会发送", "Sends the message or chat screenshot you copied to your text model. A draft goes in only when you tap it, and isn't sent")
        case .quickPhrases: return ""
        }
    }
}

/// Everything the keyboard can do besides typing and dictating. Drawn over the
/// keys: a system menu may be cut off at the keyboard's edge. All of it fits,
/// so nothing scrolls.
struct AssistantPanel: View {
    let model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                tile(.rewrite) { typing.open(.rewrite) }
                tile(.reply) { model.draftReply(typing) }
            }
            HStack(spacing: 6) {
                tile(.translate) { model.translate(typing) }
                tile(.quickPhrases) { typing.open(.quickPhrases) }
            }
            button(L("说出命令", "Speak a Command"), symbol: VoiceMode.command.symbol, color: TypingColor.key, height: 44) {
                typing.willRecord()
                model.startCommand()
            }
            .accessibilityHint(L("也可以按住麦克风", "Or hold the mic"))
            .accessibilityIdentifier("assistant.command")
            HStack(spacing: 6) {
                if typing.surface == .typing {
                    tool(L("大麦克风", "Big Mic"), symbol: "mic.fill") { typing.show(.voice) }
                        .accessibilityIdentifier("typing.voicePanel")
                } else if typing.isEnabled {
                    tool(L("打字", "Typing"), symbol: "keyboard") { typing.show(.typing) }
                }
                tool(L("收起键盘", "Hide"), symbol: "keyboard.chevron.compact.down") { model.dismissKeyboard() }
                    .accessibilityLabel(L("收起键盘", "Hide keyboard"))
                    .accessibilityIdentifier("keyboard.hide")
                tool(L("设置", "Settings"), symbol: "gearshape") { model.openSettings() }
                    .accessibilityLabel(L("打开 Type4Me 设置", "Open Type4Me Settings"))
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func tile(_ chip: AssistChip, action: @escaping () -> Void) -> some View {
        button(chip.title, symbol: chip.symbol, color: TypingColor.key, height: 48, action: action)
            .accessibilityHint(chip == .rewrite ? L("更礼貌或更简短，先预览再替换", "Politer or shorter, with a preview first") : chip.hint)
            .accessibilityIdentifier("assistant.\(chip)")
    }

    private func tool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        button(title, symbol: symbol, color: TypingColor.function, height: 44, size: 14, action: action)
    }

    private func button(_ title: String, symbol: String, color: UIColor, height: CGFloat, size: CGFloat = 16, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: size - 1, weight: .medium))
                Text(title)
                    .font(.system(size: size, weight: size > 14 ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(TypingColor.ink))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Color(color), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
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
        case .reply: ReplyPanel(model: model, typing: typing)
        case .quickPhrases: QuickPhrasePanel(model: model, typing: typing)
        }
    }
}

/// Once, for who had the mic on something it no longer does. Nothing around
/// the cursor is sent before this was answered.
struct ChangeNotice: View {
    let model: KeyboardModel

    var body: some View {
        HStack(spacing: 6) {
            Text(L("现在轻点就是听写，按住可以说命令。翻译请在打字后点「翻译」。", "Tap the mic to dictate, hold it for a command. To translate, type and then tap Translate."))
                .font(.system(size: 12, weight: .medium))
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

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Color(TypingColor.key), in: Capsule())
                .frame(minWidth: 44)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }
}
