import SwiftUI

/// Stays in the bar until the words were dealt with. Says nothing of them.
struct UndeliveredChip: View {
    let count: Int
    let review: () -> Void

    var body: some View {
        Button(action: review) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Color(TypingColor.selected))
                Text(count > 1 ? L("\(count) 段尚未插入", "\(count) not inserted") : L("尚未插入", "Not inserted"))
                    .foregroundStyle(Color(TypingColor.ink))
                Spacer(minLength: 0)
                Text(L("查看", "Review"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(TypingColor.selected))
            }
            .font(.system(size: 15))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .surface(TypingColor.key, in: Capsule())
            .padding(.horizontal, 6)
            .frame(height: TypingMetrics.barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("undelivered.review")
    }
}

/// The words in full, and the only ways out of here for them.
struct ReviewPanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        VStack(spacing: 6) {
            if let item = model.undelivered {
                PanelCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.reason.message)
                            .font(.system(size: 13))
                            .foregroundStyle(Color(TypingColor.secondary))
                        Text(item.text)
                            .font(.system(size: 17))
                            .foregroundStyle(Color(TypingColor.ink))
                            .accessibilityIdentifier("review.text")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 6) {
                    PanelButton(title: L("丢弃", "Discard")) { model.discardUndelivered(item.id) }
                        .accessibilityHint(L("听写历史里仍会保留已记录的听写", "A recorded dictation stays in your history"))
                    PanelButton(title: L("复制", "Copy")) { model.copyUndelivered(item.id) }
                    PanelButton(title: L("插入到这里", "Insert Here"), isMain: true) { model.insertUndelivered(item.id) }
                        .accessibilityIdentifier("review.insert")
                }
            } else {
                PanelCard { PanelMessage(symbol: "tray", text: L("没有等待插入的文字", "Nothing is waiting to be inserted")) }
                PanelButton(title: L("关闭", "Close")) { typing.closePanel() }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .onAppear { model.reviewUndelivered() }
        .onChange(of: model.undelivered) { _, item in
            if item == nil { typing.closePanel() } else { model.reviewUndelivered() }
        }
    }
}

private extension UndeliveredText.Reason {
    var message: String {
        switch self {
        case .fieldChanged: return L("说完后输入框变了，还没有插入", "The text field changed after you spoke, so this isn't in it yet")
        case .fieldNotReady: return L("输入框当时还没准备好，还没有插入", "The text field wasn't ready, so this isn't in it yet")
        case .keyboardClosed: return L("键盘收起时还没处理完，还没有插入", "The keyboard closed before this was ready, so it isn't inserted yet")
        case .selectionMoved: return L("选中的位置变了，纠正结果还没有插入", "The selection moved, so the correction isn't inserted yet")
        }
    }
}
