import XCTest

/// Acceptance: a command is carried out for what it asks, shown first, and
/// goes in only when the user taps it.
@MainActor
final class VoiceCommandTests: XCTestCase {
    private var inserted: [CommandResult] = []
    private var isSameField = true
    private var isUnchanged = true

    private actor Service {
        private(set) var asked: [String] = []
        private var replies: [String]
        init(_ replies: String...) { self.replies = replies }
        func complete(_ user: String) throws -> String {
            asked.append(user)
            guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
            return replies.removeFirst()
        }
    }

    private func commander(
        _ service: Service, mayAsk: Bool = true, isPrivate: Bool = false,
        read: @escaping (String) -> Result<CommandSource, VoiceCommander.Failure> = { _ in .success(CommandSource()) }
    ) -> VoiceCommander {
        VoiceCommander(
            service: "api.example.com", mayAsk: { mayAsk }, isPrivate: { isPrivate }, read: read,
            isSameField: { [unowned self] in isSameField },
            isUnchanged: { [unowned self] _ in isUnchanged },
            insert: { [unowned self] in inserted.append($0) },
            complete: { try await service.complete($1) }
        )
    }

    private func settle(_ commander: VoiceCommander) async throws {
        for _ in 0..<200 where commander.step == .asking { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func answer(_ reply: String, _ source: CommandSource = CommandSource()) -> CommandRequest.Answer? {
        CommandRequest(instruction: "改一下", source: source).answer(reply)
    }

    // MARK: - What is asked

    func testOnlyWhatThereIsGoesAlong() {
        XCTAssertEqual(CommandRequest(instruction: " 写一条请假消息 \n", source: CommandSource()).user, #"{"instruction":"写一条请假消息"}"#)
        let full = CommandSource(selection: "选中", before: "前文", copied: "姑姑 08:01\n来吗？")
        XCTAssertEqual(
            CommandRequest(instruction: "回复姑姑", source: full).user,
            #"{"before":"前文","copied":"姑姑 08:01\n来吗？","instruction":"回复姑姑","selection":"选中"}"#
        )
        let system = CommandRequest(instruction: "回复姑姑", source: full).system
        XCTAssertTrue(system.contains(Kinship.rule))
        XCTAssertFalse(system.contains("来吗"), "material stays out of the instructions")
    }

    func testTheClipboardIsReadOnlyForCommandsAboutIt() {
        let cases: [(said: String, uses: Bool, needs: Bool)] = [
            ("回复姑姑，我周六到", true, false), ("给她回一下，说好的", true, false), ("Reply to Mom that I'm on my way", true, false),
            ("翻译我复制的内容", true, true), ("Summarize what I copied", true, true), ("clipboard to English", true, true),
            ("写一条请假消息", false, false), ("把这段改短一点", false, false), ("我明天回家", false, false), ("Make it shorter", false, false),
        ]
        for (said, uses, needs) in cases {
            XCTAssertEqual(CommandRequest.usesCopied(said), uses, said)
            XCTAssertEqual(CommandRequest.needsCopied(said), needs, said)
        }
    }

    // MARK: - What comes back

    func testWhereTheResultGoes() {
        XCTAssertEqual(answer(#"{"intent":"write","text":"好的"}"#, CommandSource(before: "你好", canReplaceBefore: true)), .result(CommandResult(text: "好的", placement: .atCursor)))
        XCTAssertEqual(answer(#"{"intent":"edit","text":"短"}"#, CommandSource(selection: "很长", before: "前")), .result(CommandResult(text: "短", placement: .overSelection("很长"))))
        let before = CommandSource(before: "\n很长的话 ", canReplaceBefore: true)
        let placement = CommandPlacement.overBefore(RewriteSource("\n很长的话 ", isSelection: false))
        XCTAssertEqual(answer(#"{"intent":"edit","text":"短"}"#, before), .result(CommandResult(text: "短", placement: placement)))
        XCTAssertEqual(placement.replaced, "很长的话")
        XCTAssertNil(answer(#"{"intent":"edit","text":"短"}"#, CommandSource(before: "只是末尾一段")), "the rest of it would be doubled")
    }

    func testOnlyAUsableAnswerIsShown() {
        XCTAssertEqual(answer(#"{"text":" "}"#), .unclear)
        XCTAssertNil(answer("好的"))
        XCTAssertNil(answer(#"{"intent":"write"}"#))
        let longest = String(repeating: "好", count: 2_000)
        XCTAssertEqual(answer(#"{"text":"\#(longest)"}"#), .result(CommandResult(text: longest, placement: .atCursor)))
        XCTAssertNil(answer(#"{"text":"\#(longest)好"}"#))
    }

    func testNoLineBreakWhereItCouldSend() {
        let reply = #"{"intent":"write","text":"第一行\n第二行"}"#
        guard case .result(let kept)? = answer(reply), case .result(let joined)? = answer(reply, CommandSource(allowsLineBreaks: false)) else { return XCTFail("no result") }
        XCTAssertEqual(kept.text, "第一行\n第二行")
        XCTAssertFalse(joined.text.contains("\n"))
    }

    func testAnElderIsNeverCalledByName() {
        let source = CommandSource(copied: "姑姑王芳 2026/12/25 08:01\n周六来吗？")
        XCTAssertEqual(answer(#"{"intent":"reply","text":"姑姑，我周六到。","elders":["王芳"]}"#, source), .result(CommandResult(text: "姑姑，我周六到。", placement: .atCursor)))
        XCTAssertNil(answer(#"{"intent":"reply","text":"王芳姑姑，我周六到。"}"#, source))
        XCTAssertNil(answer(#"{"intent":"write","text":"李秀英，我到了","elders":["李秀英"]}"#), "named only in what was said")
    }

    // MARK: - Preview, then insert

    func testNothingGoesInBeforeTheTap() async throws {
        let service = Service(#"{"intent":"write","text":"明天晚点到"}"#)
        let commander = commander(service)
        XCTAssertTrue(commander.mayStart())
        commander.run("写一条消息说明天晚点到")
        XCTAssertEqual(commander.step, .asking)
        XCTAssertFalse(commander.accept())
        try await settle(commander)

        let result = CommandResult(text: "明天晚点到", placement: .atCursor)
        XCTAssertEqual(commander.step, .ready(result))
        XCTAssertEqual(commander.instruction, "写一条消息说明天晚点到")
        XCTAssertEqual(inserted, [])
        XCTAssertTrue(commander.accept())
        XCTAssertFalse(commander.accept(), "a second tap adds nothing")
        XCTAssertEqual(inserted, [result])
        XCTAssertEqual(commander.step, .idle)
        let asked = await service.asked
        XCTAssertEqual(asked, [#"{"instruction":"写一条消息说明天晚点到"}"#])
    }

    func testAnotherFieldOrChangedTextDropsTheResult() async throws {
        let reply = #"{"intent":"write","text":"好的"}"#
        let moved = commander(Service(reply))
        moved.run("写好的")
        try await settle(moved)
        moved.fieldChanged()
        XCTAssertEqual(moved.step, .ready(CommandResult(text: "好的", placement: .atCursor)), "still the same field")
        isSameField = false
        moved.fieldChanged()
        XCTAssertEqual(moved.step, .stopped(.fieldChanged))

        isSameField = true
        let edited = commander(Service(reply))
        edited.run("写好的")
        try await settle(edited)
        isUnchanged = false
        XCTAssertFalse(edited.accept())
        XCTAssertEqual(edited.step, .stopped(.fieldChanged))
        XCTAssertEqual(inserted, [])
    }

    func testWhatStopsItBeforeAnythingIsSent() async {
        let service = Service("{}")
        let notAgreed = commander(service, mayAsk: false)
        XCTAssertFalse(notAgreed.mayStart())
        XCTAssertEqual(notAgreed.step, .stopped(.notAgreed))
        let privateField = commander(service, isPrivate: true)
        XCTAssertFalse(privateField.mayStart())
        XCTAssertEqual(privateField.step, .stopped(.privateField))
        let nothingCopied = commander(service) { _ in .failure(.init(problem: .nothingCopied)) }
        nothingCopied.run("翻译我复制的内容")
        XCTAssertEqual(nothingCopied.step, .stopped(.nothingCopied))
        let silent = commander(service)
        silent.run("  ")
        XCTAssertEqual(silent.step, .stopped(.unclear))
        let asked = await service.asked
        XCTAssertEqual(asked, [])
    }

    func testAFailedCommandCanBeTriedAgainWithoutSayingIt() async throws {
        let service = Service("not JSON", #"{"intent":"reply","text":"姑姑，好的"}"#)
        let commander = commander(service) { _ in .success(CommandSource(copied: "来吗？")) }
        commander.run("回复姑姑说好的")
        XCTAssertEqual(commander.copied, "来吗？")
        try await settle(commander)
        XCTAssertEqual(commander.step, .stopped(.failed(.unusableReply)))
        commander.retry()
        try await settle(commander)
        XCTAssertEqual(commander.step, .ready(CommandResult(text: "姑姑，好的", placement: .atCursor)))
        let asked = await service.asked
        XCTAssertEqual(asked, Array(repeating: #"{"copied":"来吗？","instruction":"回复姑姑说好的"}"#, count: 2))
    }

    func testTheResultGoesOnlyWhereItWasMeantTo() {
        XCTAssertTrue(CommandPlacement.atCursor.isStill(selected: "", before: "x"))
        XCTAssertFalse(CommandPlacement.atCursor.isStill(selected: "选中", before: "x"))
        XCTAssertTrue(CommandPlacement.overSelection("选中").isStill(selected: "选中", before: ""))
        XCTAssertFalse(CommandPlacement.overSelection("选中").isStill(selected: "选", before: ""))
        let before = CommandPlacement.overBefore(RewriteSource("前文", isSelection: false))
        XCTAssertTrue(before.isStill(selected: "", before: "前文"))
        XCTAssertFalse(before.isStill(selected: "", before: "前文了"))
    }

    // MARK: - To the app

    func testTheAppIsToldItIsACommand() throws {
        let id = UUID()
        let held = try JSONDecoder().decode(KeyboardCommand.self, from: JSONEncoder().encode(KeyboardCommand(kind: .command, requestID: id)))
        XCTAssertEqual(held.kind, .command)
        XCTAssertEqual(held.requestID, id)
        var start = KeyboardCommand(kind: .start, requestID: id, mode: .quick)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(start), as: UTF8.self).contains("isCommand"), "dictation is sent as before")
        start.isCommand = true
        XCTAssertEqual(try JSONDecoder().decode(KeyboardCommand.self, from: JSONEncoder().encode(start)).isCommand, true)
    }

    // MARK: - Correcting the last sentence

    func testACorrectionIsAboutTheLastSentence() {
        let before = "昨天的会取消了。网络盐池有点高"
        for said in ["把盐池改成延迟", "这句改得客气一点", "上一句说错了，应该是延迟", "把这句改成英文", "Change this sentence to English", "fix the last sentence"] {
            XCTAssertEqual(CommandRequest.correctedSentence(said, in: before), "网络盐池有点高", said)
        }
        for said in ["把会改成聚餐吧，那个昨天的", "全部改得客气一点", "写一句谢谢", "把整段改成英文", "make everything shorter", "回复他说好"] {
            XCTAssertNil(CommandRequest.correctedSentence(said, in: before), said)
        }
        XCTAssertNil(CommandRequest.correctedSentence("把盐池改成延迟", in: "  "))
    }

    func testOnlyTheLastSentenceIsReplaced() {
        // Part of a longer text, which couldn't be changed as a whole.
        let source = CommandSource(before: "昨天的会取消了。网络盐池有点高 ", lastSentence: "网络盐池有点高 ")
        let request = CommandRequest(instruction: "把盐池改成延迟", source: source)
        XCTAssertTrue(request.user.contains(#""last":"网络盐池有点高 ""#))
        guard case .result(let result) = request.answer(#"{"intent":"edit","text":"网络延迟有点高"}"#) else { return XCTFail() }
        XCTAssertEqual(result.placement.replaced, "网络盐池有点高")
        XCTAssertTrue(result.placement.isStill(selected: "", before: source.before))
        XCTAssertFalse(result.placement.isStill(selected: "", before: source.before + "吗"))
        XCTAssertFalse(CommandRequest(instruction: "写一句", source: CommandSource(before: "好")).system.contains("\"last\""))
    }
}
