import Type4MeIntelliSenseCore
import Type4MeTransferCore
import XCTest

/// Replies to a copied screenshot, from the clipboard to the request the text
/// model gets. The model is a fake behind the real `ChatClient`.
@MainActor
final class ReplyScreenshotTests: XCTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xFB, 0xEF, 0xBE, 0x00, 0x10])
    private let family = "9:41\n< 12\n相亲相爱一家人(8)\n二姨\n祝大家圣诞快乐！\n表哥\n晚上一起吃饭"
    private let threeTones = #"{"group":false,"names":[],"short":"几点？","warm":"好呀，约几点？","formal":"好的，请问几点见面？"}"#
    private var typed = ""
    private var recognized: String? = "小林\n明晚一起吃饭吗？"
    private var agreed = true

    override func tearDown() {
        VisionModel.stop()
        super.tearDown()
    }

    private func makeReplier(provider: String = "openai", timeout: Duration = .seconds(5)) throws -> Replier {
        let endpoint = Type4MeTransferPayload.Endpoint(provider: provider, fields: [
            "apiKey": "k", "model": "m", "baseURL": "https://vision.invalid/v1",
        ])
        let client = ChatClient(config: try XCTUnwrap(LLMEndpointConfig(endpoint: endpoint)))
        return Replier(
            service: "vision.invalid", timeout: .seconds(5), screenshotTimeout: timeout,
            read: { [unowned self] in .success(ReplySource(message: "", typed: typed, picture: Data("png".utf8))) },
            isSameField: { true },
            mayAsk: { [unowned self] in agreed },
            insert: { _ in },
            screenshots: ScreenshotSteps(
                prepare: { [jpeg, unowned self] picture in
                    XCTAssertEqual(picture, Data("png".utf8))
                    return recognized.map { ReplyScreenshot(jpeg: jpeg, text: $0) }
                },
                isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent,
                view: { try await client.complete(system: $0, user: $1, jpeg: $2) }
            ),
            complete: { try await client.complete(system: $0, user: $1) }
        )
    }

    private func settle(_ replier: Replier) async throws {
        replier.ask()
        for _ in 0..<500 {
            guard replier.step == .asking || replier.step == .reading else { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("still asking")
    }

    private func content(_ index: Int, role: String = "user") throws -> Any {
        let messages = try XCTUnwrap(VisionModel.requests[index]["messages"] as? [[String: Any]])
        return try XCTUnwrap(messages.first { $0["role"] as? String == role }?["content"])
    }

    // MARK: - The model can view it

    func testTheScreenshotGoesAsADataURLAndThreeTonesComeBack() async throws {
        VisionModel.start([.text(threeTones)])
        typed = "我觉得"
        let replier = try makeReplier()
        replier.ask()
        XCTAssertEqual(replier.step, .reading, "nothing sent yet")
        try await settle(replier)

        XCTAssertEqual(replier.drafts, [
            ReplyDraft(tone: .short, text: "几点？"),
            ReplyDraft(tone: .warm, text: "好呀，约几点？"),
            ReplyDraft(tone: .formal, text: "好的，请问几点见面？"),
        ])
        XCTAssertEqual(VisionModel.requests.count, 1)
        let parts = try XCTUnwrap(content(0) as? [[String: Any]])
        XCTAssertEqual(parts as NSArray, [
            ["type": "text", "text": #"{"screenshot":true,"typed":"我觉得"}"#],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,/9j/++++ABA="]],
        ] as NSArray, "without the recognized text")
        XCTAssertEqual(replier.screenshot, jpeg)
        XCTAssertNil(replier.message)
        XCTAssertFalse(replier.usesScreenshotText)

        replier.close()
        XCTAssertNil(replier.screenshot, "not kept")
    }

    func testClaudeGetsItsOwnImageBlock() async throws {
        VisionModel.start([.text(threeTones)])
        let replier = try makeReplier(provider: "claude")
        try await settle(replier)
        XCTAssertEqual(replier.drafts.count, 3)
        let parts = try XCTUnwrap(content(0) as? [[String: Any]])
        XCTAssertEqual(parts as NSArray, [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": "/9j/++++ABA="]],
            ["type": "text", "text": #"{"screenshot":true}"#],
        ] as NSArray)
    }

    func testTheLargestScreenshotFitsTheRelay() async throws {
        VisionModel.start([.text(threeTones)])
        let endpoint = Type4MeTransferPayload.Endpoint(provider: "openai", fields: ["model": "m", "baseURL": "https://vision.invalid/v1"])
        let screenshot = ReplyScreenshot(jpeg: Data(repeating: 0xFF, count: ReplyScreenshot.maxBytes), text: family)
        let source = ReplySource(message: "", typed: String(repeating: "字", count: 300))
        let request = ReplyRequest(screenshot: screenshot, asText: false, source: source)
        _ = try await ChatClient(config: XCTUnwrap(LLMEndpointConfig(endpoint: endpoint)))
            .complete(system: request.system, user: request.user, jpeg: screenshot.jpeg)
        XCTAssertLessThan(try XCTUnwrap(VisionModel.sizes.first), 1_048_576)
    }

    // MARK: - Groups

    /// The model tells from the picture; nothing in the text gives it away.
    func testAGroupSeenInTheScreenshotIsAnsweredAsOne() async throws {
        recognized = "周末爬山\n二姨\n晚上一起吃饭\n表哥\n可以"
        let reply = #"{"group":true,"names":["二姨","表哥"],"short":"大家几点到？","warm":"谢谢二姨！","formal":"您几点方便？"}"#
        VisionModel.start([.text(reply), .text(reply)])
        let replier = try makeReplier()
        try await settle(replier)
        XCTAssertEqual(replier.drafts, [ReplyDraft(tone: .short, text: "大家几点到？")], "none to one member")

        typed = "二姨，"
        try await settle(replier)
        XCTAssertEqual(replier.drafts.count, 3, "the user picked who to answer")
        XCTAssertEqual(VisionModel.requests.count, 2)
    }

    func testWhetherItIsAGroup() {
        let toOne = #""short":"你几点到？""#
        let cases: [(text: String, group: String, isGroup: Bool)] = [
            (family, "", true),
            (family, #""group":false,"#, false),
            (family, #""group":"yes","names":3,"#, true),
            ("小林\n明晚吃饭吗？", "", false),
            ("小林\n明晚吃饭吗？", #""group":true,"#, true),
            ("Hiking\n12 members\nAnn\nReady?", "", true),
            ("项目群\n@所有人 明天十点开会", "", true),
            ("微信(12)\n小林\n在吗", "", false),
            ("小林(2)\n在吗", "", false),
        ]
        for (text, group, isGroup) in cases {
            let request = ReplyRequest(screenshot: ReplyScreenshot(jpeg: jpeg, text: text), asText: false, source: ReplySource(message: ""))
            XCTAssertEqual(request.drafts("{\(group)\(toOne)}") == nil, isGroup, "\(text) \(group)")
        }
    }

    // MARK: - The model can't

    func testARejectedGroupScreenshotIsAnsweredFromItsText() async throws {
        recognized = family
        let reply = #"{"short":"大家圣诞快乐！","warm":"二姨您也快乐！","formal":"祝各位圣诞快乐。"}"#
        VisionModel.start([.error(400, "The upstream rejected the request"), .text(reply), .text(reply)])
        let replier = try makeReplier()
        try await settle(replier)

        XCTAssertEqual(replier.drafts.map(\.tone), [.short, .formal])
        XCTAssertEqual(VisionModel.requests.count, 2)
        XCTAssertTrue(try content(0) is [Any])
        let sent = try XCTUnwrap(content(1) as? String)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: String], ["message": family])
        XCTAssertTrue(try XCTUnwrap(content(1, role: "system") as? String).contains("This is a group chat."))
        XCTAssertEqual(replier.message, family)
        XCTAssertTrue(replier.usesScreenshotText)

        try await settle(replier)
        XCTAssertEqual(VisionModel.requests.count, 3, "not shown a picture again")
        XCTAssertTrue(try content(2) is String)
        XCTAssertNil(replier.screenshot)
    }

    func testWhichFailuresFallBackToText() async throws {
        let cases: [(VisionModel.Reply, fallsBack: Bool)] = [
            (.error(404, "No endpoints found that support image input"), true),
            (.error(413, "Request body is too large"), true),
            (.error(422, "bad content"), true),
            (.error(500, "image input is not supported"), true),
            (.error(502, "The upstream deployment or model was not found"), true),
            (.text("Sorry, I can't see images."), true),
            (.text("{}"), true),
            (.error(401, "bad key"), false),
            (.error(429, "slow down"), false),
            (.error(502, "The upstream returned an error"), false),
            (.error(504, "The upstream timed out"), false),
            // It saw the picture.
            (.text(#"{"group":true,"short":"你呢？"}"#), false),
        ]
        for (reply, fallsBack) in cases {
            VisionModel.start([reply, .text(threeTones)])
            let replier = try makeReplier()
            try await settle(replier)
            XCTAssertEqual(VisionModel.requests.count, fallsBack ? 2 : 1, "\(reply)")
            XCTAssertEqual(replier.drafts.count, fallsBack ? 3 : 0, "\(reply)")
            if case .error(let code, _) = reply, !fallsBack {
                XCTAssertEqual(replier.step, .stopped(.failed(.http(code))))
            }
        }
    }

    func testASlowModelIsNotAskedAgain() async throws {
        VisionModel.start([.silence, .text(threeTones)])
        let replier = try makeReplier(timeout: .milliseconds(100))
        try await settle(replier)
        XCTAssertEqual(replier.step, .stopped(.failed(.timedOut)))
        XCTAssertEqual(VisionModel.requests.count, 1)
    }

    func testOnlyTheEndOfALongTextIsSent() {
        let text = "旧" + String(repeating: "长", count: ReplySource.maxLength - 1) + "新"
        let request = ReplyRequest(screenshot: ReplyScreenshot(jpeg: jpeg, text: text), asText: true, source: ReplySource(message: ""))
        XCTAssertEqual(request.source.message, String(text.dropFirst()))
    }

    // MARK: - Nothing sent

    func testWhatIsNeverSent() async throws {
        VisionModel.start([])
        let cases: [(String?, ReplyProblem)] = [
            (nil, .unreadablePicture),
            (" \n", .unreadablePicture),
            ("银行\n您的验证码是 482913，请勿告诉他人", .privateCopy),
        ]
        for (text, problem) in cases {
            recognized = text
            let replier = try makeReplier()
            try await settle(replier)
            XCTAssertEqual(replier.step, .stopped(problem))
            XCTAssertNil(replier.screenshot)
        }

        recognized = family
        let replier = try makeReplier()
        replier.ask()
        agreed = false
        for _ in 0..<100 where replier.step == .reading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(replier.step, .stopped(.notAgreed), "withdrawn while it was read")
        agreed = true

        replier.ask()
        replier.close()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(replier.step, .idle)
        XCTAssertEqual(VisionModel.requests.count, 0)
    }
}

/// Answers `vision.invalid` in order and keeps what was sent.
private final class VisionModel: URLProtocol {
    enum Reply { case text(String), error(Int, String), silence }

    nonisolated(unsafe) private static var replies: [Reply] = []
    nonisolated(unsafe) private(set) static var requests: [[String: Any]] = []
    nonisolated(unsafe) private(set) static var sizes: [Int] = []

    static func start(_ replies: [Reply]) {
        self.replies = replies
        requests = []
        sizes = []
        URLProtocol.registerClass(VisionModel.self)
    }

    static func stop() { URLProtocol.unregisterClass(VisionModel.self) }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "vision.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let body = body
        Self.sizes.append(body.count)
        Self.requests.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        let reply = Self.replies.isEmpty ? .error(500, "nothing left") : Self.replies.removeFirst()
        switch reply {
        case .silence: return
        case .text(let text):
            answer(200, ["choices": [["message": ["content": text]]], "content": [["type": "text", "text": text]]])
        case .error(let code, let detail): answer(code, ["error": ["message": detail]])
        }
    }

    private func answer(_ code: Int, _ json: [String: Any]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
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
