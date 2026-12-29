import Foundation

/// App Review 5.1.2(i): before speech or text leaves the iPhone for a
/// third-party AI service, name the service and get the user's OK.
///
/// Asked once for each kind of data. The notices say that the agreement goes
/// on for another service the user sets up instead, so switching doesn't ask
/// again. See `DictationConsent` and `TypingConsent`.
enum AIConsent {
    struct Recipient: Hashable {
        let key: String
        let name: String
        let receives: String
    }

    /// The services dictation would send data to right now.
    static var recipients: [Recipient] {
        var result: [Recipient] = []
        if let asr = ConfigStore.asr {
            result.append(Recipient(
                key: "asr:\(asr.provider)",
                name: ProviderNames.asr(asr.provider),
                receives: L("你用键盘听写或说命令时录下的声音、你设置的热词和背景文件里的热词", "The audio recorded while you dictate or speak a command, plus your hotwords and those in your context file")
            ))
        }
        if let llm = ConfigStore.llm {
            result.append(Recipient(
                // The suffix asks again of people who agreed before the
                // model started receiving selections to correct.
                key: "llm:\(llm.provider):correction",
                name: ProviderNames.llm(llm.provider),
                receives: L(
                    "识别出的文字（「听写整理」选「原样输出」时不发送）；选中纠正时，还有选中的文字和你说的话；智能整理和选中纠正还会附上输入框里光标前后的一小段文字，可以在「设置」里关掉",
                    "The recognized text (not with Dictation Cleanup set to As Spoken). When you correct a selection, also the selected text and what you said. Smart Cleanup and Correct also send a short stretch of the text around the cursor, which you can turn off in Settings"
                )
            ))
        }
        return result
    }

    static var isGranted: Bool {
        DictationConsent.covers(AppSettings.aiConsentKeys, recipients.map(\.key))
    }

    static func grant() {
        AppSettings.aiConsentKeys.formUnion(recipients.map(\.key))
    }

    /// Typing is asked about apart from dictation: it goes out without the
    /// user doing anything for it each time. Agreeing is also the switch.
    static var ranksCandidates: Bool {
        typingAgreement != nil
    }

    /// The `TypingConsent` key the user agreed to, as it was then.
    static var typingAgreement: String? {
        TypingConsent.standing(in: AppSettings.aiConsentKeys, for: typingRecipient)
    }

    /// It is on, but more could be sent than the user agreed to.
    static var typingNoticeChanged: Bool {
        typingAgreement.map(TypingConsent.isOutdatedForRanking) ?? false
    }

    static func setRanksCandidates(_ on: Bool) {
        guard let keys = keys(AppSettings.aiConsentKeys, agreeing: on) else { return }
        AppSettings.aiConsentKeys = keys
    }

    /// Rewriting, translating, replies, commands and proofreading, agreed to
    /// apart from Smart Ranking. All but proofreading send something only when
    /// asked to.
    static var assists: Bool {
        assistAgreement != nil
    }

    static var assistAgreement: String? {
        TypingConsent.standing(in: AppSettings.assistConsentKeys, for: typingRecipient)
    }

    static var assistNoticeChanged: Bool {
        assistAgreement.map(TypingConsent.isOutdated) ?? false
    }

    static func setAssists(_ on: Bool) {
        guard let keys = keys(AppSettings.assistConsentKeys, agreeing: on) else { return }
        AppSettings.assistConsentKeys = keys
    }

    /// nil when it can't be told what would be agreed to right now: what was
    /// agreed to before still stands.
    private static func keys(_ agreed: Set<String>, agreeing: Bool) -> Set<String>? {
        let others = TypingConsent.withdrawn(agreed)
        guard agreeing else { return others }
        guard let config = ConfigStore.llm.flatMap(LLMEndpointConfig.init(endpoint:)) else { return nil }
        return others.union([config.typingConsentKey])
    }

    /// Once, before anything else: Smart Ranking's agreement used to cover
    /// AI Assist, and goes on doing so for what it named.
    static func separateAssist() {
        guard !AppSettings.hasAssistConsentKeys else { return }
        AppSettings.assistConsentKeys = TypingConsent.assist(from: AppSettings.aiConsentKeys)
    }

    /// Once: an earlier build put these on hold when the service changed.
    static func resumeOnHold() {
        if ConsentHold.ranking.take(from: .standard) { AppSettings.aiConsentKeys = TypingConsent.resumed(AppSettings.aiConsentKeys) }
        if ConsentHold.assist.take(from: .standard) { AppSettings.assistConsentKeys = TypingConsent.resumed(AppSettings.assistConsentKeys, from: .rewriting) }
        ContextSync.shared.resumeOnHold()
    }

    /// Call after the text model was changed or switched. Harmless at any
    /// other time. What was on goes on with the new one.
    static func carryTypingConsent() {
        let recipient = typingRecipient
        let ranking = TypingConsent.carried(AppSettings.aiConsentKeys, to: recipient)
        if ranking != AppSettings.aiConsentKeys { AppSettings.aiConsentKeys = ranking }
        let assist = TypingConsent.carried(AppSettings.assistConsentKeys, to: recipient)
        if assist != AppSettings.assistConsentKeys { AppSettings.assistConsentKeys = assist }
        ContextSync.shared.carryConsent(to: recipient)
    }

    /// What the switches show: on also while there is no text model.
    static var wantsRanking: Bool { TypingConsent.isOn(AppSettings.aiConsentKeys) }
    static var wantsAssist: Bool { TypingConsent.isOn(AppSettings.assistConsentKeys) }

    static var typingRecipient: TypingConsent.Recipient {
        do {
            // An unfinished setup receives nothing, so it isn't another service.
            guard let config = try ConfigStore.read(.llm).flatMap(LLMEndpointConfig.init(endpoint:)) else { return .missing }
            return .service(config.typingConsentKey)
        } catch {
            return .unreadable
        }
    }

    static func revokeAll() {
        AppSettings.aiConsentKeys = []
        AppSettings.assistConsentKeys = []
        ContextSync.shared.consent = nil
    }
}
