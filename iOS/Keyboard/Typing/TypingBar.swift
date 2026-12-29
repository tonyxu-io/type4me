import SwiftUI
import UIKit

/// The assistant at the left, always in the same place; everything else is for
/// words: phrases before typing, candidates while composing. At the right end
/// is one icon: what can be done with the text.
struct TypingBar: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        if let prompt = typing.learning {
            LearningStrip(prompt: prompt, typing: typing)
        } else {
            HStack(spacing: 0) {
                AssistantButton(typing: typing, proofreader: model.proofreader)
                    .padding(.leading, 6)
                words
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Composing comes first: a notice waits until the word is done.
    @ViewBuilder
    private var words: some View {
        if typing.showsAssistant {
            AssistantHeading(model: model, typing: typing)
        } else if typing.isComposing {
            CandidateBar(typing: typing)
        } else if typing.panel == .reply, let replier = model.replier {
            ReplyHeading(replier: replier)
        } else if let notice = model.notice {
            NoticeLine(notice: notice)
        } else if typing.panel == .review {
            PanelTitle(text: L("尚未插入", "Not Inserted"))
        } else if typing.panel == .proofread {
            PanelTitle(text: AssistChip.correct.title)
        } else if model.undelivered != nil {
            UndeliveredChip(count: model.undeliveredCount) { typing.open(.review) }
        } else if model.correction != .none {
            CorrectionChip(model: model, typing: typing)
                .padding(.horizontal, 6)
        } else if model.awaitsChangeNotice {
            ChangeNotice(model: model)
        } else if let proofreader = model.proofreader, proofreader.isInBar {
            ProofreadBar(proofreader: proofreader, typing: typing)
                .padding(.trailing, 6)
        } else {
            HStack(spacing: 0) {
                if !typing.suggestions.isEmpty {
                    SuggestionBar(typing: typing)
                } else if model.clipboardSuggestion == nil {
                    emptyText
                }
                // After the phrases, so that they stay where they are.
                if let text = model.clipboardSuggestion {
                    ClipboardChip(
                        text: text,
                        paste: { model.pasteClipboardSuggestion() },
                        dismiss: { model.putCopyAway() }
                    )
                    .frame(maxWidth: typing.suggestions.isEmpty ? .infinity : 180)
                    .padding(.horizontal, 6)
                }
                AssistChipButton(model: model, typing: typing)
            }
        }
    }

    private var emptyText: some View {
        Text(model.hasFullAccess ? "" : L("打字可用 · 语音需要完全访问", "Typing works · Voice needs Full Access"))
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            // Phrases may take its place a moment later.
            .holdsOrder(typing)
    }
}

/// What was just copied, on one line. A tap pastes it.
struct ClipboardChip: View {
    let text: String
    let paste: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let preview = Self.preview(text)
        HStack(spacing: 0) {
            Button(action: paste) {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(TypingColor.secondary))
                    Text(preview)
                        .font(.system(size: 15))
                        .foregroundStyle(Color(TypingColor.ink))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .character))
            .accessibilityLabel(L("粘贴：\(preview)", "Paste: \(preview)"))
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(TypingColor.secondary))
                    .frame(width: TypingMetrics.touchTarget, height: TypingMetrics.barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .accessibilityLabel(L("不显示剪贴板内容", "Dismiss clipboard"))
        }
        .background {
            Color.clear.surface(TypingColor.key, in: Capsule()).frame(height: 34)
        }
    }

    /// One line however the copy was laid out; a long copy only needs as
    /// much as fits.
    private static func preview(_ text: String) -> String {
        String(text.prefix(200))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

struct NoticeLine: View {
    let notice: KeyboardModel.KeyboardNotice

    var body: some View {
        HStack(spacing: 6) {
            switch notice.kind {
            case .info: EmptyView()
            case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(TypingColor.ink))
            case .error: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(TypingColor.error))
            }
            Text(notice.text)
                .foregroundStyle(Color(TypingColor.ink))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
