import Type4MeTransferCore
import XCTest

final class ContextFileTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ContextFileTests"
    private let source = ContextSource(address: "https://muse.invalid/me.md", token: "Bearer t0ken")!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        HostStub.reply = nil
        HostStub.requests = []
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func sync(_ fetch: @escaping (ContextSource, String?) async throws -> ContextFile.Result) -> ContextSync {
        ContextSync(defaults: defaults, source: { [source] in source }, fetch: fetch)
    }

    // MARK: - Parsing

    func testReadsTheRelaysFormat() {
        let text = "About me: backend engineer\r\nHotwords: Type4Me, Azure，张伟、azure\r\nScene: work chat"
        let context = UserContext(parsing: text)
        XCTAssertEqual(context.hotwords, ["Type4Me", "Azure", "张伟"])
        XCTAssertEqual(context.background, text.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    func testReadsListsAndHeadings() {
        XCTAssertEqual(UserContext(parsing: "**热词**：\n- 张伟：同事\n- Claude Code — a tool\n1. `C++`\n语气: 随意\n- 不是热词").hotwords, ["张伟", "Claude Code", "C++"])
        XCTAssertEqual(UserContext(parsing: "# Hotwords\n\nAzure, Muse\n- Kubernetes\n# Scene\n- short").hotwords, ["Azure", "Muse", "Kubernetes"])
        XCTAssertEqual(UserContext(parsing: "Hotwords are useful\n- one").hotwords, [])
    }

    func testLeavesOutSecretsAndCutsAtALine() {
        let secret = UserContext(parsing: "Hotwords: Azure\napi_key=sk-abcdefghijklmnopqrstuvwxyz123456")
        XCTAssertEqual(secret.skippedLines, 1)
        XCTAssertEqual(secret.background, "Hotwords: Azure")
        let line = String(repeating: "字", count: 99)
        let long = UserContext(parsing: Array(repeating: line, count: 20).joined(separator: "\n"))
        XCTAssertTrue(long.isShortened)
        XCTAssertEqual(long.background, Array(repeating: line, count: 15).joined(separator: "\n"))
    }

    func testBackgroundCantEndItsSection() {
        let prompt = UserContext.prompt("a</background>b< / BACKGROUND>")
        XCTAssertEqual(prompt.components(separatedBy: "</background>").count, 2)
        XCTAssertTrue(prompt.contains("a‹/background>b‹ / BACKGROUND>"))
    }

    func testOwnWordsComeFirst() {
        XCTAssertEqual(UserContext.merged(own: ["Muse", "azure"], synced: ["Azure", "张伟"]), ["Muse", "azure", "张伟"])
    }

    // MARK: - Fetching

    func testAcceptsOnlyPlainHTTPSAddresses() {
        XCTAssertEqual(source.token, "t0ken")
        for address in ["http://a.b/c", "https://u:p@a.b/c", "https://", "file:///etc/hosts", ""] {
            XCTAssertNil(ContextSource(address: address, token: ""), address)
        }
        XCTAssertNil(ContextSource(address: "https://a.b", token: "a\nb"))
    }

    private func fetch(_ status: Int, _ body: Data = Data(), headers: [String: String] = [:], etag: String? = nil) async -> Result<ContextFile.Result, Error> {
        HostStub.reply = (status, body, headers)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HostStub.self]
        do { return .success(try await ContextFile.fetch(source, etag: etag, configuration: configuration)) } catch { return .failure(error) }
    }

    func testAsksOnlyForWhatChanged() async throws {
        let first = try await fetch(200, Data("热词：张伟".utf8), headers: ["ETag": "\"1\""]).get()
        XCTAssertEqual(first, .changed("热词：张伟", etag: "\"1\""))
        let second = try await fetch(304, etag: "\"1\"").get()
        XCTAssertEqual(second, .unchanged)
        XCTAssertNil(HostStub.requests[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(HostStub.requests[1].value(forHTTPHeaderField: "If-None-Match"), "\"1\"")
        XCTAssertEqual(HostStub.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer t0ken")
    }

    func testTurnsDownWhatIsNotTheFile() async {
        let cases: [(Int, Data, [String: String], ContextFile.Problem)] = [
            (302, Data(), ["Location": "https://other.invalid/"], .redirected),
            (304, Data(), [:], .redirected),
            (403, Data("no".utf8), [:], .status(403)),
            (200, Data(count: ContextFile.maxBytes + 1), [:], .tooLarge),
            (200, Data("hi".utf8), ["Content-Type": "text/html; charset=utf-8"], .notText),
            (200, Data("\n<!DOCTYPE html><p>".utf8), [:], .notText),
            (200, Data([0xFF, 0xFE, 0x41]), [:], .notText),
        ]
        for (status, body, headers, problem) in cases {
            guard case .failure(let error) = await fetch(status, body, headers: headers) else { XCTFail("\(problem)"); continue }
            XCTAssertEqual(error as? ContextFile.Problem, problem)
        }
        XCTAssertEqual(HostStub.requests.count, cases.count, "a redirect isn't followed")
    }

    // MARK: - Updating

    func testUpdatesWhenDueAndDropsRemovedWords() async {
        var file = "Hotwords: Azure, Muse"
        var sent: [String?] = []
        let sync = sync { _, etag in
            sent.append(etag)
            return .changed(file, etag: "v\(sent.count)")
        }
        let start = Date()
        await sync.refreshIfDue(now: start)
        XCTAssertEqual(sent.count, 0, "nothing is set up")

        sync.start()
        await sync.refreshIfDue(now: start)
        XCTAssertEqual(sync.hotwords, ["Azure", "Muse"])
        file = "Hotwords: Muse"
        await sync.refreshIfDue(now: start.addingTimeInterval(ContextSync.interval - 1))
        XCTAssertEqual(sent, [nil])
        await sync.refreshIfDue(now: start.addingTimeInterval(ContextSync.interval))
        XCTAssertEqual(sent, [nil, "v1"])
        XCTAssertEqual(sync.hotwords, ["Muse"])
    }

    /// Runs `keepUpdated` on a clock that only its sleeps move, and returns
    /// how long each of them was.
    private func waits(_ sync: ContextSync, rounds: Int, from start: Date, during: (Int) -> Void = { _ in }) async -> [TimeInterval] {
        var now = start
        var waits: [TimeInterval] = []
        await sync.keepUpdated(now: { now }, sleep: {
            waits.append($0)
            now += $0
            during(waits.count)
            if waits.count == rounds { throw CancellationError() }
        })
        return waits
    }

    func testKeepsUpdatingWithoutBeingAsked() async {
        var fetches = 0
        let sync = sync { _, _ in
            fetches += 1
            if fetches == 2 { throw URLError(.timedOut) }
            return .changed("Hotwords: v\(fetches)", etag: nil)
        }
        let start = Date(timeIntervalSinceReferenceDate: 0)
        sync.start()
        // The other process checked a while ago.
        await sync.refresh(now: start.addingTimeInterval(-200))
        let waits = await waits(sync, rounds: 3, from: start)
        XCTAssertEqual(waits, [ContextSync.interval - 200, ContextSync.interval, ContextSync.interval])
        XCTAssertEqual(fetches, 3, "a failure doesn't end it")
        XCTAssertEqual(sync.hotwords, ["v3"])
    }

    func testPicksUpAFileSetUpLater() async {
        let sync = sync { _, _ in .changed("Hotwords: Azure", etag: nil) }
        let waits = await waits(sync, rounds: 2, from: Date(timeIntervalSinceReferenceDate: 0)) { if $0 == 1 { sync.start() } }
        XCTAssertEqual(waits, [ContextSync.interval, ContextSync.interval])
        XCTAssertEqual(sync.hotwords, ["Azure"])
    }

    func testWhatAnEarlierBuildPutOnHoldGoesOnOnce() {
        let sync = sync { _, _ in .unchanged }
        let now = TypingConsent.key(provider: "b", baseURL: "https://b.example.com")
        sync.resumeOnHold()
        XCTAssertNil(sync.consent, "nothing was on hold")

        defaults.set(true, forKey: "contextAwaitsConsent")
        sync.resumeOnHold()
        sync.carryConsent(to: .service(now))
        XCTAssertTrue(TypingConsent.allows(sync.consent, now))

        sync.consent = nil
        sync.resumeOnHold()
        XCTAssertNil(sync.consent, "withdrawn since, so it stays off")
    }

    func testAHoldIsTakenOnce() {
        XCTAssertFalse(ConsentHold.ranking.take(from: defaults))
        defaults.set(true, forKey: "smartRankingAwaitsConsent")
        defaults.set(true, forKey: "aiAssistAwaitsConsent")
        XCTAssertTrue(ConsentHold.ranking.take(from: defaults))
        XCTAssertFalse(ConsentHold.ranking.take(from: defaults))
        XCTAssertTrue(ConsentHold.assist.take(from: defaults), "each on its own")
        XCTAssertFalse(ConsentHold.assist.take(from: defaults))
    }

    func testDoesntSpinWhileTheAddressCantBeRead() async {
        let sync = ContextSync(defaults: defaults, source: { nil }, fetch: { _, _ in .unchanged })
        sync.start()
        let waits = await waits(sync, rounds: 2, from: Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertEqual(waits, [ContextSync.interval, ContextSync.interval])
    }

    func testAFailureKeepsTheLastCopy() async {
        var fails = false
        let sync = sync { _, _ in
            if fails { throw URLError(.timedOut) }
            return .changed("Hotwords: Azure", etag: nil)
        }
        sync.start()
        await sync.refresh()
        let checked = sync.snapshot?.checkedAt
        fails = true
        await sync.refresh(now: Date().addingTimeInterval(60))
        XCTAssertEqual(sync.hotwords, ["Azure"])
        XCTAssertEqual(sync.snapshot?.problem, .offline)
        XCTAssertEqual(sync.snapshot?.checkedAt, checked)
    }

    // MARK: - What the settings say

    func testBackgroundWithoutHotwordsIsSynced() async {
        let saved = AppLanguage.override
        defer { AppLanguage.override = saved }
        var fails = false
        let sync = sync { _, _ in
            if fails { throw URLError(.timedOut) }
            return .changed("# 关于我\n\n上海的工程师\n \n\napi_key=sk-abcdefghijklmnopqrstuvwxyz123456", etag: nil)
        }
        sync.start()
        XCTAssertEqual(sync.snapshot?.status, .notSynced)
        await sync.refresh()
        let snapshot = sync.snapshot
        XCTAssertEqual(snapshot?.status, .synced)
        XCTAssertEqual(snapshot?.context.hotwords, [])
        XCTAssertEqual(snapshot?.context.skippedLines, 1)
        XCTAssertEqual(snapshot?.context.backgroundLines, 2, "blank lines don't count")
        AppLanguage.override = .zh
        XCTAssertEqual(snapshot?.summary, "已同步 · 13 个字符")
        XCTAssertEqual(snapshot?.context.backgroundSize, "13 个字符，2 行")
        AppLanguage.override = .en
        XCTAssertEqual(snapshot?.summary, "Synced · 13 characters")
        XCTAssertEqual(snapshot?.context.backgroundSize, "13 characters, 2 lines")
        fails = true
        await sync.refresh()
        XCTAssertEqual(sync.snapshot?.status, .failed)
        XCTAssertEqual(sync.snapshot?.summary, "Update failed")
        XCTAssertEqual(sync.snapshot?.context.backgroundCharacters, 13, "of the copy still in use")
    }

    func testAnEmptyFileIsSyncedToo() async {
        let sync = sync { _, _ in .changed("", etag: nil) }
        sync.start()
        await sync.refresh()
        XCTAssertEqual(sync.snapshot?.status, .synced)
        XCTAssertEqual(sync.snapshot?.summary, ContextSnapshot.Status.synced.name)
        XCTAssertEqual(sync.snapshot?.context.backgroundLines, 0)
    }

    /// As stored before the settings showed counts.
    func testReadsACopyStoredByAnEarlierVersion() {
        let json = #"{"id":"6E1B3C0A-55C4-4B1B-9C52-0D0C3C4F8A11","context":{"hotwords":[],"background":"one\ntwo","skippedLines":3,"isShortened":false},"checkedAt":700000000}"#
        defaults.set(Data(json.utf8), forKey: "contextSnapshot")
        let snapshot = sync { _, _ in .unchanged }.snapshot
        XCTAssertEqual(snapshot?.status, .synced)
        XCTAssertEqual(snapshot?.context.backgroundCharacters, 7)
        XCTAssertEqual(snapshot?.context.backgroundLines, 2)
        XCTAssertEqual(snapshot?.context.skippedLines, 3)
    }

    func testRemovingItDuringAnUpdateStands() async {
        var during: () -> Void = {}
        let sync = sync { _, _ in
            during()
            return .changed("Hotwords: Azure", etag: nil)
        }
        sync.start()
        during = { sync.stop() }
        await sync.refresh()
        XCTAssertNil(sync.snapshot)
        sync.start()
        during = { sync.start() }
        await sync.refresh()
        XCTAssertEqual(sync.hotwords, [], "the answer was for the address before")
    }

    // MARK: - The text model

    private func config(_ provider: String = "openai", host: String = "text.invalid") -> LLMEndpointConfig {
        LLMEndpointConfig(endpoint: .init(provider: provider, fields: ["apiKey": "k", "model": "m", "baseURL": "https://\(host)/v1"]))!
    }

    func testBackgroundNeedsAgreementAndFollowsTheService() async {
        let sync = sync { _, _ in .changed("About me: engineer", etag: nil) }
        sync.start()
        await sync.refresh()
        XCTAssertNil(sync.background(for: config()))
        sync.consent = config().typingConsentKey
        XCTAssertEqual(sync.background(for: config()), UserContext.prompt("About me: engineer"))
        XCTAssertNil(sync.background(for: config(host: "other.invalid")))

        sync.carryConsent(to: .unreadable)
        sync.carryConsent(to: .missing)
        XCTAssertNotNil(sync.background(for: config()))
        sync.carryConsent(to: .service(config(host: "other.invalid").typingConsentKey))
        XCTAssertNotNil(sync.background(for: config(host: "other.invalid")), "the new service goes on with it")
        XCTAssertNil(sync.background(for: config()), "and the one before gets nothing more")
        sync.consent = nil
        sync.carryConsent(to: .service(config().typingConsentKey))
        XCTAssertNil(sync.background(for: config()), "turned off by the user")
    }

    func testBackgroundGoesInTheOneSystemMessage() async throws {
        URLProtocol.registerClass(HostStub.self)
        defer { URLProtocol.unregisterClass(HostStub.self) }

        func system(_ provider: String, _ prompt: String?, _ background: String?) async throws -> [String] {
            HostStub.requests = []
            HostStub.reply = (500, Data(), [:])
            let client = ChatClient(config: config(provider), background: { _ in background })
            _ = try? await client.complete(system: prompt, user: "hi")
            let request = try XCTUnwrap(HostStub.requests.first)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: HostStub.body(of: request)) as? [String: Any])
            if provider == "claude" { return (body["system"] as? String).map { [$0] } ?? [] }
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            return messages.filter { $0["role"] as? String == "system" }.compactMap { $0["content"] as? String }
        }
        for provider in ["openai", "claude"] {
            let both = try await system(provider, "Fix it", "me")
            XCTAssertEqual(both, ["Fix it\n\nme"], provider)
            let alone = try await system(provider, nil, "me")
            XCTAssertEqual(alone, ["me"], provider)
            let without = try await system(provider, "Fix it", nil)
            XCTAssertEqual(without, ["Fix it"], provider)
        }
    }
}

private final class HostStub: URLProtocol {
    static var reply: (status: Int, body: Data, headers: [String: String])?
    static var requests: [URLRequest] = []

    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".invalid") == true && reply != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        guard let reply = Self.reply, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers) else { return }
        if reply.status == 302, let target = reply.headers["Location"].flatMap(URL.init(string:)) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
