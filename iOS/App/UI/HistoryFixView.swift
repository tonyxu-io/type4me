import SwiftUI
import Type4MeIntelliSenseCore

/// Something in the history, dictated or typed.
enum HistoryItem: Identifiable {
    case dictated(HistoryEntry)
    case typed(TypingLog.Entry)

    var id: UUID {
        switch self {
        case .dictated(let entry): entry.id
        case .typed(let entry): entry.id
        }
    }

    var date: Date {
        switch self {
        case .dictated(let entry): entry.date
        case .typed(let entry): entry.date
        }
    }

    var text: String {
        switch self {
        case .dictated(let entry): entry.text
        case .typed(let entry): entry.text
        }
    }

    /// Before the user put it right.
    var unfixed: String {
        switch self {
        case .dictated(let entry): entry.finalText
        case .typed(let entry): entry.original
        }
    }

    /// What was said or typed.
    var original: String {
        switch self {
        case .dictated(let entry): entry.rawText
        case .typed(let entry): entry.original
        }
    }

    var isTyped: Bool {
        if case .typed = self { true } else { false }
    }
}

/// Puts something in the history right, and shows what will be learned from it:
/// corrections for the keyboard, hotwords for the speech service.
struct HistoryFixView: View {
    let item: HistoryItem
    @EnvironmentObject private var history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var lessons: [TypingFix.Lesson] = []
    @State private var misheard: [TypingFix.Misheard] = []
    /// Hotwords switched against what is suggested.
    @State private var switched: Set<String> = []
    @State private var saveFailed = false
    @FocusState private var isEditing: Bool

    init(item: HistoryItem) {
        self.item = item
        _text = State(initialValue: item.text)
    }

    /// Spaces around it aren't worth a fix, and typed text often ends in one.
    private var result: String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == item.unfixed.trimmingCharacters(in: .whitespacesAndNewlines) ? item.unfixed : text
    }

    private var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                TextField(L("内容", "Text"), text: $text, axis: .vertical)
                    .lineLimit(3...12)
                    .focused($isEditing)
                if result != item.unfixed, !isBlank {
                    Button(L("恢复原文", "Restore Original")) { text = item.unfixed }
                }
            } footer: {
                Text(L("只改历史里的这一条，不会改动已经发出去的内容。", "Changes only this history entry, not what you already sent."))
                    .foregroundStyle(T4.secondary)
            }
            if result != item.unfixed, !isBlank {
                if item.isTyped { typedLessons } else { hotwords }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("改正", "Fix"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消", "Cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("保存", "Save"), action: save).disabled(isBlank || result == item.text)
            }
        }
        .interactiveDismissDisabled(result != item.text)
        .onAppear {
            learn()
            isEditing = true
        }
        .onChange(of: text) { learn() }
        .alert(L("没有保存", "Couldn't Save"), isPresented: $saveFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请重试。", "Please try again."))
        }
    }

    private var typedLessons: some View {
        Section {
            if !SharedSettings.keyboardLearnsCorrections {
                StatusText(L("「记住改正」已关闭，键盘不会从这次改正里学习。可以在「设置 › 打字 › 高级」里打开。", "Learn My Corrections is off, so the keyboard learns nothing from this. Turn it on in Settings › Typing › Advanced."))
            } else if lessons.isEmpty {
                StatusText(L("没有可以学的词。只有打法相近的词才会记住，换成别的说法不算。", "Nothing to learn here. Only words typed much the same way are learned, not a change of wording."))
            } else {
                ForEach(lessons, id: \.key) { lesson in
                    let typed = lesson.syllables.isEmpty ? lesson.input : lesson.syllables.joined(separator: " ")
                    HStack(spacing: 8) {
                        Text(typed).foregroundStyle(T4.secondary)
                        Image(systemName: "arrow.right")
                            .scaledFont(12, weight: .semibold)
                            .foregroundStyle(T4.secondary)
                        Text(lesson.right).foregroundStyle(T4.ink)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("\(lesson.input) 改成 \(lesson.right)", "\(lesson.input), corrected to \(lesson.right)"))
                }
            }
        } header: {
            Text(L("键盘会记住", "The Keyboard Will Learn")).foregroundStyle(T4.secondary)
        } footer: {
            if SharedSettings.keyboardLearnsCorrections, !lessons.isEmpty {
                Text(L("下次打同样的字母时会给出改过的词。可以在「记住改正」里删除。", "The next time you type these letters, the right word is offered. Delete these under Learn My Corrections."))
                    .foregroundStyle(T4.secondary)
            }
        }
    }

    @ViewBuilder
    private var hotwords: some View {
        if !misheard.isEmpty {
            Section {
                ForEach(misheard, id: \.right) { word in
                    DetailToggle(word.right, detail: L("听成了“\(word.wrong)”", "Heard as “\(word.wrong)”"), isOn: adds(word))
                }
            } header: {
                Text(L("加为热词", "Add as Hotwords")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L("热词会随听写发给识别服务，帮它认准人名和专有名词。常用词不用加。", "Hotwords go to the speech service with your dictation, to get names and terms right. Common words don't need one."))
                    .foregroundStyle(T4.secondary)
            }
        }
    }

    private func isAdded(_ word: TypingFix.Misheard) -> Bool { word.isTerm != switched.contains(word.right) }

    private func adds(_ word: TypingFix.Misheard) -> Binding<Bool> {
        Binding { isAdded(word) } set: { on in
            if on == word.isTerm { switched.remove(word.right) } else { switched.insert(word.right) }
        }
    }

    private func learn() {
        switch item {
        case .typed(let entry):
            lessons = TypingHistoryStore.shared.lessons(for: entry, fixedAs: result)
        case .dictated(let entry):
            misheard = TypingFix.misheard(from: entry.finalText, to: result, isWord: TypingHistoryStore.isWord).filter {
                !VocabularyStore.shared.isInUse($0.right) && !IntelliSenseSensitiveTextScanner.containsSensitiveContent($0.right)
            }
        }
    }

    private func save() {
        switch item {
        case .typed(let entry):
            guard TypingHistoryStore.shared.fix(entry, to: result) else { return saveFailed = true }
        case .dictated(let entry):
            do { try history.fix(id: entry.id, to: result) } catch { return saveFailed = true }
            for word in misheard where isAdded(word) { VocabularyStore.shared.addHotword(word.right) }
        }
        dismiss()
    }
}

private extension TypingFix.Lesson {
    var key: String { "\(input) \(right)" }
}
