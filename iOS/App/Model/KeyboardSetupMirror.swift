import Foundation

/// Keeps the keyboard's copy of the setup in step with the app. Call after
/// anything in it changes: services, vocabulary, text output, the switches,
/// or the user's agreement.
@MainActor
enum KeyboardSetupMirror {
    static func refresh() {
        let setup = KeyboardSetup.allowed(
            enabled: SharedSettings.keyboardRecording,
            consented: AIConsent.isGranted,
            asr: ConfigStore.asr
        ) { asr in
            KeyboardSetup(
                asr: asr,
                llm: ConfigStore.llm,
                hotwords: VocabularyStore.shared.hotwords,
                snippets: VocabularyStore.shared.snippets,
                textOutput: TextOutputSettings.current,
                asrUID: ASRIdentityStore.loadOrCreateUID()
            )
        }
        put(setup, in: KeyboardSetupStore.dictation)
        SharedSettings.keyboardNames = EnglishHotword.usable(VocabularyStore.shared.hotwords)
        refreshRanking()
    }

    /// Smart Ranking needs the typing layer; AI Assist also works beside the
    /// big mic.
    private static func refreshRanking() {
        let ranking = SharedSettings.keyboardTyping == true ? AIConsent.typingAgreement : nil
        let assist = AIConsent.assistAgreement
        let isAgreed = ranking != nil || assist != nil
        // What the keyboard has is still right, only this can't be read now.
        if isAgreed, ranking == SharedSettings.keyboardRankingConsent, assist == SharedSettings.keyboardAssistConsent,
           AIConsent.typingRecipient == .unreadable { return }
        let llm = isAgreed ? ConfigStore.llm : nil
        // Taken back first and given last: the keyboard needs both.
        if SharedSettings.keyboardRankingConsent != (llm == nil ? nil : ranking) {
            SharedSettings.keyboardRankingConsent = nil
            TypingAssistanceStatus.clear(.ranking)
        }
        if SharedSettings.keyboardAssistConsent != (llm == nil ? nil : assist) { SharedSettings.keyboardAssistConsent = nil }
        let isInPlace = put(llm, in: KeyboardSetupStore.ranking)
        SharedSettings.keyboardRankingConsent = isInPlace ? ranking : nil
        SharedSettings.keyboardAssistConsent = isInPlace ? assist : nil
    }

    /// Whether the keyboard now has `value`.
    @discardableResult
    private static func put<Value>(_ value: Value?, in item: KeyboardKeychainItem<Value>) -> Bool {
        guard let value else {
            item.remove()
            return false
        }
        if item.load() == value || item.save(value) { return true }
        // Better none than one with outdated keys.
        item.remove()
        return false
    }

    /// The keyboard can dictate on its own, so it needs no voice session.
    static var isInPlace: Bool {
        SharedSettings.keyboardRecording && KeyboardSetupStore.dictation.load() != nil
    }
}
