import Type4MeTransferCore
import XCTest

/// Dictation follows the keyboard's language: from the start command through
/// the speech service to the text model's result.
final class VoiceLanguageTests: XCTestCase {

    private let chineseSpeech = "我们明天下午三点开会，记得带上电脑"
    private let englishSpeech = "Let's meet at three tomorrow and bring your laptop"

    // MARK: - From the keyboard to the app

    func testStartCommandCarriesTheLanguage() throws {
        for language in [InputLanguage.english, .chinese] {
            let command = KeyboardCommand(kind: .start, requestID: UUID(), mode: .quick, language: language)
            let decoded = try JSONDecoder().decode(KeyboardCommand.self, from: JSONEncoder().encode(command))
            XCTAssertEqual(decoded.language, language)
        }
        let plain = try JSONEncoder().encode(KeyboardCommand(kind: .start, requestID: UUID(), mode: .quick))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("language"))
        XCTAssertNil(try JSONDecoder().decode(KeyboardCommand.self, from: plain).language, "a command from before")
    }

    // MARK: - Speech recognition

    private func fields(_ provider: String, _ fields: [String: String], _ language: InputLanguage) -> [String: String] {
        language.applied(to: .init(provider: provider, fields: fields))
    }

    func testEachServiceIsSetToTheKeyboardsLanguage() {
        let expected: [(provider: String, field: String, chinese: String, english: String)] = [
            ("deepgram", "language", "zh", "en"),
            ("elevenlabs", "language", "zh", "en"),
            ("grok", "language", "zh", "en"),
            ("groq", "language", "zh", "en"),
            ("mistral", "language", "zh", "en"),
            ("azure", "language", "zh", "en"),
            ("mimo", "language", "zh", "en"),
            ("bailian", "languageHint", "zh", "en"),
            ("gemini", "languageCode", "cmn-Hans-CN", "en-US"),
            ("metaMuse", "languageBias", "Chinese", "English"),
        ]
        for (provider, field, chinese, english) in expected {
            XCTAssertNotNil(ASRProvider(rawValue: provider), provider)
            XCTAssertEqual(fields(provider, [field: chinese], .english)[field], english, provider)
            XCTAssertEqual(fields(provider, [field: english], .chinese)[field], chinese, provider)
            XCTAssertEqual(fields(provider, [:], .english)[field], english, provider)
        }
    }

    func testRegionalChoicesStayWithinTheLanguage() {
        XCTAssertEqual(fields("deepgram", ["language": "zh-TW"], .chinese)["language"], "zh-TW")
        XCTAssertEqual(fields("deepgram", ["language": "zh-TW"], .english)["language"], "en")
        XCTAssertEqual(fields("deepgram", ["language": "en-GB"], .english)["language"], "en-GB")
        XCTAssertEqual(fields("gemini", ["languageCode": "yue-Hant-HK"], .chinese)["languageCode"], "yue-Hant-HK")
        XCTAssertEqual(fields("volcano", ["appKey": "k"], .english), ["appKey": "k"], "has no language to set")
    }

    /// Through the real config, so a field a service renames fails here.
    func testConfigsReadTheLanguage() throws {
        let endpoint = Type4MeTransferPayload.Endpoint(provider: "deepgram", fields: ["apiKey": "k", "language": "zh"])
        func language(_ language: InputLanguage?) throws -> String {
            try XCTUnwrap(PhoneASR.config(for: endpoint, language: language) as? DeepgramASRConfig).language
        }
        XCTAssertEqual(try language(.english), "en")
        XCTAssertEqual(try language(.chinese), "zh")
        XCTAssertEqual(try language(nil), "zh", "no language key: as set up")

        let gemini = Type4MeTransferPayload.Endpoint(provider: "gemini", fields: ["apiKey": "k"])
        let config = try XCTUnwrap(PhoneASR.config(for: gemini, language: .english) as? GeminiASRConfig)
        XCTAssertEqual(config.languageCode, "en-US")
    }

    func testServicesWithoutAFieldGetTheLanguageInTheRequest() throws {
        let stepfun = Type4MeTransferPayload.Endpoint(provider: "stepfun", fields: ["apiKey": "k"])
        let sonioxConfig = try XCTUnwrap(SonioxASRConfig(credentials: ["apiKey": "k"]))
        func request(_ language: InputLanguage?) throws -> (stepfun: String, soniox: String) {
            let options = PhoneASR.requestOptions(for: stepfun, language: language)
            return (
                StepFunASRProtocol.buildSessionUpdateMessage(options: options).filter { !$0.isWhitespace },
                try SonioxProtocol.buildStartMessage(config: sonioxConfig, options: options).filter { !$0.isWhitespace }
            )
        }
        XCTAssertTrue(try request(.english).stepfun.contains(#""language":"en""#))
        XCTAssertTrue(try request(.chinese).stepfun.contains(#""language":"zh""#))
        XCTAssertTrue(try request(nil).stepfun.contains(#""language":"zh""#))
        XCTAssertTrue(try request(.english).soniox.contains(#""language_hints":["en"]"#))
        XCTAssertTrue(try request(.chinese).soniox.contains(#""language_hints":["zh","en"]"#))
        XCTAssertTrue(try request(nil).soniox.contains(#""language_hints":["zh","en"]"#))
    }

    func testOpenAIUploadNamesTheLanguage() async throws {
        let endpoint = Type4MeTransferPayload.Endpoint(provider: "openai", fields: ["apiKey": "k", "baseURL": "https://voice-language.invalid/v1"])
        for (language, code) in [(InputLanguage.english, "en"), (.chinese, "zh")] as [(InputLanguage, String)] {
            FakeModel.start(replies: ["text"])
            defer { FakeModel.stop() }
            let client = OpenAIASRClient()
            let config = try XCTUnwrap(PhoneASR.config(for: endpoint, language: language))
            try await client.connect(config: config, options: PhoneASR.requestOptions(for: endpoint, language: language))
            try await client.sendAudio(Data(count: 32_000))
            try await client.endAudio()
            XCTAssertTrue(try XCTUnwrap(FakeModel.requests.first).contains("name=\"language\"\r\n\r\n\(code)\r\n"))
        }
    }

    /// What Azure is sent: the keyboard's language whatever the service is set
    /// to, and nothing for it to detect the language itself.
    func testAcceptanceAzureIsAskedForTheKeyboardsLanguage() throws {
        let cases: [(keyboard: InputLanguage?, setting: String?, sent: String?)] = [
            (.chinese, nil, "zh"), (.chinese, "", "zh"), (.chinese, "auto", "zh"), (.chinese, "en", "zh"), (.chinese, "ja", "zh"),
            (.english, nil, "en"), (.english, "", "en"), (.english, "auto", "en"), (.english, "zh", "en"), (.english, "yue", "en"),
            (.chinese, "yue", "yue"),
            (nil, nil, nil), (nil, "", nil), (nil, "auto", nil), (nil, " Auto ", nil),
            (nil, "ja", "ja"),
        ]
        for (keyboard, setting, sent) in cases {
            let name = "keyboard \(keyboard?.rawValue ?? "none"), setting \(setting ?? "none")"
            func config(_ mode: String) throws -> AzureASRConfig {
                var fields = ["apiKey": "k", "resource": "my-resource", ASRRecognitionMode.credentialKey: mode]
                fields["language"] = setting
                return try XCTUnwrap(PhoneASR.config(for: .init(provider: "azure", fields: fields), language: keyboard) as? AzureASRConfig)
            }

            let update = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(AzureMAIProtocol.sessionUpdateMessage(config: config("streaming")).utf8)) as? [String: Any])
            let session = try XCTUnwrap(update["session"] as? [String: Any])
            let input = try XCTUnwrap((session["audio"] as? [String: Any])?["input"] as? [String: Any])
            let transcription = try XCTUnwrap(input["transcription"] as? [String: Any])
            if let sent {
                XCTAssertEqual(transcription["language"] as? String, sent, name)
            } else {
                XCTAssertTrue(transcription["language"] is NSNull, name)
            }

            let batch = try config("batch")
            XCTAssertEqual(batch.recognitionMode, .batch)
            let body = try XCTUnwrap(AzureMAIBatchTranscriber().makeRequest(pcmData: Data(count: 320), config: batch, options: ASRRequestOptions()).httpBody)
            let locales = String(decoding: body, as: UTF8.self).range(of: #""locales":\[[^\]]*\]"#, options: .regularExpression)
                .map { String(decoding: body, as: UTF8.self)[$0] }
            XCTAssertEqual(locales.map(String.init), sent.map { #""locales":["\#($0)"]"# }, name)
        }
    }

    // MARK: - Telling the languages apart

    func testNamesAndTermsDoNotMakeItTheOtherLanguage() {
        XCTAssertTrue(InputLanguage.english.isContradicted(by: chineseSpeech))
        XCTAssertTrue(InputLanguage.english.isContradicted(by: "好的"))
        XCTAssertTrue(InputLanguage.english.isContradicted(by: "帮我看一下 GitHub 的 issue"))
        XCTAssertFalse(InputLanguage.english.isContradicted(by: englishSpeech))
        XCTAssertFalse(InputLanguage.english.isContradicted(by: "Let's meet 小王 at the station tomorrow"))
        XCTAssertTrue(InputLanguage.chinese.isContradicted(by: englishSpeech))
        XCTAssertFalse(InputLanguage.chinese.isContradicted(by: chineseSpeech))
        XCTAssertFalse(InputLanguage.chinese.isContradicted(by: "用 Claude Code 跑 review"))
        XCTAssertFalse(InputLanguage.chinese.isContradicted(by: "Claude Code"), "a name on its own")
        for language in [InputLanguage.chinese, .english] {
            XCTAssertFalse(language.isContradicted(by: ""))
            XCTAssertFalse(language.isContradicted(by: "123 🙂"))
        }
    }

    // MARK: - Polish

    private func process(_ text: String, _ mode: DictationMode, _ language: InputLanguage?, replies: [String], context: ContextSync = .init(defaults: nil, source: { nil })) async -> (text: String, note: String?, requests: [String]) {
        FakeModel.start(replies: replies)
        defer { FakeModel.stop() }
        let endpoint = Type4MeTransferPayload.Endpoint(
            provider: "custom", fields: ["apiKey": "k", "model": "m", "baseURL": "https://voice-language.invalid/v1"]
        )
        let result = await DictationText(snippets: [], llm: endpoint, log: { _ in }, context: context)
            .process(text, mode: mode, language: language, field: nil)
        return (result.text, result.note, FakeModel.requests)
    }

    private func mode(_ kind: ModeDefinition.Kind) -> DictationMode { DictationMode(.builtIn(kind)) }

    func testAcceptanceEnglishKeyboardOutputsEnglish() async throws {
        for kind in [ModeDefinition.Kind.formalWriting, .intelliSense] {
            let result = await process(chineseSpeech, mode(kind), .english, replies: [englishSpeech])
            XCTAssertEqual(result.text, englishSpeech, "\(kind)")
            XCTAssertNil(result.note)
            XCTAssertEqual(result.requests.count, 1)
            XCTAssertTrue(try XCTUnwrap(result.requests.first).contains("English"), "\(kind)")
        }
        let spoken = await process(englishSpeech, mode(.formalWriting), .english, replies: [englishSpeech])
        XCTAssertEqual(spoken.text, englishSpeech)
        XCTAssertTrue(try XCTUnwrap(spoken.requests.first).contains("# Output language: English"))
    }

    func testAcceptanceChineseKeyboardOutputsChinese() async throws {
        for kind in [ModeDefinition.Kind.formalWriting, .intelliSense] {
            let result = await process(englishSpeech, mode(kind), .chinese, replies: [chineseSpeech])
            XCTAssertEqual(result.text, chineseSpeech, "\(kind)")
            XCTAssertNil(result.note)
            XCTAssertEqual(result.requests.count, 1)
            XCTAssertTrue(try XCTUnwrap(result.requests.first).contains("Chinese"), "\(kind)")
        }
        let spoken = await process(chineseSpeech, mode(.formalWriting), .chinese, replies: [chineseSpeech])
        XCTAssertEqual(spoken.text, chineseSpeech)
        XCTAssertTrue(try XCTUnwrap(spoken.requests.first).contains("# Output language: Simplified Chinese"))
    }

    func testAReplyInTheOtherLanguageIsRetriedOnce() async {
        let retried = await process(chineseSpeech, mode(.formalWriting), .english, replies: [chineseSpeech, englishSpeech])
        XCTAssertEqual(retried.text, englishSpeech)
        XCTAssertEqual(retried.requests.count, 2)

        let missed = await process(chineseSpeech, mode(.formalWriting), .english, replies: [chineseSpeech, chineseSpeech])
        XCTAssertEqual(missed.text, chineseSpeech, "never loses what was said")
        XCTAssertNotNil(missed.note)
        XCTAssertEqual(missed.requests.count, 2)
    }

    func testShortTextInTheOtherLanguageStillGoesToTheModel() async {
        var definition = ModeDefinition.builtIn(.formalWriting)
        definition.shortTextExemption = 10
        let saved = ModeLibrary.all
        ModeLibrary.all = [definition]
        defer { ModeLibrary.all = saved }
        let mode = DictationMode(definition)
        let other = await process("好的", mode, .english, replies: ["Okay"])
        XCTAssertEqual(other.text, "Okay")
        let same = await process("Okay", mode, .english, replies: ["unused"])
        XCTAssertEqual(same.text, "Okay")
        XCTAssertEqual(same.requests, [])
    }

    func testARequestForAnotherLanguageIsLeftAlone() async throws {
        let agent = await process("Write to Wang in Chinese that I'm late", mode(.agentMode), .english, replies: ["王先生，我会晚到一会儿。"])
        XCTAssertEqual(agent.text, "王先生，我会晚到一会儿。")
        XCTAssertEqual(agent.requests.count, 1)

        let translated = await process(chineseSpeech, mode(.translation), .chinese, replies: [englishSpeech])
        XCTAssertEqual(translated.text, englishSpeech, "Translate keeps its own target")
        XCTAssertFalse(try XCTUnwrap(translated.requests.first).contains("# Output language"))
    }

    // MARK: - Names that weren't said

    private let why = "为什么为什么"

    /// A context file the user agreed to send, with LinkedIn in it.
    private func contextWithLinkedIn() async throws -> ContextSync {
        let suite = "VoiceLanguageTests.context"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let source = try XCTUnwrap(ContextSource(address: "https://example.com/context.md", token: ""))
        var sync = ContextSync(defaults: defaults, source: { source })
        sync.fetch = { _, _ in .changed("I found my job on LinkedIn.\nHotwords: LinkedIn, 领英", etag: nil) }
        sync.start()
        await sync.refresh()
        let endpoint = Type4MeTransferPayload.Endpoint(
            provider: "custom", fields: ["apiKey": "k", "model": "m", "baseURL": "https://voice-language.invalid/v1"]
        )
        sync.consent = try XCTUnwrap(LLMEndpointConfig(endpoint: endpoint)).typingConsentKey
        return sync
    }

    func testWhyWhyStaysWhenTheModelPicksANameFromTheBackground() async throws {
        let context = try await contextWithLinkedIn()
        for kind in [ModeDefinition.Kind.intelliSense, .formalWriting] {
            for reply in ["LinkedIn", "领英", "为什么 LinkedIn？", "为什么？"] {
                let result = await process(why, mode(kind), .chinese, replies: [reply], context: context)
                XCTAssertTrue(result.text.hasPrefix(why), "\(kind) \(reply): \(result.text)")
                XCTAssertTrue(try XCTUnwrap(result.requests.first).contains("LinkedIn"))
            }
            let kept = await process(why, mode(kind), .chinese, replies: ["为什么？为什么？"], context: context)
            XCTAssertEqual(kept.text, "为什么？为什么？")
        }
    }

    func testLinkedInStaysWhenItWasSaid() async throws {
        let context = try await contextWithLinkedIn()
        for kind in [ModeDefinition.Kind.intelliSense, .formalWriting] {
            let result = await process("我在 linked in 上找工作", mode(kind), .chinese, replies: ["我在 LinkedIn 上找工作。"], context: context)
            XCTAssertEqual(result.text, "我在 LinkedIn 上找工作。")
        }
    }

    func testATranslationWithANameFromTheBackgroundIsDoneAgainWithoutIt() async throws {
        let context = try await contextWithLinkedIn()
        for mode in [mode(.intelliSense), mode(.translation)] {
            let wrong = await process(why, mode, .english, replies: ["LinkedIn", "Why? Why?"], context: context)
            XCTAssertEqual(wrong.text, "Why? Why?")
            XCTAssertEqual(wrong.requests.count, 2)
            XCTAssertFalse(try XCTUnwrap(wrong.requests.last).contains("LinkedIn"))
        }
        let right = await process("我在领英上找工作", mode(.intelliSense), .english, replies: ["I'm job hunting on LinkedIn.", "I'm job hunting on LinkedIn."], context: context)
        XCTAssertEqual(right.text, "I'm job hunting on LinkedIn.")
    }

    // MARK: - Without a usable reply

    private let corrected = "我们明天下午三点哦不四点开会"

    func testSmartCleanupWithoutAModelTidiesUpHere() async {
        let stage = DictationText(snippets: [], llm: nil, log: { _ in })
        let smart = await stage.process(corrected, mode: mode(.intelliSense), field: nil)
        XCTAssertEqual(smart, .init(text: "我们明天下午四点开会。", spoken: corrected, note: nil))
        let raw = await stage.process(corrected, mode: .quick, field: nil)
        XCTAssertEqual(raw, .init(text: corrected, spoken: nil, note: nil))
        let translated = await stage.process(corrected, mode: mode(.translation), field: nil)
        XCTAssertEqual(translated.text, corrected)
        XCTAssertNotNil(translated.note)
    }

    func testAFailedReplyIsTidiedUpHereAndSaysSo() async {
        let result = await process(corrected, mode(.intelliSense), nil, replies: [])
        XCTAssertEqual(result.text, "我们明天下午四点开会。")
        XCTAssertNotNil(result.note)
    }

    func testARejectedReplyIsTidiedUpHere() async {
        let result = await process(corrected, mode(.intelliSense), nil, replies: ["```\n开会\n```"])
        XCTAssertEqual(result.text, "我们明天下午四点开会。")
    }

    func testTidyingUpFitsWhereTheTextGoes() async {
        let stage = DictationText(snippets: [], llm: nil, log: { _ in })
        let middle = await stage.process("we should go now", mode: mode(.intelliSense), field: FieldContext(before: "I think ", after: " or later"))
        XCTAssertEqual(middle.text, "we should go now")
        let end = await stage.process("we should go now", mode: mode(.intelliSense), field: FieldContext(before: "I think ", after: "\nBye"))
        XCTAssertEqual(end.text, "we should go now.")
    }

    func testWithoutALanguageThePromptIsUnchanged() throws {
        let request = try XCTUnwrap(ModePrompts.request(for: mode(.formalWriting), text: chineseSpeech))
        XCTAssertFalse(((request.system ?? "") + request.user).contains("# Output language"))
    }
}

/// Answers requests to the text model or a speech upload in order and keeps what was sent.
private final class FakeModel: URLProtocol {
    nonisolated(unsafe) private static var replies: [String] = []
    nonisolated(unsafe) private(set) static var requests: [String] = []

    static func start(replies: [String]) {
        self.replies = replies
        requests = []
        URLProtocol.registerClass(FakeModel.self)
    }

    static func stop() { URLProtocol.unregisterClass(FakeModel.self) }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "voice-language.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(String(decoding: body, as: UTF8.self))
        let reply = Self.replies.isEmpty ? "" : Self.replies.removeFirst()
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]], "text": reply])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private var body: Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }
}
