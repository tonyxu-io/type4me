import SwiftUI
import UIKit

/// The assistant at the left, always in the same place; everything else is for
/// words: phrases before typing, candidates while composing. What can be done
/// with the text comes after them.
struct TypingBar: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        if let prompt = typing.learning {
            LearningStrip(prompt: prompt, typing: typing)
        } else {
            HStack(spacing: 0) {
                AssistantButton(typing: typing)
                    .padding(.leading, 6)
                words
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Composing comes first: a notice waits until the word is done.
    @ViewBuilder
    private var words: some View {
        if typing.isComposing {
            CandidateBar(typing: typing)
        } else if typing.panel == .reply, let replier = model.replier {
            ReplyHeading(replier: replier)
        } else if let notice = model.notice {
            NoticeLine(notice: notice)
        } else if model.correction != .none {
            CorrectionChip(model: model, typing: typing)
                .padding(.horizontal, 6)
        } else if model.awaitsChangeNotice {
            ChangeNotice(model: model)
        } else {
            HStack(spacing: 0) {
                if model.canUndo || model.canRedo { undoButton }
                if !typing.suggestions.isEmpty {
                    SuggestionBar(typing: typing)
                } else if model.clipboardSuggestion == nil {
                    emptyBar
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
                AssistChips(model: model, typing: typing)
                    .padding(.trailing, typing.chips.isEmpty ? 0 : 4)
            }
        }
    }

    private var emptyBar: some View {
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

    /// Only there after the text was changed other than by typing.
    private var undoButton: some View {
        Button { model.canUndo ? model.undoLastInsertion() : model.redoUndoneInsertion() } label: {
            Image(systemName: model.canUndo ? "arrow.uturn.backward" : "arrow.uturn.forward")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(TypingColor.ink))
                .frame(width: 44, height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityLabel(model.canUndo ? L("撤销", "Undo") : L("重做", "Redo"))
    }
}

/// What was just copied, on one line. A tap pastes it.
private struct ClipboardChip: View {
    let text: String
    let paste: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let preview = ClipboardSuggestionButton.preview(text)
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
                    .frame(width: 36, height: TypingMetrics.barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .accessibilityLabel(L("不显示剪贴板内容", "Dismiss clipboard"))
        }
        .background {
            Capsule().fill(Color(TypingColor.key)).frame(height: 32)
        }
    }
}

struct NoticeLine: View {
    let notice: KeyboardModel.KeyboardNotice

    var body: some View {
        HStack(spacing: 6) {
            switch notice.kind {
            case .info: EmptyView()
            case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(Bar.success)
            case .error: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(TypingColor.selected))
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
