import SwiftUI

/// Settings › Quick Phrases: text the keyboard puts in with one tap.
struct QuickPhrasesView: View {
    @State private var phrases = SharedSettings.quickPhrases
    @State private var address = SharedSettings.quickPhraseAddress
    @State private var editing: Target?

    struct Target: Identifiable {
        let id = UUID()
        /// nil adds a new one.
        let phrase: String?
    }

    var body: some View {
        List {
            Section {
                Button { editing = Target(phrase: nil) } label: {
                    Label(L("添加快捷短语", "Add Quick Phrase"), systemImage: "plus")
                }
                .disabled(phrases.count >= QuickPhrase.maxCount)
            } footer: {
                Text(phrases.count >= QuickPhrase.maxCount
                    ? L("最多 \(QuickPhrase.maxCount) 条，删掉不用的才能再加。", "Up to \(QuickPhrase.maxCount). Delete some to add more.")
                    : L(
                        "在键盘的 AI 助手（✦）里打开「快捷短语」，点一条就能插入，可以撤销。列表里会遮住电话、邮箱和地址，插入的是全文。需要完全访问。",
                        "On the keyboard, open Quick Phrases in the AI Assistant (✦), then tap one to insert it. You can undo it. The list masks phone numbers, email and your address; the full text goes in. Needs Full Access."
                    ))
                .foregroundStyle(T4.secondary)
            }

            if !phrases.isEmpty {
                Section {
                    ForEach(phrases, id: \.self) { phrase in
                        Button { editing = Target(phrase: phrase) } label: {
                            Text(phrase)
                                .foregroundStyle(T4.ink)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(L("编辑", "Edit"))
                    }
                    .onDelete { offsets in change { $0.remove(atOffsets: offsets) } }
                    .onMove { from, to in change { $0.move(fromOffsets: from, toOffset: to) } }
                } header: {
                    Text(L("\(phrases.count) 条", phrases.count == 1 ? "1 phrase" : "\(phrases.count) phrases"))
                        .foregroundStyle(T4.secondary)
                }
            }

            Section {
                TextField(L("填写你的地址", "Enter your address"), text: $address, axis: .vertical)
                    .lineLimit(1...4)
                    .textContentType(.fullStreetAddress)
                    .accessibilityLabel(L("我的地址", "My address"))
            } header: {
                Text(L("我的地址", "My Address")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "短语里的 {地址} 会换成它。存在这台 iPhone 和它的备份里，打开 iCloud 同步时加密同步到你的其他 iPhone；不会写进个人偏好文件。",
                    "Takes the place of {address} in a phrase. Kept on this iPhone and in its backups and, with iCloud Sync on, encrypted on your others. Never put in a preference file."
                ))
                .foregroundStyle(T4.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("快捷短语", "Quick Phrases"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !phrases.isEmpty { EditButton() }
        }
        // A preference file may have added some since.
        .onAppear { phrases = SharedSettings.quickPhrases }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in
            phrases = SharedSettings.quickPhrases
            let synced = SharedSettings.quickPhraseAddress
            if synced != QuickPhrase.cleanAddress(address) { address = synced }
        }
        .onChange(of: address) { _, value in SharedSettings.quickPhraseAddress = QuickPhrase.cleanAddress(value) }
        .sheet(item: $editing) { target in
            NavigationStack {
                QuickPhraseEditor(original: target.phrase, others: phrases.filter { $0 != target.phrase }, address: address) { text in
                    change { phrases in
                        if let old = target.phrase, let index = phrases.firstIndex(of: old) { phrases[index] = text } else { phrases.append(text) }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func change(_ edit: (inout [String]) -> Void) {
        edit(&phrases)
        SharedSettings.quickPhrases = phrases
    }
}

private struct QuickPhraseEditor: View {
    let original: String?
    let others: [String]
    let address: String
    let save: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    init(original: String?, others: [String], address: String, save: @escaping (String) -> Void) {
        self.original = original
        self.others = others
        self.address = address
        self.save = save
        _text = State(initialValue: original ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField(
                    L("比如：请寄到 {地址}，谢谢", "For example: Please send it to {address}. Thanks!"),
                    text: $text, selection: $selection, axis: .vertical
                )
                .lineLimit(3...8)
                .focused($isFocused)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(QuickPhrase.Variable.allCases, id: \.self) { variable in
                            Button { insert(variable) } label: {
                                Label(variable.name, systemImage: variable.symbol)
                                    .scaledFont(14)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(T4.ink.opacity(0.06), in: Capsule())
                                    .contentShape(Rectangle().inset(by: -5))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(T4.ink)
                            .accessibilityLabel(L("插入\(variable.name)", "Insert \(variable.name)"))
                        }
                    }
                    .padding(.vertical, 5)
                }
                .scrollIndicators(.hidden)
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(T4.recording)
                } else {
                    Text(L("日期、时间、星期和地址在插入时才填上。", "The date, time, weekday and address are filled in when you insert it."))
                        .foregroundStyle(T4.secondary)
                }
            }

            if QuickPhrase.Variable.allCases.contains(where: { QuickPhrase.uses($0, in: text) }) {
                Section {
                    if let filled = QuickPhrase.fill(text, with: .init(address: address)) {
                        Text(filled).foregroundStyle(T4.ink)
                    } else {
                        Text(L("还没有填写地址。在上一页的「我的地址」里填写后才能用。", "No address yet. Fill in My Address on the previous page to use this one."))
                            .foregroundStyle(T4.secondary)
                    }
                } header: {
                    Text(L("插入时", "When Inserted"))
                        .foregroundStyle(T4.secondary)
                }
            }
        }
        .navigationTitle(original == nil ? L("添加快捷短语", "Add Quick Phrase") : L("编辑快捷短语", "Edit Quick Phrase"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消", "Cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("保存", "Save")) {
                    guard let clean = QuickPhrase.clean(text) else { return }
                    save(clean)
                    dismiss()
                }
                .disabled(QuickPhrase.clean(text) == nil || problem != nil)
            }
        }
        .onAppear { isFocused = original == nil }
    }

    private var problem: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > QuickPhrase.maxLength {
            return L("最多 \(QuickPhrase.maxLength) 个字，现在有 \(trimmed.count) 个。", "Up to \(QuickPhrase.maxLength) characters; this has \(trimmed.count).")
        }
        return others.contains(trimmed) ? L("已经有一条一样的了。", "You already have this one.") : nil
    }

    /// Where the cursor is, or at the end.
    private func insert(_ variable: QuickPhrase.Variable) {
        var range = text.endIndex..<text.endIndex
        if case .selection(let selected)? = selection?.indices, selected.upperBound <= text.endIndex { range = selected }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound) + variable.placeholder.count
        text.replaceSubrange(range, with: variable.placeholder)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) ?? text.endIndex)
    }
}

private extension QuickPhrase.Variable {
    var symbol: String {
        switch self {
        case .date: return "calendar"
        case .time: return "clock"
        case .weekday: return "calendar.day.timeline.left"
        case .address: return "mappin.and.ellipse"
        }
    }
}
