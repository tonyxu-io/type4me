import SwiftUI
import UIKit

/// Over the keys: how to rewrite, a preview, and the button that puts it in.
struct RewritePanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        Group {
            if let rewriter = model.rewriter {
                RewriteSteps(rewriter: rewriter, proofread: { model.hasSelection || model.proofreader == nil ? nil : { model.correct(typing) } }, close: { typing.closePanel() }, review: { model.reviewAssist() }, copy: { model.copyCorrection($0) })
                    .onAppear { rewriter.show() }
                    .onDisappear { rewriter.close() }
            } else {
                VStack(spacing: 6) {
                    PanelCard { PanelMessage(symbol: "lock", text: missing) }
                    HStack(spacing: 6) {
                        PanelButton(title: L("关闭", "Close")) { typing.closePanel() }
                        if model.hasFullAccess, !model.llmConfigured {
                            PanelButton(title: L("打开设置", "Open Settings"), isMain: true) { model.openSettings() }
                        } else {
                            PanelButton.missingAssist(model)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var missing: String {
        guard model.hasFullAccess else {
            return L("纠错和改写要在系统设置里打开“允许完全访问”", "Turn on Allow Full Access in Settings to correct or rewrite text")
        }
        guard model.llmConfigured else {
            return L("还没有处理模型。先在设置里添加一个，才能纠错和改写", "There's no text model yet. Add one in Settings to correct or rewrite text")
        }
        return KeyboardSetupStore.needsNewAssistAgreement
            ? L("纠错和改写会把文字发给处理模型。先在设置里的“AI 辅助”下面查看并同意", "Correcting or rewriting sends text to your text model. Review and agree under AI Assist in Settings first")
            : RewriteProblem.notAgreed.message
    }
}

private struct RewriteSteps: View {
    let rewriter: Rewriter
    /// Where Correct leads without a selection, if anywhere.
    let proofread: () -> (() -> Void)?
    let close: () -> Void
    let review: () -> Void
    let copy: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(RewriteStyle.allCases, id: \.self) { style in
                    StyleButton(
                        title: style.title,
                        detail: style == .translate ? rewriter.target.shortTag : nil,
                        symbol: style.symbol,
                        isCurrent: style == rewriter.style
                    ) {
                        if style == .correct, let proofread = proofread() { return proofread() }
                        if style.isRemembered { SharedSettings.lastRewriteStyle = style.rawValue }
                        rewriter.prepare(style)
                    }
                    .accessibilityHint(L("只是选择，不会发送", "Only chooses it. Nothing is sent"))
                    .disabled(!rewriter.canChoose || style == rewriter.style)
                    .opacity(rewriter.canChoose ? 1 : 0.5)
                }
            }
            PanelCard { content }
            HStack(spacing: 6) {
                PanelButton(title: closeTitle, action: close)
                if case .ready(let style, let text) = rewriter.step, style == .correct || rewriter.source?.losesContent == true {
                    PanelButton(title: L("复制", "Copy")) { copy(text) }
                        .accessibilityHint(L("复制改好的文字，不改动原文", "Copies the corrected text and leaves the original as it is"))
                        .accessibilityIdentifier("rewrite.copy")
                }
                nextStep
            }
        }
        .onChange(of: rewriter.step) { _, step in
            switch step {
            case .ready(.correct, let text): announce(L("纠错后：\(text)", "Corrected: \(text)"))
            case .ready(_, let text): announce(L("改写后：\(text)", "Rewritten: \(text)"))
            case .stopped(let style, let problem): announce(problem.message(for: style))
            case .choosing, .asking: break
            }
        }
    }

    @ViewBuilder
    private var nextStep: some View {
        switch rewriter.step {
        case .choosing:
            if rewriter.source != nil, let style = rewriter.style {
                PanelButton(title: style.sendTitle, isMain: true) { rewriter.ask(style) }
                    .accessibilityHint(L("发给 \(rewriter.service)，先看结果再替换", "Sends it to \(rewriter.service). You see the result before anything is replaced"))
                    .accessibilityIdentifier("rewrite.send")
            }
        case .ready where rewriter.source?.losesContent == true:
            EmptyView()
        case .ready:
            PanelButton(title: rewriter.source?.isSelection == true ? L("替换所选", "Replace Selection") : L("替换", "Replace"), isMain: true) { if rewriter.accept() { close() } }
                .accessibilityHint(L("用改写后的文字替换原文，可以撤销", "Puts the new text in place of the original. You can undo it"))
                .accessibilityIdentifier("rewrite.replace")
        case .stopped(let style?, .failed), .stopped(let style?, .unchanged):
            PanelButton(title: L("再发一次", "Send Again"), isMain: true) { rewriter.ask(style) }
        case .stopped(_, .notAgreed):
            PanelButton(title: L("查看授权", "Review Approval"), isMain: true, action: review)
        case .asking, .stopped:
            EmptyView()
        }
    }

    private var closeTitle: String {
        switch rewriter.step {
        case .ready(.correct, _): return L("取消", "Cancel")
        case .ready: return L("不用了", "Discard")
        case .choosing, .asking, .stopped: return L("关闭", "Close")
        }
    }

    @ViewBuilder
    private var content: some View {
        let original = rewriter.source?.text ?? ""
        switch rewriter.step {
        case .choosing:
            PanelSource(
                source: rewriter.source?.isSelection == true ? L("选中的文字", "Selected text") : L("光标前的文字", "Text before the cursor"),
                recipient: rewriter.service,
                scope: L("还没有发送。只发下面这段，先看结果再替换它", "Not sent yet. Only the text below is sent, and you see the result before it's replaced"),
                excerpt: original
            )
        case .asking(let style):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    caption(style == .correct
                        ? L("已发给 \(rewriter.service)，正在纠错…", "Sent to \(rewriter.service), correcting…")
                        : L("已发给 \(rewriter.service)，正在改写…", "Sent to \(rewriter.service), rewriting…"))
                }
                Text(original)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.secondary))
            }
        case .ready(.correct, let text):
            let changes = TextChanges(from: original, to: text)
            VStack(alignment: .leading, spacing: 6) {
                caption(rewriter.source?.losesContent == true
                    ? L("预览 · 原文有 @ 或附件，替换会弄丢它们，请复制后自己改", "Preview · Replacing would lose the mention or attachment, so copy it and edit yourself")
                    : L("预览 · 改了 \(changes.count) 处 · 还没有替换", "Preview · \(changes.count == 1 ? "1 change" : "\(changes.count) changes") · Nothing replaced yet"))
                Text(changes.highlighted)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.ink))
                    .accessibilityLabel(L("纠错后：\(text)。原文：\(original)", "Corrected: \(text). Original: \(original)"))
                    .accessibilityIdentifier("rewrite.changes")
                PanelButton(title: L("换一个 · 再发一次", "Try Again · Sends Again")) { rewriter.ask(.correct) }
            }
        case .ready(let style, let text):
            VStack(alignment: .leading, spacing: 6) {
                caption(rewriter.source?.losesContent == true
                    ? L("预览 · 原文有 @ 或附件，替换会弄丢它们，请复制后自己改", "Preview · Replacing would lose the mention or attachment, so copy it and edit yourself")
                    : L("预览 · 还没有替换", "Preview · Nothing replaced yet"))
                Text(text)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.ink))
                caption(L("原文：\(original)", "Original: \(original)"))
                PanelButton(title: L("换一个 · 再发一次", "Try Again · Sends Again")) { rewriter.ask(style) }
            }
        case .stopped(let style, let problem):
            PanelMessage(symbol: problem.symbol, text: problem.message(for: style))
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

private struct StyleButton: View {
    let title: String
    let detail: String?
    let symbol: String
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // On a narrow iPhone the words need the room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .medium))
                        .accessibilityHidden(true)
                    words
                }
                words.minimumScaleFactor(0.7)
            }
            .foregroundStyle(Color(isCurrent ? TypingColor.selected : TypingColor.ink))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .panelSurface(isCurrent ? TypingColor.selection : TypingColor.key)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var words: some View {
        Text(detail.map { "\(title) · \($0)" } ?? title)
            .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
            .lineLimit(1)
    }
}

// MARK: - Shared by the panels over the keys

/// Where a panel shows text, as tall as what is left. Long text scrolls.
struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectHidden(true, for: .all)
        .frame(maxHeight: .infinity)
        .panelSurface(TypingColor.key)
    }
}

/// Before anything is sent: what, to whom, and then the text itself.
struct PanelSource: View {
    let source: String
    let recipient: String
    let scope: String
    var excerpt: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(source) → \(recipient)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(TypingColor.ink))
                .accessibilityLabel(L("\(source)，发给 \(recipient)", "\(source), to \(recipient)"))
            Text(scope)
                .font(.system(size: 13))
                .foregroundStyle(Color(TypingColor.secondary))
            if let excerpt {
                Text(excerpt)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.ink))
                    .padding(.top, 2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PanelMessage: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Color(TypingColor.secondary))
                .accessibilityHidden(true)
            Text(text).foregroundStyle(Color(TypingColor.ink))
        }
        .font(.system(size: 15))
    }
}

struct PanelButton: View {
    let title: String
    /// The one thing to do here; at most one at a time.
    var isMain = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: isMain ? .semibold : .regular))
                .foregroundStyle(Color(isMain ? TypingColor.selection : TypingColor.ink))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .panelSurface(isMain ? TypingColor.ink : TypingColor.function)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }
}

extension PanelButton {
    /// The way to what is missing: Full Access is explained in Settings, the
    /// rest is agreed to under AI Assist.
    @MainActor
    static func missingAssist(_ model: KeyboardModel) -> PanelButton {
        model.hasFullAccess
            ? PanelButton(title: L("查看授权", "Review Approval"), isMain: true) { model.reviewAssist() }
            : PanelButton(title: L("打开设置", "Open Settings"), isMain: true) { model.openSettings() }
    }
}

// MARK: - Words

extension RewriteStyle {
    fileprivate var sendTitle: String {
        switch self {
        case .correct: return L("发送并纠错", "Send & Correct")
        case .translate: return L("发送并翻译", "Send & Translate")
        case .polite, .shorter: return L("发送并改写", "Send & Rewrite")
        }
    }

    /// Rewrite opens with the last one of these. The others have a button of
    /// their own.
    fileprivate var isRemembered: Bool { self == .polite || self == .shorter }

    var title: String {
        switch self {
        case .correct: return AssistChip.correct.title
        case .polite: return L("更礼貌", "Politer")
        case .shorter: return L("更简短", "Shorter")
        case .translate: return L("翻译", "Translate")
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .correct: return AssistChip.correct.symbol
        case .polite: return "hands.sparkles"
        case .shorter: return "arrow.down.right.and.arrow.up.left"
        case .translate: return "translate"
        }
    }
}

extension TextChanges {
    /// What went is struck through, what is new stands on blue and is
    /// underlined, so that it doesn't take seeing the color.
    var highlighted: AttributedString {
        pieces.reduce(into: AttributedString()) { whole, piece in
            // A line break that came or went would not be seen.
            let shown = piece.kind == .same ? piece.text : piece.text.replacingOccurrences(of: "\n", with: piece.kind == .added ? "↵\n" : "↵")
            var part = AttributedString(shown)
            switch piece.kind {
            case .same: break
            case .removed:
                part.swiftUI.foregroundColor = Color(TypingColor.secondary)
                part.swiftUI.strikethroughStyle = .single
            case .added:
                part.swiftUI.foregroundColor = Color(TypingColor.spaceWordInk)
                part.swiftUI.backgroundColor = Color(TypingColor.spaceWord)
                part.swiftUI.underlineStyle = .single
            }
            whole += part
        }
    }
}

private extension RewriteProblem {
    func message(for style: RewriteStyle?) -> String {
        self == .unchanged && style == .correct ? L("没有发现要改的地方，原文没动", "Nothing to correct. Your text is unchanged") : message
    }

    var message: String {
        switch self {
        case .nothing: return L("光标前没有文字。先打几个字，或者选中要改的部分", "There's no text before the cursor. Type something, or select what to rewrite")
        case .needsSelection: return L("“读取输入框上下文”关着，先选中要改的文字", "Read Field Context is off, so select the text to rewrite first")
        case .nothingToCorrect: return L("先在输入框里选中要纠错的文字，这里会显示出来", "Select the text to correct in the field, and it shows up here")
        case .tooLong: return L("一次最多改 \(RewriteSource.maxLength) 个字，选中其中一段再试", "Up to \(RewriteSource.maxLength) characters at a time. Select a part of it")
        case .privateText: return L("这里的文字可能是私密内容，不发送", "This may be private, so it isn't sent")
        case .notAgreed: return L("纠错和改写会把文字发给处理模型。先在设置里打开“AI 辅助”并同意", "Correcting or rewriting sends text to your text model. Turn on AI Assist in Settings and agree first")
        case .unchanged: return L("处理模型没有给出更好的写法", "The text model had nothing better to offer")
        case .failed(let outcome): return outcome.summary
        }
    }

    var symbol: String {
        switch self {
        case .nothing, .needsSelection, .nothingToCorrect, .tooLong: return "text.cursor"
        case .privateText, .notAgreed: return "lock"
        case .unchanged: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        }
    }
}
