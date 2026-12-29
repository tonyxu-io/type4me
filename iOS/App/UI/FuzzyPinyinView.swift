import SwiftUI

/// Which sounds the keyboard takes for each other.
struct FuzzyPinyinView: View {
    @State private var pairs = SharedSettings.keyboardFuzzyPairs ?? []

    var body: some View {
        List {
            Section {
                ForEach(FuzzyPairs.initials, id: \.self, content: toggle)
            } header: {
                Text(L("声母", "Initials")).foregroundStyle(T4.secondary)
            }
            Section {
                ForEach(FuzzyPairs.finals, id: \.self, content: toggle)
            } header: {
                Text(L("韵母", "Finals")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "只开你会混用的几组。打开 z / zh 后，打 zongguo 也能出「中国」。第一个候选优先给按原样拼对的词，后面的可能混有相近的音。",
                    "Turn on only the ones you mix up. With z / zh on, zongguo also finds 中国. The first candidate goes to a word spelled exactly as typed if possible; similar sounds may be mixed in after it."
                ))
                .foregroundStyle(T4.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("模糊音", "Fuzzy Pinyin"))
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in pairs = SharedSettings.keyboardFuzzyPairs ?? [] }
        .onChange(of: pairs) { _, value in SharedSettings.keyboardFuzzyPairs = value }
    }

    private func toggle(_ pair: FuzzyPairs) -> some View {
        let (one, other) = pair.sounds
        // Spelled out, or VoiceOver would try to read them as words.
        let spoken = [one, other].map { $0.map(String.init).joined(separator: " ") }
        return Toggle("\(other) / \(one)", isOn: Binding(
            get: { pairs.contains(pair) },
            set: { on in if on { pairs.insert(pair) } else { pairs.remove(pair) } }
        ))
        .accessibilityLabel(L("\(spoken[0]) 和 \(spoken[1]) 不分", "Treat \(spoken[0]) and \(spoken[1]) alike"))
    }
}
