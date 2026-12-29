import Foundation
import Type4MeIntelliSenseCore
import Type4MeTransferCore

/// From the recognized words to the text to insert: snippets, the mode's
/// text model, then the Text Output settings. The app and the keyboard both
/// run it.
@MainActor
struct DictationText {
    var snippets: [Type4MeTransferPayload.Snippet]
    var llm: Type4MeTransferPayload.Endpoint?
    var log: @MainActor (String) -> Void
    var context: ContextSync = .shared

    nonisolated static let retryTimeout: TimeInterval = 10

    struct Result: Equatable {
        var text: String
        /// What was said, when the text is something else; undo offers it.
        var spoken: String?
        var note: String?
    }

    /// Modes that only tidy up what was said, which can be done in part
    /// without a model. The user's own prompts can ask for anything.
    static func tidiesLocally(_ mode: DictationMode) -> Bool {
        mode.kind == .intelliSense || ModePrompts.polishesOnly(mode)
    }

    /// `language` is the one the keyboard was typing in; nil leaves the
    /// language to what was recognized.
    func process(_ raw: String, mode: DictationMode, language: InputLanguage? = nil, field: FieldContext?) async -> Result {
        // Snippets run before the mode, as on the Mac, so a model sees the
        // corrected words.
        let input = SnippetPattern.apply(snippets, to: raw)
        var output = input
        var note: String?
        let definition = mode.definition
        // Some services can't be told a language, and people switch.
        let isOtherLanguage = language?.isContradicted(by: input) ?? false
        if isOtherLanguage {
            log(L("识别结果不是键盘当前的语言（\(language?.code ?? "")）", "The recognized text isn't in the keyboard's language (\(language?.code ?? ""))"))
        }
        // The Mac's short-text skip: below the mode's threshold the words go
        // out as recognized, without a round trip to the text model.
        let threshold = definition?.shortTextExemption ?? 0
        let skipsLLM = mode.usesLLM && threshold > 0 && !isOtherLanguage
            && input.trimmingCharacters(in: .whitespacesAndNewlines).count < threshold
        if skipsLLM {
            log(L("少于 \(threshold) 字，跳过\(mode.title)", "Under \(threshold) characters, so \(mode.title) was skipped"))
        }
        if mode.usesLLM, !skipsLLM {
            // Intelli Sense keeps the speaker's language, and its check turns
            // down a reply in another one, so that takes a translation.
            let translates = mode.kind == .intelliSense && isOtherLanguage
            let intelliSense = mode.kind == .intelliSense && !translates
                ? PhoneIntelliSense.request(text: input, field: field)
                : nil
            let translation = translates ? language.map { ModePrompts.translation(to: $0.translationTarget, text: input) } : nil
            if let endpoint = llm, let config = LLMEndpointConfig(endpoint: endpoint),
               let request = intelliSense?.prompt ?? translation ?? ModePrompts.request(for: mode, text: input, language: language) {
                let started = Date()
                do {
                    let background = context.background(for: config)
                    let knownTerms = background == nil ? [] : context.hotwords
                    // The user's own prompts may want what is in the background,
                    // such as their name under an email.
                    let keepsToWords = [.intelliSense, .translation].contains(mode.kind) || ModePrompts.polishesOnly(mode)
                    let shown = background.map { keepsToWords ? $0 + "\n" + UserContext.onlyConfirmsSpelling : $0 }
                    let client = ChatClient(config: config, background: { _ in shown })
                    output = try await client.complete(system: request.system, user: request.user)
                    if let intelliSense {
                        let checked = PhoneIntelliSense.check(output, input: input, request: intelliSense, knownTerms: knownTerms)
                        output = checked.text
                        if let rejection = checked.rejection {
                            output = tidied(input, mode: mode, field: field)
                            log(L("智能感知结果没通过检查（\(rejection)），已改用基础整理", "Intelli Sense output didn't pass the check (\(rejection)), so basic cleanup was used"))
                        }
                        log(L("智能感知场景：\(intelliSense.summary)", "Intelli Sense scene: \(intelliSense.summary)"))
                    } else if ModePrompts.polishesOnly(mode), !isOtherLanguage {
                        if let violation = TranscriptGrounding.violation(input: input, output: output, knownTerms: knownTerms) {
                            output = tidied(input, mode: mode, field: field)
                            log(L("\(mode.title)结果没通过检查（\(violation.reason)），已改用基础整理", "\(mode.title) output didn't pass the check (\(violation.reason)), so basic cleanup was used"))
                        }
                    } else if keepsToWords, let background, !TranscriptGrounding.termsTaken(from: background, knownTerms: knownTerms, input: input, output: output).isEmpty {
                        // The name may be right, as LinkedIn is for 领英. Then
                        // it also comes up without the background.
                        log(L("结果里有原文没提到、背景资料里有的名称，不带背景资料重试一次", "The result has a name from the background that wasn't said; retrying once without the background"))
                        output = try await ChatClient(config: config).complete(system: request.system, user: request.user, timeout: Self.retryTimeout)
                    }
                    if mode.kind == .translation {
                        let checked = try await checkTranslation(output, raw: input, target: ModePrompts.translationTarget(of: mode), client: client)
                        output = checked.text
                        note = checked.note
                    } else if let language, translates || (ModePrompts.polishesOnly(mode) && language.isContradicted(by: output)) {
                        let checked = try await checkLanguage(output, raw: input, language: language, client: client)
                        output = checked.text
                        note = checked.note
                    }
                    log(L("\(mode.title) 完成，用时 \(Int(Date().timeIntervalSince(started) * 1000)) ms", "\(mode.title) finished in \(Int(Date().timeIntervalSince(started) * 1000)) ms"))
                } catch {
                    output = tidied(input, mode: mode, field: field)
                    note = Self.tidiesLocally(mode)
                        ? L("处理失败，只做了基础整理", "Processing failed, so only basic cleanup was done")
                        : L("处理失败，已用原文", "Processing failed, so your original words were used")
                    log(L("\(mode.title) 失败：\(error.localizedDescription)", "\(mode.title) failed: \(error.localizedDescription)"))
                }
            } else if Self.tidiesLocally(mode), !isOtherLanguage {
                output = tidied(input, mode: mode, field: field)
                log(L("没有处理模型，做了基础整理", "No text model, so basic cleanup was done"))
            } else {
                note = L("没有配置处理模型，已用原文", "No text model is set up, so your original words were used")
            }
        }
        let text = TextOutputSettings.format(output, mode: definition)
        let spoken = TextOutputSettings.format(input, mode: nil)
        return Result(text: text, spoken: spoken == text ? nil : spoken, note: note)
    }

    private func tidied(_ input: String, mode: DictationMode, field: FieldContext?) -> String {
        guard Self.tidiesLocally(mode) else { return input }
        guard let field else { return LocalCleanup.apply(input) }
        let before = field.before.reversed().first { $0 != " " }
        let after = field.after.first { $0 != " " }
        let isOneLine = [.search, .singleLine].contains(PhoneIntelliSense.scene(for: field).1)
        return LocalCleanup.apply(
            input,
            startsSentence: before.map { $0.isNewline || "。！？.!?".contains($0) } ?? true,
            endsSentence: !isOneLine && (after?.isNewline ?? true)
        )
    }

    /// The Mac's rule: a reply confidently in the wrong language gets one
    /// retry with a stricter prompt; a second miss, or an unsafe reply, falls
    /// back to the original words instead of inserting it.
    private func checkTranslation(_ output: String, raw: String, target: TranslationLanguage, client: ChatClient) async throws -> (text: String, note: String?) {
        let validator = TranslationOutputValidator.production
        var candidate = output
        var attempt = TranslationValidationAttempt.initial
        while true {
            switch TranslationValidationPolicy.action(for: validator.validate(candidate, target: target), attempt: attempt) {
            case .accept:
                return (candidate, nil)
            case .retry:
                log(L("翻译结果不是\(target.displayName)，重试一次", "The translation wasn't in \(target.displayName); retrying once"))
                let retry = ModePrompts.translationRetry(to: target, text: raw)
                candidate = try await client.complete(system: retry.system, user: retry.user)
                attempt = .retry
            case .reject:
                log(L("翻译结果没通过检查（目标\(target.displayName)）", "The translation didn't pass the check (target \(target.displayName))"))
                return (raw, L("翻译结果不是\(target.displayName)，已用原文", "The translation wasn't in \(target.displayName), so your original words were used"))
            }
        }
    }

    /// The same rule for the keyboard's language. Goes by the script, so
    /// Traditional Chinese passes as Chinese.
    private func checkLanguage(_ output: String, raw: String, language: InputLanguage, client: ChatClient) async throws -> (text: String, note: String?) {
        guard language.isContradicted(by: output) else { return (output, nil) }
        log(L("结果不是键盘当前的语言，重试一次", "The result wasn't in the keyboard's language; retrying once"))
        let retry = ModePrompts.translationRetry(to: language.translationTarget, text: raw)
        let candidate = try await client.complete(system: retry.system, user: retry.user)
        guard language.isContradicted(by: candidate) else { return (candidate, nil) }
        let name = language.translationTarget.displayName
        log(L("重试后仍不是\(name)", "Still not in \(name) after retrying"))
        return (raw, L("处理结果不是\(name)，已用原文", "The result wasn't in \(name), so your original words were used"))
    }
}

/// How long the user waited after Done, for Diagnostics.
struct DictationTiming {
    var stoppedAt: Date
    var heardAt: Date

    func summary(at now: Date = Date()) -> String {
        func ms(_ from: Date, _ to: Date) -> Int { Int(to.timeIntervalSince(from) * 1000) }
        let total = ms(stoppedAt, now), speech = ms(stoppedAt, heardAt), text = ms(heardAt, now)
        return L("说完到出字 \(total) ms（识别 \(speech)，处理 \(text)）", "Done to text: \(total) ms (recognition \(speech), processing \(text))")
    }
}
