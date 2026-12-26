import SwiftUI
import UIKit

/// The user's own phrases over the keys, as they would go in. One tap does it.
struct QuickPhrasePanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        VStack(spacing: 6) {
            if model.quickPhrases.isEmpty {
                PanelCard { PanelMessage(symbol: "text.badge.plus", text: nothing) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.quickPhrases, id: \.self, content: row)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeEffectHidden(true, for: .all)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxHeight: .infinity)
            }
            HStack(spacing: 6) {
                PanelButton(title: L("关闭", "Close")) { typing.closePanel() }
                PanelButton(
                    title: model.quickPhrases.isEmpty ? L("打开设置", "Open Settings") : L("编辑", "Edit"),
                    isMain: model.quickPhrases.isEmpty
                ) { model.openSettings() }
                    .accessibilityHint(L("在 Type4Me 的「设置 › 快捷短语」里编辑", "Edit them in Type4Me under Settings › Quick Phrases"))
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var nothing: String {
        model.hasFullAccess
            ? L("还没有快捷短语。在 Type4Me 的「设置 › 快捷短语」里添加，可以带日期和地址", "No quick phrases yet. Add them in Type4Me under Settings › Quick Phrases. They can hold the date and your address")
            : L("快捷短语要在系统设置里打开“允许完全访问”", "Turn on Allow Full Access in Settings to use quick phrases")
    }

    private func row(_ phrase: String) -> some View {
        let filled = model.filled(phrase)
        return Button {
            if model.insertQuickPhrase(phrase) { typing.closePanel() }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(filled ?? phrase)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(filled == nil ? TypingColor.secondary : TypingColor.ink))
                    .lineLimit(2)
                if filled == nil {
                    Text(L("先在设置里填写地址", "Add your address in Settings first"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(TypingColor.secondary))
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color(TypingColor.key), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .character))
        .disabled(filled == nil)
        .accessibilityHint(filled == nil ? "" : L("插入到光标处", "Inserts it at the cursor"))
    }
}
