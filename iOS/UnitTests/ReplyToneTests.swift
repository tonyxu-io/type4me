import XCTest

/// Acceptance: one reply in three tones, short, warm and formal. Each says
/// which it is, and the one that is tapped goes in as shown.
@MainActor
final class ReplyToneTests: XCTestCase {
    private var typed = ""
    private var inserted: [String] = []

    private actor Service {
        private(set) var asked: [(system: String, user: String)] = []
        private let reply: String
        init(_ reply: String) { self.reply = reply }
        func complete(_ system: String, _ user: String) -> String {
            asked.append((system, user))
            return reply
        }
    }

    private static let answer = #"{"formal":"收到，我确认后尽快回复您。","short":"我看看","warm":"谢谢你想着我，我看一下再告诉你～"}"#

    private func drafted(_ service: Service) async throws -> Replier {
        let replier = Replier(
            service: "api.example.com",
            read: { [unowned self] in .success(ReplySource(message: "周五能来吗？", typed: typed)) },
            isSameField: { true }, mayAsk: { true },
            insert: { [unowned self] in inserted.append($0) },
            complete: { await service.complete($0, $1) }
        )
        replier.ask()
        for _ in 0..<200 where replier.step == .asking { try await Task.sleep(for: .milliseconds(5)) }
        return replier
    }

    private func request(typed: String = "") -> ReplyRequest {
        ReplyRequest(source: ReplySource(message: "周五能来吗？", typed: typed))
    }

    func testOneQuestionBringsAllThreeInTheSameOrder() async throws {
        let service = Service(Self.answer)
        let replier = try await drafted(service)
        XCTAssertEqual(replier.drafts, [
            ReplyDraft(tone: .short, text: "我看看"),
            ReplyDraft(tone: .warm, text: "谢谢你想着我，我看一下再告诉你～"),
            ReplyDraft(tone: .formal, text: "收到，我确认后尽快回复您。"),
        ], "whatever order the model used")
        let asked = await service.asked
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].user, #"{"message":"周五能来吗？"}"#, "nothing new is sent for it")
    }

    func testTheToneThatIsTappedGoesInAndNothingElse() async throws {
        for (index, text) in ["我看看", "谢谢你想着我，我看一下再告诉你～", "收到，我确认后尽快回复您。"].enumerated() {
            inserted = []
            let replier = try await drafted(Service(Self.answer))
            XCTAssertTrue(replier.choose(replier.drafts[index]))
            XCTAssertEqual(inserted, [text], "without the name of the tone")
            XCTAssertEqual(replier.step, .idle)
        }
    }

    /// A draft under another tone's name isn't the one that was shown.
    func testADraftBelongsToItsTone() async throws {
        let replier = try await drafted(Service(Self.answer))
        XCTAssertFalse(replier.choose(ReplyDraft(tone: .formal, text: "我看看")))
        XCTAssertEqual(inserted, [])
    }

    func testTheModelIsToldEachToneAndNotToDecide() {
        let system = request().system
        for tone in ReplyTone.allCases {
            XCTAssertTrue(system.contains("\n\"\(tone.rawValue)\": "), tone.rawValue)
        }
        XCTAssertTrue(system.contains(#"{"short":"…","warm":"…","formal":"…"}"#))
        XCTAssertTrue(system.contains("All three say the same thing"))
        XCTAssertTrue(system.contains("never accept, refuse or decide for the person unless \"typed\" does"))
    }

    /// What is in the field already says which way the answer goes.
    func testWhatWasTypedSteersAllThree() async throws {
        typed = "周五不行，"
        let service = Service(#"{"short":"下周？","warm":"下周我请你好不好？","formal":"能否改到下周？"}"#)
        let replier = try await drafted(service)
        XCTAssertEqual(replier.drafts.map(\.tone), [.short, .warm, .formal])
        let asked = await service.asked
        XCTAssertEqual(asked.map(\.user), [#"{"message":"周五能来吗？","typed":"周五不行，"}"#])
    }

    func testAMissingToneLeavesTheOthersUnderTheirOwnNames() {
        XCTAssertEqual(request().drafts(#"{"warm":"好呀","formal":null}"#), [ReplyDraft(tone: .warm, text: "好呀")])
        XCTAssertEqual(request().drafts(#"{"short":"","formal":"可以的。"}"#), [ReplyDraft(tone: .formal, text: "可以的。")])
        XCTAssertEqual(request().drafts(#"{"short":"好的","warm":"好的","formal":"好的。"}"#), [
            ReplyDraft(tone: .short, text: "好的"), ReplyDraft(tone: .formal, text: "好的。"),
        ], "the same words twice are one draft")
    }

    /// Without its name a draft can't be shown under one.
    func testAnAnswerWithoutTonesIsNotUsed() async throws {
        for reply in [#"{"drafts":["好","行"]}"#, #"["好"]"#, #"{"casual":"好"}"#, #"{"short":["好"]}"#] {
            XCTAssertNil(request().drafts(reply), reply)
        }
        let replier = try await drafted(Service(#"{"drafts":["好","行"]}"#))
        XCTAssertEqual(replier.step, .stopped(.failed(.unusableReply)))
    }
}
