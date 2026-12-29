import SwiftUI

/// Settings › Learn My Corrections: the switch, and what was learned so far.
struct CorrectionsView: View {
    @State private var isOn = SharedSettings.keyboardLearnsCorrections
    @State private var entries: [CorrectionHistory.Entry] = []
    @State private var confirmsClear = false

    private let history = SharedContainer.correctionsFile.map { CorrectionHistory(file: $0) }

    var body: some View {
        List {
            Section {
                Toggle(L("记住改正", "Learn My Corrections"), isOn: $isOn)
                    .onChange(of: isOn) { _, on in SharedSettings.keyboardLearnsCorrections = on }
            } footer: {
                Text(L(
                    "删掉或选中刚打的词，换成打法相近的另一个，下次打同样的字母时，改过的词会排在最前。英文单词本身没拼错时（比如 form 改成 from），改过两次才排到最前。点了推荐的整句又改掉几个字，下次先推荐你改过的那句，改过两次就不再推荐原来的。之后你又用回原来的词，这条改正会减弱，直到移除。这份记录不会发给识别服务或处理模型，打开 iCloud 同步时会同步到你的其他 iPhone；打开智能排序时，排进候选的词会和其他候选一起发给处理模型，它给出的中文整句排在改过的词前面。密码、验证码、银行卡和 App 标明用途的输入框不记。需要完全访问。",
                    "Delete or select a word you just typed and replace it with one typed much the same way, and the new word comes first the next time you type those letters. If the English word wasn't misspelled, as with form and from, that takes two corrections. Change a few words of a suggested sentence, and your version is suggested first; after a second time it replaces the original. Going back to the old word weakens a correction until it is removed. The list is never sent to speech or text model services, and with iCloud Sync on it syncs to your other iPhones; with Smart Ranking on, a corrected word goes to the text model as one of the candidates, and the Chinese sentence it answers with comes before your correction. Nothing is learned in password, one-time-code and card fields, or in fields an app labels. Needs Full Access."
                ))
                .foregroundStyle(T4.secondary)
            }

            Section {
                if entries.isEmpty {
                    Text(L("还没有改正记录", "No corrections yet")).foregroundStyle(T4.secondary)
                }
                ForEach(entries, id: \.key) { entry in
                    HStack(spacing: 8) {
                        Text(entry.isWord ? entry.input : entry.syllables.joined(separator: " "))
                            .foregroundStyle(T4.secondary)
                        Image(systemName: "arrow.right")
                            .scaledFont(12, weight: .semibold)
                            .foregroundStyle(T4.secondary)
                        Text(entry.right).foregroundStyle(T4.ink)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("\(entry.input) 改成 \(entry.right)", "\(entry.input), corrected to \(entry.right)"))
                }
                .onDelete { offsets in
                    history?.remove(offsets.map { entries[$0] })
                    reload()
                }
            } header: {
                Text(entries.isEmpty ? L("改正记录", "Corrections") : PreferenceText.amount(.corrections, entries.count))
                    .foregroundStyle(T4.secondary)
            }

            if !entries.isEmpty {
                Section {
                    Button(L("清空改正记录", "Clear Corrections"), role: .destructive) { confirmsClear = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("记住改正", "Learn My Corrections"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty { EditButton() }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in reload() }
        .alert(L("清空改正记录？", "Clear corrections?"), isPresented: $confirmsClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) {
                history?.remove(history?.entries ?? [])
                reload()
            }
        } message: {
            Text(L("键盘记住的改正会从这台 iPhone 上删除，打开了 iCloud 同步的其他 iPhone 也会删除，无法恢复。", "The corrections the keyboard has learned will be deleted from this iPhone and from your others with iCloud Sync on. This can't be undone."))
        }
    }

    private func reload() { entries = history?.entries ?? [] }
}

private extension CorrectionHistory.Entry {
    var key: String { "\(isWord) \(input) \(right)" }
}
