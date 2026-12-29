import SwiftUI

/// Settings › Blocked Words: what the keyboard no longer offers.
struct BlockedWordsView: View {
    @State private var entries: [BlockedWords.Entry] = []
    @State private var confirmsClear = false
    @State private var failed = false

    private let blocked = SharedContainer.blockedWordsFile.map { BlockedWords(file: $0) }

    var body: some View {
        List {
            Section {
                if entries.isEmpty {
                    Text(L("还没有屏蔽的词", "No blocked words yet")).foregroundStyle(T4.secondary)
                }
                ForEach(entries, id: \.phrase) { entry in
                    Text(entry.phrase).foregroundStyle(T4.ink)
                }
                .onDelete { offsets in unblock(offsets.map { entries[$0].phrase }) }
            } header: {
                Text(entries.isEmpty ? L("屏蔽的词", "Blocked Words") : PreferenceText.amount(.blocked, entries.count))
                    .foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "在键盘上长按候选词或推荐词，可以撤销刚学到的、删除它的学习记录，或者屏蔽它。屏蔽的词不再出现在候选和推荐里，从这里删掉就会恢复。名单不会发给识别服务或处理模型；打开 iCloud 同步时，会同步到你的其他 iPhone。最多 \(BlockedWords.maxEntries) 个。需要完全访问。",
                    "Touch and hold a candidate or a suggestion on the keyboard to undo what was just learned, delete what was learned about the word, or block it. Blocked words are no longer offered; delete one here to allow it again. The list is never sent to speech or text model services; with iCloud Sync on, it syncs to your other iPhones. Up to \(BlockedWords.maxEntries) words. Needs Full Access."
                ))
                .foregroundStyle(T4.secondary)
            }

            if !entries.isEmpty {
                Section {
                    Button(L("全部取消屏蔽", "Unblock All"), role: .destructive) { confirmsClear = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("屏蔽的词", "Blocked Words"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty { EditButton() }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in reload() }
        .alert(L("全部取消屏蔽？", "Unblock all words?"), isPresented: $confirmsClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("取消屏蔽", "Unblock"), role: .destructive) { unblock(entries.map(\.phrase)) }
        } message: {
            Text(L("这些词会重新出现在候选里。", "These words can be offered again."))
        }
        .alert(L("没有改成", "Nothing was changed"), isPresented: $failed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请稍后再试一次。", "Try again in a moment."))
        }
    }

    private func unblock(_ phrases: [String]) {
        failed = blocked?.unblock(phrases) != true
        reload()
    }

    private func reload() { entries = blocked?.entries ?? [] }
}
