import SwiftUI
import Type4MeTransferCore

/// Settings › Hotwords: words the speech service should favor.
struct HotwordSettingsView: View {
    @ObservedObject private var store = VocabularyStore.shared
    @State private var draft = ""
    @State private var notice: String?
    @State private var showsBulkAdd = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    TextField(L("输入新的热词", "Enter a new hotword"), text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($fieldFocused)
                        .onSubmit(add)
                    Button(action: add) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(canAdd ? T4.ink : T4.ink.opacity(0.25))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAdd)
                    .accessibilityLabel(L("添加热词", "Add hotword"))
                }
            } footer: {
                Text(notice ?? L(
                    "人名、产品名、专业术语这类容易认错的词，加进来能提高识别准确率。",
                    "Add names, products and jargon that tend to be misheard, so recognition gets them right."
                ))
                .foregroundStyle(notice == nil ? T4.secondary : T4.recording)
            }

            Section {
                Button {
                    fieldFocused = false
                    showsBulkAdd = true
                } label: {
                    ActionRow(
                        symbol: "list.clipboard",
                        title: L("批量添加", "Bulk Add"),
                        detail: L("一次粘贴多个，每行一个", "Paste many at once, one per line")
                    )
                }
            }

            if !store.hotwords.isEmpty {
                Section {
                    ForEach(store.hotwords, id: \.self) { word in
                        Text(word).foregroundStyle(T4.ink)
                    }
                    .onDelete { store.deleteHotwords(at: $0) }
                } header: {
                    Text(L("\(store.hotwords.count) 个热词", "\(store.hotwords.count) hotwords"))
                        .foregroundStyle(T4.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("热词", "Hotwords"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.hotwords.isEmpty { EditButton() }
        }
        .onChange(of: draft) { _, _ in notice = nil }
        .sheet(isPresented: $showsBulkAdd) {
            NavigationStack {
                HotwordBulkAddView { announce($0.addedText) }
            }
        }
    }

    private func announce(_ text: String) {
        Task {
            // Once the sheet is gone, or VoiceOver talks over it.
            try? await Task.sleep(for: .milliseconds(700))
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func add() {
        guard canAdd else { return }
        if store.addHotword(draft) {
            draft = ""
            fieldFocused = true
        } else {
            notice = L("这个热词已经在列表里了。", "That hotword is already in the list.")
        }
    }
}

/// Adds pasted hotwords to the list, after showing how many are new.
private struct HotwordBulkAddView: View {
    let onAdded: (HotwordPaste) -> Void

    @ObservedObject private var store = VocabularyStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var text = ""
    /// Keeps the counts while the sheet closes, when the words are in the
    /// list and would read as duplicates.
    @State private var added: HotwordPaste?
    @State private var saveFailed = false
    @FocusState private var editorFocused: Bool

    var body: some View {
        let paste = added ?? HotwordPaste(text, existing: store.hotwords)
        // Beside the keyboard in landscape there is no height to spare, so
        // the counts sit next to the editor instead of below it.
        let isShort = verticalSizeClass == .compact
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        let addsFromBar = isShort || isLargeText
        let layout = isShort
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))

        layout {
            editor
                .frame(minHeight: isShort ? nil : 96, maxHeight: isShort ? .infinity : 320)
            ViewThatFits(in: .vertical) {
                summary(paste)
                ScrollView { summary(paste) }
            }
            .frame(width: isShort ? (isLargeText ? 260 : 200) : nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, isShort ? 8 : 12)
        .frame(maxWidth: ReadableWidth.page, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        .background(DottedCanvas())
        .navigationTitle(L("批量添加", "Bulk Add"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消", "Cancel")) { dismiss() }
            }
            if addsFromBar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("添加", "Add"), action: add)
                        .disabled(!canAdd(paste))
                        .accessibilityLabel(paste.actionTitle)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !addsFromBar {
                Button(action: add) {
                    Text(paste.actionTitle)
                        .font(.headline)
                        .monospacedDigit()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canAdd(paste))
                .opacity(paste.new.isEmpty ? 0.4 : 1)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .frame(maxWidth: ReadableWidth.page)
            }
        }
        // A stray swipe shouldn't lose a long paste.
        .interactiveDismissDisabled(!paste.isBlank)
        .onAppear { editorFocused = true }
        .onChange(of: text) { old, new in
            saveFailed = false
            if Self.isPaste(from: old, to: new) { announceCounts() }
        }
    }

    private var editor: some View {
        TextEditor(text: $text)
            .focused($editorFocused)
            .scrollContentBackground(.hidden)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityLabel(L("热词，每行一个", "Hotwords, one per line"))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: L("粘贴或输入，比如：\nClaude Code\nKubernetes\n多邻国", "Paste or type, for example:\nClaude Code\nKubernetes\nDuolingo"))
                        .foregroundStyle(T4.tertiary)
                        // TextEditor's own text insets.
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .font(.body)
            .lineSpacing(6)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .t4Card(padding: 0)
            .overlay {
                RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous)
                    .strokeBorder(T4.ink.opacity(editorFocused ? 0.25 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private func summary(_ paste: HotwordPaste) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(paste.headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(T4.ink)
            Text(saveFailed ? saveFailure : paste.detail)
                .font(.footnote)
                .foregroundStyle(saveFailed ? T4.recording : T4.secondary)
        }
        .monospacedDigit()
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var saveFailure: String {
        L("没有保存成功，列表没有改动。可以再试一次。", "Couldn't save, so your list hasn't changed. You can try again.")
    }

    private func canAdd(_ paste: HotwordPaste) -> Bool {
        !paste.new.isEmpty && added == nil
    }

    private func add() {
        let paste = HotwordPaste(text, existing: store.hotwords)
        guard canAdd(paste) else { return }
        do {
            // Set first: saving redraws this sheet with the longer list.
            added = paste
            try store.add(paste)
            onAdded(paste)
            dismiss()
        } catch {
            added = nil
            saveFailed = true
            AccessibilityNotification.Announcement(saveFailure).post()
        }
    }

    /// Several lines at once, rather than typing or a single Return.
    private static func isPaste(from old: String, to new: String) -> Bool {
        new.count > old.count + 1 && new.count(where: \.isNewline) > old.count(where: \.isNewline)
    }

    private func announceCounts() {
        let paste = HotwordPaste(text, existing: store.hotwords)
        guard !paste.isBlank else { return }
        AccessibilityNotification.Announcement(L("\(paste.headline)，\(paste.detail)", "\(paste.headline), \(paste.detail)")).post()
    }
}

/// Settings › Snippets: spoken triggers replaced with fixed text.
struct SnippetSettingsView: View {
    @ObservedObject private var store = VocabularyStore.shared
    @State private var editing: SnippetEditTarget?

    var body: some View {
        List {
            Section {
                Button {
                    editing = SnippetEditTarget(index: nil, snippet: .init(trigger: "", replacement: ""))
                } label: {
                    Label(L("添加片段替换", "Add Snippet"), systemImage: "plus")
                }
            } footer: {
                Text(L(
                    "说到触发词时换成替换内容，不分大小写和空格。常用来纠正总认错的词，或者一句话说出一整段固定内容。",
                    "When you say a trigger, it's replaced with the text you set, ignoring case and spaces. Use it to fix words that are always misheard, or to insert a fixed passage with a short phrase."
                ))
                .foregroundStyle(T4.secondary)
            }

            if !store.snippets.isEmpty {
                Section {
                    ForEach(Array(store.snippets.enumerated()), id: \.offset) { index, snippet in
                        Button {
                            editing = SnippetEditTarget(index: index, snippet: snippet)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(snippet.trigger)
                                    .foregroundStyle(T4.ink)
                                Text("→ " + snippet.replacement)
                                    .font(.system(size: 13))
                                    .foregroundStyle(T4.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("\(snippet.trigger)，替换为 \(snippet.replacement)", "\(snippet.trigger), replaced with \(snippet.replacement)"))
                    }
                    .onDelete { store.deleteSnippets(at: $0) }
                } header: {
                    Text(L("\(store.snippets.count) 条", "\(store.snippets.count) snippets"))
                        .foregroundStyle(T4.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("片段替换", "Snippets"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.snippets.isEmpty { EditButton() }
        }
        .sheet(item: $editing) { target in
            NavigationStack {
                SnippetEditorView(target: target)
            }
            .presentationDetents([.medium])
        }
    }
}

struct SnippetEditTarget: Identifiable {
    let id = UUID()
    /// nil adds a new snippet.
    let index: Int?
    let snippet: Type4MeTransferPayload.Snippet
}

private struct SnippetEditorView: View {
    let target: SnippetEditTarget
    @ObservedObject private var store = VocabularyStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var trigger: String
    @State private var replacement: String
    @State private var notice: String?

    init(target: SnippetEditTarget) {
        self.target = target
        _trigger = State(initialValue: target.snippet.trigger)
        _replacement = State(initialValue: target.snippet.replacement)
    }

    var body: some View {
        Form {
            Section {
                TextField(L("触发词，比如 cloud code", "Trigger, e.g. cloud code"), text: $trigger)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(L("替换为，比如 Claude Code", "Replace with, e.g. Claude Code"), text: $replacement, axis: .vertical)
                    .lineLimit(1...4)
                    .autocorrectionDisabled()
            } footer: {
                if let notice {
                    Text(notice).foregroundStyle(T4.recording)
                }
            }
        }
        .navigationTitle(target.index == nil ? L("添加片段替换", "Add Snippet") : L("编辑片段替换", "Edit Snippet"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消", "Cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("保存", "Save"), action: save)
                    .disabled(trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func save() {
        let snippet = Type4MeTransferPayload.Snippet(trigger: trigger, replacement: replacement)
        if store.saveSnippet(snippet, replacing: target.index) {
            dismiss()
        } else {
            notice = L("已经有一条用这个触发词的片段替换了。", "Another snippet already uses this trigger.")
        }
    }
}
