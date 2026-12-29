import SwiftUI
import UIKit

/// Over the panel, in place of the candidates. Only says what the panel is
/// for: the drafts are in one place, below, and nothing up here takes a tap.
struct ReplyHeading: View {
    let replier: Replier

    var body: some View {
        PanelTitle(text: text)
            .frame(maxHeight: .infinity)
    }

    private var text: String {
        switch replier.step {
        case .reading: return L("正在识别截图…", "Reading the screenshot…")
        case .asking: return L("正在拟回复…", "Drafting replies…")
        case .ready: return L("点一条插入，不会发送", "Tap a draft to insert it. It isn't sent")
        case .idle, .stopped: return L("回复", "Reply")
        }
    }
}

/// Over the keys: the drafts in full, each a button, and the copied message
/// or screenshot.
struct ReplyPanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        Group {
            if let replier = model.replier {
                ReplySteps(replier: replier, inserted: { typing.closePanel() }, close: { close() }, review: { model.reviewAssist() })
                    .onAppear { replier.show() }
                    .onDisappear { replier.close() }
            } else {
                VStack(spacing: 6) {
                    PanelCard { PanelMessage(symbol: "lock", text: missing) }
                    HStack(spacing: 6) {
                        PanelButton(title: L("关闭", "Close")) { close() }
                        PanelButton.missingAssist(model)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func close() {
        model.dismissReply()
        typing.closePanel()
    }

    private var missing: String {
        guard model.hasFullAccess else {
            return L("拟回复要读取剪贴板，先在系统设置里打开“允许完全访问”", "Drafting a reply reads the clipboard. Turn on Allow Full Access in Settings first")
        }
        return KeyboardSetupStore.needsNewAssistAgreement
            ? L("拟回复会把复制的消息发给处理模型。先在设置里的“AI 辅助”下面查看并同意", "Drafting a reply sends the copied message to your text model. Review and agree under AI Assist in Settings first")
            : ReplyProblem.notAgreed.message
    }
}

private struct ReplySteps: View {
    let replier: Replier
    let inserted: () -> Void
    let close: () -> Void
    let review: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if case .ready(let drafts) = replier.step {
                draftList(drafts)
            } else {
                PanelCard { content }
            }
            HStack(spacing: 6) {
                PanelButton(title: L("关闭", "Close"), action: close)
                nextStep
            }
        }
        .onChange(of: replier.step) { _, step in
            switch step {
            case .ready(let drafts): announce(L("\(drafts.count) 条回复草稿", drafts.count == 1 ? "1 reply draft" : "\(drafts.count) reply drafts"))
            case .stopped(let problem): announce(problem.message)
            case .idle, .reading, .asking: break
            }
        }
    }

    @ViewBuilder
    private var nextStep: some View {
        switch replier.step {
        case .reading, .asking: EmptyView()
        case .ready: PanelButton(title: L("换一批 · 再发一次", "Try Again · Sends Again")) { replier.ask() }
        case .idle:
            if replier.preview?.kind == .nothing {
                PanelButton(title: L("复制好了", "I've Copied It"), isMain: true) { replier.open() }
            } else {
                PanelButton(title: L("发送并拟回复", "Send & Draft Replies"), isMain: true) { replier.ask() }
                    .accessibilityHint(L("读取剪贴板，发给 \(replier.service)。不会替你发消息", "Reads the clipboard and sends it to \(replier.service). No message is sent for you"))
                    .accessibilityIdentifier("reply.send")
            }
        case .stopped(.notAgreed), .stopped(.pictureNotAgreed): PanelButton(title: L("查看授权", "Review Approval"), isMain: true, action: review)
        case .stopped(.privateField): EmptyView()
        // Shows what is on the clipboard now, before any of it is sent.
        case .stopped: PanelButton(title: L("重新查看", "Review Again"), isMain: true) { replier.open() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch replier.step {
        case .idle:
            switch replier.preview?.kind ?? .nothing {
            case .text:
                PanelSource(
                    source: L("复制的文字", "Copied text"), recipient: replier.service,
                    scope: L("点了发送才会读取剪贴板并发出。草稿不会替你发给对方", "The clipboard is read and sent only when you tap Send. Drafts are never sent to anyone for you"),
                    excerpt: replier.preview?.excerpt
                )
            case .picture:
                PanelSource(
                    source: L("聊天截图", "Chat screenshot"), recipient: replier.service,
                    scope: L("点了发送后，先在本机识别文字、检查私密内容，再发出截图本身；处理模型看不了图片时，改发识别出的文字", "Once you tap Send, its text is read and checked for private content on this iPhone. Then the screenshot itself is sent, or that text if the model can't view pictures")
                )
            case .nothing:
                PanelMessage(symbol: "doc.on.clipboard", text: L("先复制对方的消息或聊天截图", "Copy the message or a screenshot of the chat first"))
            }
        case .reading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                caption(L("正在本机识别截图，还没有发送…", "Reading the screenshot on this iPhone. Nothing is sent yet…"))
            }
        case .asking:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    caption(L("已发给 \(replier.service)，正在拟回复…", "Sent to \(replier.service), drafting…"))
                }
                original
            }
        case .ready: EmptyView()
        case .stopped(let problem):
            PanelMessage(symbol: problem.symbol, text: problem.message)
        }
    }

    /// Not in a card: each draft is one of its own, so that it looks like
    /// something to tap.
    private func draftList(_ drafts: [ReplyDraft]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(drafts, id: \.tone) { draft in
                    DraftRow(draft: draft) { if replier.choose(draft) { inserted() } }
                        .accessibilityIdentifier("reply.draft.\(draft.tone.rawValue)")
                }
                VStack(alignment: .leading, spacing: 4) {
                    if replier.screenshot == nil, !replier.usesScreenshotText { caption(L("对方的消息", "Their message")) }
                    original
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectHidden(true, for: .all)
        .frame(maxHeight: .infinity)
    }

    /// What was sent: the message, the screenshot, or the text read in it.
    @ViewBuilder
    private var original: some View {
        if replier.usesScreenshotText {
            caption(L("处理模型看不了图片，草稿依据的是截图里识别出的文字，已发送：", "The text model can't view pictures, so the drafts go by the text read in your screenshot, which was sent:"))
        } else if let picture = replier.screenshot.flatMap(UIImage.init(data:)) {
            caption(L("已发送的截图", "The screenshot sent"))
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 160)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel(L("发送的聊天截图", "The chat screenshot that was sent"))
        }
        if let message = replier.message {
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Color(TypingColor.secondary))
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// One draft in full, over the whole width, under the name of its tone. A tap
/// puts it in the field.
private struct DraftRow: View {
    let draft: ReplyDraft
    let insert: () -> Void

    var body: some View {
        Button(action: insert) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.tone.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(TypingColor.secondary))
                    Text(draft.text)
                        .font(.system(size: 16))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18, weight: .medium))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color(TypingColor.ink))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(DraftRowStyle())
        .accessibilityLabel(L("\(draft.tone.title)的回复：\(draft.text)", "\(draft.tone.title) reply: \(draft.text)"))
        .accessibilityHint(L("插入到光标处，不会发送", "Puts it at the cursor. It isn't sent"))
    }
}

/// Looks like a key, pressed too.
private struct DraftRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .panelSurface(configuration.isPressed ? TypingColor.keyPressed : TypingColor.key)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(.character) }
            }
    }
}

private extension ReplyTone {
    var title: String {
        switch self {
        case .short: return L("简短", "Short")
        case .warm: return L("亲切", "Warm")
        case .formal: return L("正式", "Formal")
        }
    }
}

private extension ReplyProblem {
    var message: String {
        switch self {
        case .nothingCopied: return L("剪贴板里没有可用的文字或截图。先复制对方的消息或聊天截图；iOS 问是否允许粘贴时选允许", "There's no text or screenshot to use on the clipboard. Copy the message or a screenshot of the chat first, and allow pasting if iOS asks")
        case .tooLong: return L("复制的内容超过 \(ReplySource.maxLength) 个字，只复制要回复的那一段再试", "The copied text is over \(ReplySource.maxLength) characters. Copy just the part to answer")
        case .unreadablePicture: return L("这张图片里没有识别出文字，不发送。复制一张聊天截图再试", "No text was found in this picture, so it isn't sent. Copy a screenshot of the chat and try again")
        case .pictureNotAgreed: return L("用截图拟回复会把聊天截图发给处理模型。先在设置里的“AI 辅助”下面查看并同意；复制文字仍可直接用", "Replying to a screenshot sends it to your text model. Review and agree under AI Assist in Settings first. Copied text still works")
        case .privateCopy: return L("复制的内容像密码或验证码，不发送", "The copied text looks like a password or code, so it isn't sent")
        case .privateField: return L("这个输入框可能是私密内容，不拟回复", "This field may be private, so no reply is drafted here")
        case .notAgreed: return L("拟回复会把复制的消息发给处理模型。先在设置里打开“AI 辅助”并同意", "Drafting a reply sends the copied message to your text model. Turn on AI Assist in Settings and agree first")
        case .fieldChanged: return L("输入框换了，刚才的草稿作废", "The text field changed, so those drafts are gone")
        case .failed(let outcome): return outcome.summary
        }
    }

    var symbol: String {
        switch self {
        case .nothingCopied, .tooLong: return "doc.on.clipboard"
        case .unreadablePicture: return "photo"
        case .privateCopy, .privateField, .notAgreed, .pictureNotAgreed: return "lock"
        case .fieldChanged: return "text.cursor"
        case .failed: return "exclamationmark.circle"
        }
    }
}
