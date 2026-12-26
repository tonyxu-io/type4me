import SwiftUI
import UIKit

/// Over the keys: how to rewrite, a preview, and the button that puts it in.
struct RewritePanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        Group {
            if let rewriter = model.rewriter {
                RewriteSteps(rewriter: rewriter, close: { typing.closePanel() }, openSettings: { model.openSettings() })
                    .onAppear { rewriter.show() }
                    .onDisappear { rewriter.close() }
            } else {
                VStack(spacing: 6) {
                    PanelCard { PanelMessage(symbol: "lock", text: missing) }
                    HStack(spacing: 6) {
                        PanelButton(title: L("关闭", "Close")) { typing.closePanel() }
                        PanelButton(title: L("打开设置", "Open Settings"), isMain: true) { model.openSettings() }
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
            return L("改写要在系统设置里打开“允许完全访问”", "Turn on Allow Full Access in Settings to rewrite text")
        }
        return KeyboardSetupStore.needsNewAssistAgreement
            ? L("改写会把文字发给处理模型。先在设置里的“AI 辅助”下面查看并同意", "Rewriting sends text to your text model. Review and agree under AI Assist in Settings first")
            : RewriteProblem.notAgreed.message
    }
}

private struct RewriteSteps: View {
    let rewriter: Rewriter
    let close: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(RewriteStyle.allCases, id: \.self) { style in
                    StyleButton(
                        title: style.title,
                        detail: style == .translate ? rewriter.target.shortTag : nil,
                        symbol: style.symbol,
                        isCurrent: style == current
                    ) {
                        if style != .translate { SharedSettings.lastRewriteStyle = style.rawValue }
                        rewriter.ask(style)
                    }
                    .disabled(rewriter.source == nil || rewriter.step == .asking(style))
                    .opacity(rewriter.source == nil ? 0.5 : 1)
                }
            }
            PanelCard { content }
            HStack(spacing: 6) {
                PanelButton(title: hasPreview ? L("不用了", "Discard") : L("关闭", "Close"), action: close)
                nextStep
            }
        }
        .onChange(of: rewriter.step) { _, step in
            switch step {
            case .ready(_, let text): announce(L("改写后：\(text)", "Rewritten: \(text)"))
            case .stopped(_, let problem): announce(problem.message)
            case .choosing, .asking: break
            }
        }
    }

    @ViewBuilder
    private var nextStep: some View {
        switch rewriter.step {
        case .ready(let style, _):
            PanelButton(title: L("换一个", "Try Again")) { rewriter.ask(style) }
            PanelButton(title: L("替换", "Replace"), isMain: true) { if rewriter.accept() { close() } }
                .accessibilityHint(L("用改写后的文字替换原文，可以撤销", "Puts the new text in place of the original. You can undo it"))
                .accessibilityIdentifier("rewrite.replace")
        case .stopped(let style?, .failed), .stopped(let style?, .unchanged):
            PanelButton(title: L("再试一次", "Try Again"), isMain: true) { rewriter.ask(style) }
        case .stopped(_, .notAgreed):
            PanelButton(title: L("打开设置", "Open Settings"), isMain: true, action: openSettings)
        case .choosing, .asking, .stopped:
            EmptyView()
        }
    }

    private var current: RewriteStyle? {
        switch rewriter.step {
        case .asking(let style), .ready(let style, _): return style
        case .stopped(let style, _): return style
        case .choosing: return nil
        }
    }

    private var hasPreview: Bool {
        if case .ready = rewriter.step { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        let original = rewriter.source?.text ?? ""
        switch rewriter.step {
        case .choosing:
            passage(
                rewriter.source?.isSelection == true ? L("选中的文字", "Selected text") : L("光标前的文字", "Text before the cursor"),
                original,
                note: L("选一种改法后才会发给 \(rewriter.service)", "Sent to \(rewriter.service) only once you choose")
            )
        case .asking:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    caption(L("正在改写…", "Rewriting…"))
                }
                Text(original)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.secondary))
            }
        case .ready(_, let text):
            passage(L("预览", "Preview"), text, note: L("原文：\(original)", "Original: \(original)"))
        case .stopped(_, let problem):
            PanelMessage(symbol: problem.symbol, text: problem.message)
        }
    }

    private func passage(_ title: String, _ text: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            caption(title)
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(Color(TypingColor.ink))
            caption(note)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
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
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .accessibilityHidden(true)
                Text(detail.map { "\(title) · \($0)" } ?? title)
                    .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(Color(isCurrent ? TypingColor.selected : TypingColor.ink))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color(isCurrent ? TypingColor.selection : TypingColor.key), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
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
        .background(Color(TypingColor.key), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .font(.system(size: 15, weight: isMain ? .semibold : .regular))
                .foregroundStyle(Color(isMain ? TypingColor.selection : TypingColor.ink))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Color(isMain ? TypingColor.ink : TypingColor.function), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }
}

// MARK: - Words

extension RewriteStyle {
    var title: String {
        switch self {
        case .polite: return L("更礼貌", "Politer")
        case .shorter: return L("更简短", "Shorter")
        case .translate: return L("翻译", "Translate")
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .polite: return "hands.sparkles"
        case .shorter: return "arrow.down.right.and.arrow.up.left"
        case .translate: return "translate"
        }
    }
}

private extension RewriteProblem {
    var message: String {
        switch self {
        case .nothing: return L("光标前没有文字。先打几个字，或者选中要改的部分", "There's no text before the cursor. Type something, or select what to rewrite")
        case .needsSelection: return L("“读取输入框上下文”关着，先选中要改的文字", "Read Field Context is off, so select the text to rewrite first")
        case .tooLong: return L("一次最多改 \(RewriteSource.maxLength) 个字，选中其中一段再试", "Up to \(RewriteSource.maxLength) characters at a time. Select a part of it")
        case .privateText: return L("这里的文字可能是私密内容，不发送", "This may be private, so it isn't sent")
        case .notAgreed: return L("改写会把文字发给处理模型。先在设置里打开“AI 辅助”并同意", "Rewriting sends text to your text model. Turn on AI Assist in Settings and agree first")
        case .unchanged: return L("处理模型没有给出更好的写法", "The text model had nothing better to offer")
        case .failed(let outcome): return outcome.summary
        }
    }

    var symbol: String {
        switch self {
        case .nothing, .needsSelection, .tooLong: return "text.cursor"
        case .privateText, .notAgreed: return "lock"
        case .unchanged: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        }
    }
}
