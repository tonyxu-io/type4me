import Foundation

/// App Review 5.1.2(i): before speech or text leaves the iPhone for a
/// third-party AI service, name the service and get the user's OK.
///
/// Agreement is kept per service (`asr:volcano`, `llm:deepseek`, …), so
/// switching to a service the user hasn't agreed to asks again, while
/// switching back to one already agreed to doesn't. Typing is stricter: see
/// `TypingConsent`.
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
                receives: L("你用键盘听写或说命令时录下的声音和你设置的热词", "The audio recorded while you dictate or speak a command, plus your hotwords")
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
        let agreed = AppSettings.aiConsentKeys
        return recipients.allSatisfy { agreed.contains($0.key) }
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
        typingAgreement.map(TypingConsent.isOutdated) ?? false
    }

    static func setRanksCandidates(_ on: Bool) {
        guard let keys = keys(AppSettings.aiConsentKeys, agreeing: on) else { return }
        AppSettings.aiConsentKeys = keys
        AppSettings.rankingAwaitsConsent = false
    }

    /// Rewriting, translating, replies and commands. Each sends something only
    /// when asked to, so it is agreed to apart from Smart Ranking.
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
        AppSettings.assistAwaitsConsent = false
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

    /// Call after the text model was changed or switched. Harmless at any
    /// other time.
    static func dropTypingConsentToOtherServices() {
        let recipient = typingRecipient
        let ranking = AppSettings.aiConsentKeys, assist = AppSettings.assistConsentKeys
        let keptRanking = TypingConsent.pruned(ranking, for: recipient), keptAssist = TypingConsent.pruned(assist, for: recipient)
        if keptRanking != ranking {
            if TypingConsent.isLeftBehind(ranking, by: recipient) {
                AppSettings.rankingAwaitsConsent = true
                SharedLog.add(L("智能排序停下：处理模型换了服务商或地址，等用户同意", "Smart Ranking stopped: the text model has another provider or address, waiting for the user's OK"))
            }
            AppSettings.aiConsentKeys = keptRanking
        }
        if keptAssist != assist {
            if TypingConsent.isLeftBehind(assist, by: recipient) {
                AppSettings.assistAwaitsConsent = true
                SharedLog.add(L("AI 辅助停下：处理模型换了服务商或地址，等用户同意", "AI Assist stopped: the text model has another provider or address, waiting for the user's OK"))
            }
            AppSettings.assistConsentKeys = keptAssist
        }
    }

    static var typingRecipient: TypingConsent.Recipient {
        do {
            guard let llm = try ConfigStore.read(.llm) else { return .missing }
            return .service(TypingConsent.key(provider: llm.provider, baseURL: llm.fields["baseURL"] ?? ""))
        } catch {
            return .unreadable
        }
    }

    static func revokeAll() {
        AppSettings.aiConsentKeys = []
        AppSettings.assistConsentKeys = []
        AppSettings.rankingAwaitsConsent = false
        AppSettings.assistAwaitsConsent = false
    }
}
