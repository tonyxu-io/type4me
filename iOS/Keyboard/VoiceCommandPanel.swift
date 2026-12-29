import SwiftUI

/// Which of the two a recording is. It slides over to the command when the
/// mic is held long enough. It only shows: the finger on the mic chooses.
struct VoiceModePill: View {
    let mode: VoiceMode

    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(VoiceMode.allCases, id: \.self) { mode in
                let isCurrent = mode == self.mode
                HStack(spacing: 4) {
                    Image(systemName: mode.symbol).font(.system(size: 11, weight: .semibold))
                    Text(mode.title).font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                }
                .foregroundStyle(Color(isCurrent ? TypingColor.selected : TypingColor.ink))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    if isCurrent {
                        Capsule().fill(Color(TypingColor.selection)).matchedGeometryEffect(id: "current", in: space)
                    }
                }
            }
        }
        .padding(2)
        .background(Color(TypingColor.function), in: Capsule())
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: mode)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode.title)
        .accessibilityIdentifier("voice.mode")
    }
}

extension VoiceMode {
    var title: String {
        switch self {
        case .dictation: return L("听写", "Dictation")
        case .command: return L("命令", "Command")
        }
    }

    var symbol: String {
        switch self {
        case .dictation: return "waveform"
        case .command: return "wand.and.stars"
        }
    }
}

/// Over the whole keyboard once a command was said: what was heard, what came
/// of it, and the tap that puts it in the field.
struct VoiceCommandPanel: View {
    @ObservedObject var model: KeyboardModel

    var body: some View {
        VStack(spacing: 6) {
            if let commander = model.commander {
                CommandSteps(
                    commander: commander,
                    close: { model.closeCommand() },
                    sayAgain: { model.startCommand() },
                    review: { model.reviewAssist() }
                )
            } else {
                CommandHeading(instruction: "")
                CommandCard { PanelMessage(symbol: "lock", text: missing) }
                HStack(spacing: 6) {
                    PanelButton(title: L("关闭", "Close")) { model.closeCommand() }
                    PanelButton.missingAssist(model)
                }
                .onAppear { AccessibilityNotification.Announcement(missing).post() }
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
        // As in `TypingView`: touches are dropped where nothing is drawn.
        .background(Color.white.opacity(0.001))
    }

    private var missing: String {
        KeyboardSetupStore.needsNewAssistAgreement
            ? L("命令会把你说的话和要用到的文字发给处理模型。先在设置里的“AI 辅助”下面查看并同意", "Commands send what you say, and the text they need, to your text model. Review and agree under AI Assist in Settings first")
            : CommandProblem.notAgreed.message
    }
}

private struct CommandSteps: View {
    let commander: VoiceCommander
    let close: () -> Void
    let sayAgain: () -> Void
    let review: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            CommandHeading(instruction: commander.instruction)
            content
            HStack(spacing: 6) { buttons }
        }
        .animation(.easeInOut(duration: 0.2), value: commander.step)
        .onAppear { announce(commander.step) }
        .onChange(of: commander.step) { _, step in announce(step) }
    }

    @ViewBuilder
    private var content: some View {
        switch commander.step {
        case .idle:
            CommandCard { EmptyView() }
        case .asking:
            CommandCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Color(TypingColor.selected))
                        Text(L("正在写…", "Writing…"))
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color(TypingColor.ink))
                    }
                    caption(L("由 \(commander.service) 处理", "Handled by \(commander.service)"))
                    context
                }
            }
        case .ready(let result):
            CommandCard(insert: accept) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Text(L("预览", "Preview"))
                        Spacer(minLength: 8)
                        Image(systemName: "hand.tap").accessibilityHidden(true)
                        Text(L("点一下插入", "Tap to insert"))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(TypingColor.selected))
                    Text(result.text)
                        .font(.system(size: 18))
                        .foregroundStyle(Color(TypingColor.ink))
                        .multilineTextAlignment(.leading)
                    if let replaced = result.placement.replaced {
                        caption(L("替换：\(replaced)", "Replaces: \(replaced)"))
                    }
                    context
                }
            }
            .accessibilityHint(L("插入输入框，不会发送，可以撤销", "Puts it in the field without sending it. You can undo it"))
            .accessibilityIdentifier("command.preview")
        case .stopped(let problem):
            CommandCard { PanelMessage(symbol: problem.symbol, text: problem.message) }
        }
    }

    @ViewBuilder
    private var context: some View {
        if let copied = commander.copied { caption(L("复制的消息：\(copied)", "Copied message: \(copied)")) }
    }

    @ViewBuilder
    private var buttons: some View {
        switch commander.step {
        case .idle, .asking:
            PanelButton(title: L("取消", "Cancel"), action: close)
        case .ready(let result):
            PanelButton(title: L("不用了", "Discard"), action: close)
            PanelButton(title: L("换一个", "Try Again")) { commander.retry() }
            PanelButton(title: result.placement.buttonTitle, isMain: true, action: accept)
                .accessibilityIdentifier("command.insert")
        case .stopped(let problem):
            PanelButton(title: L("关闭", "Close"), action: close)
            switch problem {
            case .notAgreed:
                PanelButton(title: L("查看授权", "Review Approval"), isMain: true, action: review)
            case .failed:
                PanelButton(title: L("重说", "Say Again"), action: sayAgain)
                PanelButton(title: L("再试一次", "Try Again"), isMain: true) { commander.retry() }
            case .nothingCopied, .tooLong, .unclear, .fieldChanged, .privateText:
                PanelButton(title: L("重说", "Say Again"), isMain: true, action: sayAgain)
            case .privateField:
                EmptyView()
            }
        }
    }

    private func accept() {
        if commander.accept() { close() }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
            .multilineTextAlignment(.leading)
            .lineLimit(2)
    }

    private func announce(_ step: VoiceCommander.Step) {
        switch step {
        case .idle: break
        case .asking: AccessibilityNotification.Announcement(L("正在写", "Writing")).post()
        case .ready(let result): AccessibilityNotification.Announcement(L("预览：\(result.text)", "Preview: \(result.text)")).post()
        case .stopped(let problem): AccessibilityNotification.Announcement(problem.message).post()
        }
    }
}

private struct CommandHeading: View {
    let instruction: String

    var body: some View {
        HStack(spacing: 8) {
            Label(VoiceMode.command.title, systemImage: VoiceMode.command.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(TypingColor.accentOnPlate))
                .fixedSize()
            if !instruction.isEmpty {
                Text(instruction)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(TypingColor.ink))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: TypingMetrics.barHeight)
        .accessibilityElement(children: .combine)
    }
}

/// With `insert`, all of it is one button, the empty part too. Long text
/// scrolls.
private struct CommandCard<Content: View>: View {
    var insert: (() -> Void)?
    @ViewBuilder let content: Content

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: TypingMetrics.paperRadius, style: .continuous) }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                if let insert {
                    Button(action: insert) { filled(proxy.size.height) }
                        .buttonStyle(KeyPressStyle(feedback: .modifier))
                } else {
                    filled(proxy.size.height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectHidden(true, for: .all)
        }
        .surface(TypingColor.selection, in: shape)
        .overlay { if insert != nil { shape.strokeBorder(Color(TypingColor.selected), lineWidth: 1.5).allowsHitTesting(false) } }
        .clipShape(shape)
    }

    private func filled(_ height: CGFloat) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: height, alignment: .top)
            .contentShape(Rectangle())
    }
}

private extension CommandPlacement {
    var buttonTitle: String {
        switch self {
        case .atCursor: return L("插入", "Insert")
        case .overSelection: return L("替换所选", "Replace Selection")
        case .overBefore: return L("替换", "Replace")
        }
    }
}

private extension CommandProblem {
    var message: String {
        switch self {
        case .notAgreed: return L("命令会把你说的话和要用到的文字发给处理模型。先在设置里打开“AI 辅助”并同意", "Commands send what you say, and the text they need, to your text model. Turn on AI Assist in Settings and agree first")
        case .privateField: return L("这个输入框可能涉及隐私，不能用命令。轻点麦克风可以听写", "This field may be private, so commands are off here. Tap the mic to dictate")
        case .privateText: return L("这里有像密码或验证码的内容，不发送", "Something here looks like a password or code, so nothing is sent")
        case .tooLong: return L("文字太长，选短一点或复制短一点的再试", "That's too much text. Select or copy a shorter part")
        case .nothingCopied: return L("剪贴板里没有文字。先复制消息，再说一次", "There's no copied text. Copy the message, then say it again")
        case .fieldChanged: return L("输入框或文字变了，没有插入", "The field or its text changed, so nothing was inserted")
        case .unclear: return L("没听懂要写什么。换个说法，比如“回复姑姑，我周六到”", "Not sure what to write. Try something like “Reply to my aunt that I'll be there Saturday”")
        case .failed(let outcome): return outcome.summary
        }
    }

    var symbol: String {
        switch self {
        case .notAgreed, .privateField, .privateText: return "lock"
        case .tooLong, .fieldChanged: return "text.cursor"
        case .nothingCopied: return "doc.on.clipboard"
        case .unclear: return "questionmark.circle"
        case .failed: return "exclamationmark.circle"
        }
    }
}
