import XCTest

/// Looking over what was typed: when, what is done by itself, and that
/// nothing newer is ever overwritten.
@MainActor
final class ProofreadingTests: XCTestCase {
    private var text = ""
    private var id = UUID()
    private var isReadable = true
    private var isBusy = false
    private var agreed = true
    private var mode = ProofreadingMode.assist
    private var alone: Set<String> = []
    private var replaced: [String] = []
    private var learned: [String] = []
    private var memory = ProofreadingMemory()
    /// Apps show the keyboard only the last part of a long text.
    private var window = 10_000

    private actor Service {
        private(set) var asked: [String] = []
        private let edits: @Sendable (String) -> String
        private let delay: Duration
        private let staleBy: Int
        init(delay: Duration = .zero, staleBy: Int = 0, _ edits: @escaping @Sendable (String) -> String = { _ in "" }) {
            (self.delay, self.staleBy, self.edits) = (delay, staleBy, edits)
        }
        func complete(_ user: String) async throws -> String {
            let fields = try JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
            let text = fields?["text"] as? String ?? "", revision = fields?["revision"] as? Int ?? 0
            asked.append(text)
            try await Task.sleep(for: delay)
            return #"{"revision":\#(revision - staleBy),"edits":[\#(edits(text))]}"#
        }
    }

    private nonisolated static func edit(_ original: String, _ replacement: String, _ type: String = "homophone", _ action: String = "auto") -> String {
        #"{"original":"\#(original)","replacement":"\#(replacement)","type":"\#(type)","action":"\#(action)"}"#
    }

    /// 盐池 is always wrong, whatever is around it.
    private nonisolated static func latency(_ text: String) -> String {
        text.contains("盐池") ? edit("盐池", "延迟") : ""
    }

    private static let words: Set<String> = ["please", "send", "report", "the", "tomorrow", "weird", "receive", "because", "will", "check", "it", "we", "need"]

    private func make(_ service: Service) -> Proofreader {
        let timing = Proofreader.Timing(pause: .milliseconds(40), mark: .milliseconds(10), settle: .milliseconds(10), busy: .milliseconds(20), done: .milliseconds(600), timeout: .seconds(5))
        let proofreader = Proofreader(
            service: "api.example.com", timing: timing, memory: memory,
            mode: { [unowned self] in mode },
            read: { [unowned self] in isReadable ? .success(.init(id: id, before: String(text.suffix(window)))) : .failure(.init(problem: .privateText)) },
            isBusy: { [unowned self] in isBusy },
            mayAsk: { [unowned self] in agreed },
            isSensitive: { $0.contains("sk-secret") },
            isWord: { Self.words.contains($0.lowercased()) },
            isKnownName: { $0 == "OpenAI" },
            leavesAlone: { [unowned self] in alone.contains($0) },
            replace: { [unowned self] old, new in
                XCTAssertTrue(text.hasSuffix(old), "only what is there is taken out")
                text = text.dropLast(old.count) + new
                replaced.append(new)
            },
            learn: { [unowned self] in learned.append($0.original) },
            complete: { _, user in try await service.complete(user) }
        )
        proofreader.fieldChanged()
        return proofreader
    }

    private func type(_ new: String, _ proofreader: Proofreader) {
        text += new
        proofreader.typed(new)
        proofreader.fieldChanged()
    }

    private func wait(_ message: String = "", line: UInt = #line, until condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never happened \(message)", line: line)
    }

    private func pause(_ milliseconds: Int = 120) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    // MARK: - When it looks, and what it says

    func testAPauseBringsASuggestionThatChangesNothing() async throws {
        let service = Service(Self.latency)
        let proofreader = make(service)
        type("网络", proofreader)
        type("盐池很高", proofreader)
        try await wait { proofreader.isInBar }
        XCTAssertEqual(proofreader.edits.map(\.replacement), ["延迟"])
        XCTAssertEqual(proofreader.edits.map(\.action), [.suggest], "Chinese is never changed by itself, whatever the model says")
        XCTAssertEqual(text, "网络盐池很高")
        let asked = await service.asked
        XCTAssertEqual(asked, ["网络盐池很高"], "once, not for every key")
        proofreader.accept(proofreader.edits[0])
        XCTAssertEqual(text, "网络延迟很高")
        XCTAssertEqual(proofreader.done?.count, 1)
        proofreader.fieldChanged()
        try await pause()
        proofreader.undo()
        XCTAssertEqual(text, "网络盐池很高")
    }

    func testNothingFoundSaysNothing() async throws {
        let service = Service()
        let proofreader = make(service)
        type("网络很好。", proofreader)
        try await wait { await service.asked.count == 1 }
        try await pause()
        XCTAssertFalse(proofreader.isInBar)
        XCTAssertNil(proofreader.manual)
    }

    func testTextThatWasThereIsNotLookedAt() async throws {
        text = "以前写的盐池。"
        let service = Service(Self.latency)
        let proofreader = make(service)
        try await pause()
        type("今天很好", proofreader)
        try await wait { await service.asked.count == 1 }
        let asked = await service.asked
        XCTAssertEqual(asked, ["今天很好"])
    }

    func testDictationIsLookedAtAsAWhole() async throws {
        let service = Service(Self.latency)
        let proofreader = make(service)
        text = "网络盐池很高。我们看一下。"
        proofreader.dictated(text)
        try await wait { proofreader.isInBar }
        let asked = await service.asked
        XCTAssertEqual(asked, [text], "not only the last sentence")
    }

    func testComposingAndPanelsComeFirst() async throws {
        let service = Service(Self.latency)
        let proofreader = make(service)
        isBusy = true
        type("网络盐池", proofreader)
        try await pause()
        var asked = await service.asked
        XCTAssertTrue(asked.isEmpty)
        isBusy = false
        try await wait { proofreader.isInBar }
        asked = await service.asked
        XCTAssertEqual(asked.count, 1)
    }

    // MARK: - Nothing newer is overwritten

    func testTypingOnPutsTheBarAwayButKeepsWhatWasFound() async throws {
        let proofreader = make(Service(Self.latency))
        type("网络盐池很高。", proofreader)
        try await wait { proofreader.isInBar }
        type("明", proofreader)
        XCTAssertFalse(proofreader.isInBar)
        XCTAssertEqual(proofreader.edits.count, 1, "still a number on the button")
        type("天见", proofreader)
        try await pause()
        XCTAssertFalse(proofreader.isInBar, "nothing new was found")
        proofreader.accept(proofreader.edits[0])
        XCTAssertEqual(text, "网络延迟很高。明天见")
    }

    func testAnAnswerThatComesWhileTypingOnStillFits() async throws {
        let service = Service(delay: .milliseconds(80), Self.latency)
        let proofreader = make(service)
        type("网络盐池很高。", proofreader)
        try await wait { await service.asked.count == 1 }
        for character in "我们明天再看" {
            type(String(character), proofreader)
            try await Task.sleep(for: .milliseconds(20))
        }
        try await wait { proofreader.edits.count == 1 }
        proofreader.accept(proofreader.edits[0])
        try await wait { self.text == "网络延迟很高。我们明天再看" }
    }

    func testAnAnswerForTextThatChangedIsDropped() async throws {
        let service = Service(delay: .milliseconds(80), Self.latency)
        let proofreader = make(service)
        type("网络盐池", proofreader)
        try await wait { await service.asked.count == 1 }
        text = "网络延时"
        proofreader.typed("")
        try await pause(250)
        XCTAssertTrue(proofreader.edits.isEmpty)
        XCTAssertEqual(text, "网络延时")
    }

    func testAnAnswerWithAnotherRevisionIsDropped() async throws {
        let service = Service(staleBy: 1, Self.latency)
        let proofreader = make(service)
        type("网络盐池", proofreader)
        try await wait { await service.asked.count == 1 }
        try await pause()
        XCTAssertTrue(proofreader.edits.isEmpty)
    }

    func testAMovedCursorOrAnotherFieldEndsIt() async throws {
        for change in 0..<4 {
            text = ""
            let proofreader = make(Service(Self.latency))
            type("网络盐池很高", proofreader)
            try await wait { proofreader.isInBar }
            let edit = proofreader.edits[0]
            switch change {
            case 0: text = "网络盐池"
            case 1: id = UUID()
            case 2: proofreader.cursorMoved()
            default: isReadable = false
            }
            let before = text
            // Even before the field says so.
            proofreader.accept(edit)
            proofreader.fieldChanged()
            XCTAssertFalse(proofreader.isInBar, "\(change)")
            XCTAssertTrue(proofreader.edits.isEmpty, "\(change)")
            XCTAssertEqual(text, before)
            isReadable = true
        }
    }

    func testAShiftedWindowKeepsThePlace() async throws {
        window = 60
        text = "前面还有一大段早就写好的文字用来把窗口填满，一二三四五六七八九十甲乙丙丁戊己庚辛。"
        let proofreader = make(Service(Self.latency))
        type("网络盐池很高。", proofreader)
        try await wait { proofreader.isInBar }
        type("再打一些字让开头移出去", proofreader)
        XCTAssertGreaterThan(text.count, window - 5)
        type("，再多打几个字", proofreader)
        try await pause()
        XCTAssertGreaterThan(text.count, window)
        let edit = try XCTUnwrap(proofreader.edits.first)
        proofreader.accept(edit)
        XCTAssertTrue(text.hasSuffix("网络延迟很高。再打一些字让开头移出去，再多打几个字"), text)
    }

    func testUndoAfterTypingOnKeepsWhatIsNew() async throws {
        let proofreader = make(Service(Self.latency))
        type("网络盐池很高。", proofreader)
        try await wait { proofreader.isInBar }
        proofreader.accept(proofreader.edits[0])
        type("明天见", proofreader)
        try await wait { proofreader.done != nil }
        proofreader.undo()
        try await wait { self.text == "网络盐池很高。明天见" }
    }

    // MARK: - Several, and not again

    func testFixAllLeavesNumbersAndNamesToTheUser() async throws {
        let proofreader = make(Service { _ in
            [Self.edit("盐池", "延迟"), Self.edit("五十块", "五千块", "homophone"), Self.edit("王力", "王丽", "name")].joined(separator: ",")
        })
        type("盐池有点高，给了五十块，王力知道", proofreader)
        try await wait { proofreader.edits.count == 3 }
        XCTAssertEqual(proofreader.edits.map(\.action), [.suggest, .confirm, .confirm])
        proofreader.fixAll()
        XCTAssertEqual(text, "延迟有点高，给了五十块，王力知道")
        XCTAssertEqual(proofreader.edits.map(\.original), ["五十块", "王力"])
        try await pause()
        proofreader.accept(proofreader.edits[1])
        XCTAssertEqual(text, "延迟有点高，给了五十块，王丽知道")
    }

    func testWhatWasIgnoredIsNotOfferedAgain() async throws {
        let service = Service { text in
            [("盐池", "延迟"), ("在见", "再见")].filter { text.contains($0.0) }.map { Self.edit($0.0, $0.1) }.joined(separator: ",")
        }
        let proofreader = make(service)
        type("网络盐池，在见", proofreader)
        try await wait { proofreader.edits.count == 2 }
        proofreader.dismiss(proofreader.edits[1])
        proofreader.accept(proofreader.edits[0])
        XCTAssertEqual(text, "网络延迟，在见")
        try await pause()
        type("了吗", proofreader)
        try await wait { await service.asked.count >= 2 }
        try await pause()
        XCTAssertTrue(proofreader.edits.isEmpty, "\(proofreader.edits)")
        type("。", proofreader)
        try await pause()
        type("这次在见", proofreader)
        try await wait("in another place") { proofreader.edits.count == 1 }
    }

    // MARK: - English on this phone

    func testAMisspelledWordIsFixedWithoutAskingAnyone() async throws {
        agreed = false
        let service = Service()
        let proofreader = make(service)
        type("please recieve the report", proofreader)
        try await wait { self.text == "please receive the report" }
        XCTAssertEqual(proofreader.done?.isAutomatic, true)
        let asked = await service.asked
        XCTAssertTrue(asked.isEmpty)
        try await pause()
        proofreader.undo()
        XCTAssertEqual(text, "please recieve the report")
        type(" because", proofreader)
        try await pause()
        XCTAssertEqual(text, "please recieve the report because", "not fixed again")
    }

    func testAWellKnownMisspellingIsFoundHoweverShort() {
        func found(_ text: String, isWord: @escaping (String) -> Bool = { _ in true }) -> [String] {
            LocalProofreader(isWord: isWord).findings(in: Array(text), isFinished: true).map(\.replacement)
        }
        XCTAssertEqual(found("我看了 teh report，记得 recieve 一下"), ["the", "receive"])
        XCTAssertEqual(found("teh adress wich I recieved", isWord: { _ in false }), ["the", "address", "which", "received"], "many of them are still English")
        XCTAssertEqual(found("open `teh` or teh.com"), [])
    }

    func testAWordStillBeingTypedIsLeft() async throws {
        agreed = false
        let proofreader = make(Service())
        type("please recieve", proofreader)
        try await pause()
        XCTAssertEqual(text, "please recieve")
        type(".", proofreader)
        try await wait { self.text == "please receive." }
    }

    func testWordsKeptOnPurposeCodeAndLinksAreLeft() async throws {
        agreed = false
        alone = ["recieve"]
        let proofreader = make(Service())
        let kept = "please recieve the report `beacuse` at x.com/tommorow @beacuse "
        type(kept, proofreader)
        try await pause()
        XCTAssertEqual(text, kept)
        XCTAssertTrue(proofreader.edits.isEmpty)
    }

    // MARK: - Settings and privacy

    func testManualWaitsToBeAsked() async throws {
        mode = .manual
        let service = Service(Self.latency)
        let proofreader = make(service)
        type("第一句。网络盐池", proofreader)
        try await pause()
        var asked = await service.asked
        XCTAssertTrue(asked.isEmpty)
        proofreader.open()
        XCTAssertEqual(proofreader.manual, .choosing("网络盐池"))
        proofreader.choose(.all)
        XCTAssertEqual(proofreader.manual, .choosing("第一句。网络盐池"))
        asked = await service.asked
        XCTAssertTrue(asked.isEmpty, "showing it sends nothing")
        proofreader.ask()
        try await wait { proofreader.edits.count == 1 }
        XCTAssertNil(proofreader.manual)
        XCTAssertEqual(text, "第一句。网络盐池")
        proofreader.accept(proofreader.edits[0])
        XCTAssertEqual(text, "第一句。网络延迟")
    }

    func testAManualCheckSaysWhenThereIsNothing() async throws {
        let proofreader = make(Service())
        text = "今天很好"
        proofreader.fieldChanged()
        proofreader.open()
        proofreader.ask()
        XCTAssertEqual(proofreader.manual, .asking)
        try await wait { proofreader.manual == .clean }
    }

    func testNothingPrivateOrUnagreedIsSent() async throws {
        let service = Service(Self.latency)
        let proofreader = make(service)
        isReadable = false
        type("网络盐池", proofreader)
        try await pause()
        isReadable = true
        type("，密钥 sk-secret", proofreader)
        try await pause()
        proofreader.open()
        XCTAssertEqual(proofreader.manual, .stopped(.privateText))
        proofreader.closePanel()
        agreed = false
        text = ""
        proofreader.fieldChanged()
        type("网络盐池", proofreader)
        try await pause()
        proofreader.open()
        proofreader.ask()
        XCTAssertEqual(proofreader.manual, .stopped(.notAgreed))
        let asked = await service.asked
        XCTAssertTrue(asked.isEmpty)
    }

    // MARK: - Reading the answer

    private func findings(_ edits: String, in text: String) -> [ProofreadingFinding]? {
        ProofreadingRequest(revision: 7, text: text).findings(#"{"revision":7,"edits":[\#(edits)]}"#)
    }

    func testAnEditThatCouldBeInTwoPlacesIsDropped() {
        let text = "盐池很高，去盐池玩，网路很慢"
        XCTAssertEqual(findings(Self.edit("盐池", "延迟") + "," + Self.edit("网路", "网络"), in: text)?.map(\.original), ["网路"])
        XCTAssertEqual(findings(Self.edit("盐池很高", "延迟很高"), in: text)?.map(\.start), [0])
        let both = [Self.edit("盐池", "延迟"), Self.edit("盐池", "延迟")].joined(separator: ",")
        XCTAssertEqual(findings(both, in: text)?.map(\.start), [0, 6], "named as often as it is there")
        XCTAssertEqual(findings(Self.edit("teh", "the", "spelling"), in: "tehran is teh city")?.map(\.start), [10], "whole words")
    }

    func testOnlySmallEditsOfWhatWasSentAreUsed() {
        let request = ProofreadingRequest(revision: 7, text: "我们明天去公司开会讨论这个方案的盐池问题")
        for reply in ["ok", "[]", #"{"edits":[]}"#, #"{"revision":6,"edits":[]}"#] { XCTAssertNil(request.findings(reply), reply) }
        XCTAssertEqual(request.findings(#"{"revision":7,"edits":[{"original":1},\#(Self.edit("盐池", "延迟"))]}"#)?.count, 1, "one that can't be read")
        for bad in [Self.edit("延迟", "盐池"), Self.edit("盐池", "盐池"), Self.edit("盐池", "延迟", "tone"), Self.edit("盐池", #"延\n迟"#), Self.edit("盐池", String(repeating: "长", count: 30)),
                    Self.edit("我们明天去公司开会讨论这个方案", "明日赴公司共商此方案")] {
            XCTAssertEqual(request.findings(#"{"revision":7,"edits":[\#(bad)]}"#), [], bad)
        }
        XCTAssertEqual(findings(Self.edit("exampel", "example", "spelling"), in: "see https://exampel.com/a now"), [])
    }

    // MARK: - What may be done by itself

    private func action(_ original: String, _ replacement: String, _ kind: ProofreadingKind, _ mode: ProofreadingMode = .assist, _ record: ProofreadingRecord = .init(), advice: ProofreadingAction = .auto) -> ProofreadingAction? {
        ProofreadingPolicy(mode: mode, record: record, isWord: { Self.words.contains($0.lowercased()) }, isKnownName: { $0 == "OpenAI" })
            .action(for: .init(start: 0, original: original, replacement: replacement, kind: kind, advice: advice))
    }

    func testPolicy() {
        XCTAssertEqual(action("recieve", "receive", .spelling), .auto)
        XCTAssertEqual(action("recieve", "receive", .spelling, advice: .suggest), .suggest, "the model may be more careful")
        XCTAssertEqual(action("recieve", "receive", .spelling, .manual), .suggest)
        XCTAssertEqual(action("weird", "need", .spelling), .suggest, "a word of its own")
        XCTAssertEqual(action("报高", "报告", .spelling), .suggest, "only English")
        XCTAssertEqual(action("openai", "OpenAI", .properNoun), .suggest, "names are only suggested")
        XCTAssertEqual(action("i", "I", .capitalization), .auto)
        XCTAssertEqual(action("Open AI", "OpenAI", .spacing), nil)
        XCTAssertEqual(action("欧喷AI", "OpenAI", .properNoun), .suggest, "also in the user's vocabulary")
        XCTAssertEqual(action("欧喷AI", "Anthropic", .properNoun), .suggest)
        for kind in [ProofreadingKind.homophone, .contextual, .duplicate, .grammar] { XCTAssertEqual(action("盐池", "延迟", kind), .suggest) }
        for kind in [ProofreadingKind.number, .money, .name, .address] { XCTAssertEqual(action("盐池", "延迟", kind, .aggressive), .confirm) }
        XCTAssertEqual(action("50元", "500元", .homophone), .confirm, "whatever the model calls it")
        XCTAssertEqual(action("我去", "我不去", .grammar), .confirm)
        XCTAssertEqual(action("can", "can't", .grammar), .confirm)
        for (old, new) in [("12天", "21天"), ("1.5倍", "15倍"), ("5kg", "5g"), ("三公里", "三公斤"), ("不买A买B", "买A不买B"), ("don't go", "won't go")] {
            XCTAssertEqual(action(old, new, .grammar), .confirm, "\(old) → \(new)")
        }
        XCTAssertEqual(action("一只在", "一直在", .homophone), .suggest, "no number")
        XCTAssertEqual(ProofreadingPolicy(mode: .assist).action(for: .init(start: 1, original: "公里", replacement: "公斤", kind: .homophone), before: "跑5"), .confirm, "the unit of a number before it")
        XCTAssertNil(action("很好", "非常好", .style))
        XCTAssertEqual(action("很好", "挺好", .style, .aggressive), .suggest)
    }

    func testTheUsersChoicesDecideHowMuchIsAutomatic() {
        var record = ProofreadingRecord()
        XCTAssertEqual(action("盐池", "延迟", .homophone, .aggressive, record), .suggest)
        for _ in 0..<3 { record.note(.homophone, kept: true) }
        XCTAssertEqual(action("盐池", "延迟", .homophone, .aggressive, record), .auto)
        XCTAssertEqual(action("盐池", "延迟", .homophone, .assist, record), .suggest)
        for _ in 0..<4 { record.note(.spelling, kept: true) }
        for _ in 0..<3 { record.takeBack(.spelling) }
        XCTAssertEqual(action("recieve", "receive", .spelling, .assist, record), .suggest, "undone too often")
    }

    /// A fix types everything after it anew, as plain text.
    func testWhatAFixWouldBreakIsOnlyShown() async throws {
        for (rest, obstacle) in [("，@王力 看一下", Proofreader.Obstacle.formatting), ("\u{FFFC}看", .formatting), ("\n第二行", .formatting), (String(repeating: "很", count: 401), .tooFar)] {
            text = ""
            let proofreader = make(Service { text in [Self.latency(text), Self.edit("报高", "报告")].joined(separator: ",") })
            let all = "盐池" + rest + "报高"
            text = all
            proofreader.choose(.all)
            proofreader.ask()
            try await wait(rest) { proofreader.edits.count == 2 }
            XCTAssertEqual(proofreader.obstacle(to: proofreader.edits[0]), obstacle)
            proofreader.accept(proofreader.edits[0])
            XCTAssertEqual(text, all)
            XCTAssertEqual(proofreader.fixable.map(\.original), ["报高"], "one that can't be made doesn't stop the others")
            proofreader.fixAll()
            XCTAssertEqual(text, "盐池" + rest + "报告")
        }
    }

    func testMentionsBeforeAFixAndAddressesAreNoObstacle() {
        XCTAssertTrue(PlainText.losesContent("你好@王力"))
        XCTAssertTrue(PlainText.losesContent("@tony hi"))
        XCTAssertFalse(PlainText.losesContent("me@example.com"))
        XCTAssertFalse(PlainText.losesContent("5 @ 3"))
        XCTAssertTrue(RewriteSource("ask @tony to", isSelection: true).losesContent)
    }

    func testUndoingTheInsertionTakesItsFixesToo() {
        let insertion = TextInsertion(text: "网络盐池很高", replaced: "旧", spoken: "嗯网络盐池很高")
        let fixed = insertion.replacingEnd("盐池很高", with: "延迟很高")
        XCTAssertEqual(fixed?.text, "网络延迟很高")
        XCTAssertEqual(fixed?.replaced, "旧")
        XCTAssertNil(insertion.replacingEnd("前面。网络盐池很高", with: "前面。网络延迟很高"))
    }
}
