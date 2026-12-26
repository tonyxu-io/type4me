import XCTest

/// Acceptance: a reply to a group's greetings is for everyone in it, and a
/// reply to one person stays theirs.
@MainActor
final class ReplyAudienceTests: XCTestCase {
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

    private static let familyChat = """
    妈妈 2026/12/25 08:01
    圣诞快乐！🎄
    二姨 2026/12/25 08:03
    祝大家圣诞快乐，身体健康
    表哥 2026/12/25 08:10
    圣诞快乐，你们今天吃什么好吃的？
    """

    private static let toEveryone = "Write to the whole group at once"
    private static let toOne = "The message is from one person"

    private func drafted(_ message: String, _ service: Service) async throws -> Replier {
        let replier = Replier(
            service: "api.example.com",
            read: { .success(ReplySource(message: message)) },
            isSameField: { true }, mayAsk: { true },
            insert: { [unowned self] in inserted.append($0) },
            complete: { await service.complete($0, $1) }
        )
        replier.ask()
        for _ in 0..<200 where replier.step == .asking { try await Task.sleep(for: .milliseconds(5)) }
        return replier
    }

    private func request(_ message: String, typed: String = "") -> ReplyRequest {
        ReplyRequest(source: ReplySource(message: message, typed: typed))
    }

    // MARK: - Group Christmas greeting

    func testAGroupChristmasGreetingIsAnsweredToEveryone() async throws {
        let service = Service(#"{"short":"大家圣诞快乐！🎄","warm":"家人们圣诞快乐，愿你们都平安健康～","formal":"祝各位家人圣诞快乐，阖家幸福。"}"#)
        let replier = try await drafted(Self.familyChat, service)
        XCTAssertEqual(replier.drafts, [
            ReplyDraft(tone: .short, text: "大家圣诞快乐！🎄"),
            ReplyDraft(tone: .warm, text: "家人们圣诞快乐，愿你们都平安健康～"),
            ReplyDraft(tone: .formal, text: "祝各位家人圣诞快乐，阖家幸福。"),
        ])
        XCTAssertTrue(replier.choose(replier.drafts[1]))
        XCTAssertEqual(inserted, ["家人们圣诞快乐，愿你们都平安健康～"])

        let asked = await service.asked
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].system.contains(Self.toEveryone))
        XCTAssertFalse(asked[0].system.contains(Self.toOne))
        XCTAssertFalse(asked[0].system.contains("二姨"), "names stay in the material")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(asked[0].user.utf8)) as? [String: String])
        XCTAssertEqual(sent, ["message": Self.familyChat], "nothing new is sent for it")
    }

    func testADraftForOneMemberIsNotShown() async throws {
        let replier = try await drafted(Self.familyChat, Service(#"{"short":"圣诞快乐！你今天怎么过？","warm":"谢谢二姨，圣诞快乐～","formal":"祝大家圣诞快乐。"}"#))
        XCTAssertEqual(replier.drafts, [ReplyDraft(tone: .formal, text: "祝大家圣诞快乐。")])

        let none = try await drafted(Self.familyChat, Service(#"{"short":"你呢？","warm":"祝您圣诞快乐","formal":"表哥圣诞快乐。"}"#))
        XCTAssertEqual(none.step, .stopped(.failed(.unusableReply)), "can be tried again")
    }

    func testAnEnglishGroupGreetingToo() async throws {
        let chat = """
        [25/12/2026, 09:12:33] Mom: Merry Christmas!
        [25/12/2026, 09:14:02] Al: Merry Xmas 🎅
        [25/12/2026, 09:20:41] Aunt May: Merry Christmas, love to all
        """
        let replier = try await drafted(chat, Service(#"{"short":"Merry Christmas, everyone!","warm":"Merry Christmas, family! How are you celebrating?","formal":"Merry Christmas to all of you. Are you all well?"}"#))
        XCTAssertEqual(replier.drafts.map(\.text), ["Merry Christmas, everyone!", "Merry Christmas to all of you. Are you all well?"])
        XCTAssertNil(request(chat).drafts(#"{"short":"Thanks Mom!"}"#))
        XCTAssertNotNil(request(chat).drafts(#"{"short":"Merry Christmas from Alaska, everyone, and love to all Moms"}"#), "a name inside a word isn't a name")
    }

    // MARK: - One to one

    func testAOneToOneGreetingStaysPersonal() async throws {
        let drafts = ["圣诞快乐！你呢？", "谢谢你！你今天怎么过呀？", "祝您圣诞快乐，也祝您家人安康。"]
        for message in ["圣诞快乐！你今天怎么过？", "妈妈 2026/12/25 08:01\n圣诞快乐，记得吃饭"] {
            let service = Service(#"{"short":"\#(drafts[0])","warm":"\#(drafts[1])","formal":"\#(drafts[2])"}"#)
            let replier = try await drafted(message, service)
            XCTAssertEqual(replier.drafts.map(\.text), drafts, message)
            let asked = await service.asked
            XCTAssertEqual(asked.count, 1)
            XCTAssertTrue(asked[0].system.contains(Self.toOne), message)
            XCTAssertFalse(asked[0].system.contains(Self.toEveryone), message)
        }
    }

    /// Whose messages are whose isn't known, so nothing is held back.
    func testATalkBetweenTwoIsNotAGroup() {
        let chat = "小王 09:12\n圣诞快乐\nTony 09:13\n你也是！\n小王 09:15\n晚上来吃饭吗？"
        let request = request(chat)
        XCTAssertEqual(request.audience, .unclear)
        XCTAssertEqual(request.drafts(#"{"short":"小王，你几点方便？"}"#)?.count, 1)
    }

    // MARK: - Telling them apart

    func testOneMessageToEveryoneIsForEveryone() {
        for message in [
            "祝大家圣诞快乐！", "大家圣诞快乐🎄", "圣诞快乐，各位！", "家人们，圣诞快乐～", "祝各位亲友圣诞快乐，万事如意",
            "給大家拜年啦", "祝大家聖誕快樂", "大家好，明天小区停水", "@所有人 明早九点开会", "群主 10:30\n大家早上好",
            "代表公司祝大家新年快乐", "Merry Christmas everyone!", "Merry Christmas to you all", "Hi all, happy holidays", "Wishing everyone a happy new year",
        ] {
            XCTAssertEqual(ReplyAudience.infer(from: message), .everyone, message)
        }
    }

    func testTalkingAboutEveryoneIsStillOneToOne() {
        for message in [
            "", "圣诞快乐！", "祝你和家人圣诞快乐", "圣诞快乐！大家都到了，你在哪？", "代我祝大家圣诞快乐", "我给大家买了礼物",
            "家人们都好吗", "我发了祝大家圣诞快乐，你看到了吗", "今天大家好开心", "Merry Christmas! Is everyone home?",
            "Merry Christmas to all your family", "That's all", "https://example.com/a", "迷你版有货吗",
        ] {
            XCTAssertEqual(ReplyAudience.infer(from: message), .person, message)
        }
    }

    func testChatsAreReadHoweverTheyWereCopied() {
        let chats = [
            "妈妈 08:01\n早\n二姨 08:03\n早\n表哥 08:10\n周六谁有空",
            "妈妈 昨天 下午8:01\n早\n二姨 昨天 下午8:03\n早\n表哥 12月25日 08:10\n周六谁有空",
            "妈妈, [25.12.2026 08:01]\n早\n二姨, [25.12.2026 08:03]\n早\n表哥, [25.12.2026 08:10]\n周六谁有空",
            "25/12/2026, 08:01 - 妈妈: 早\n25/12/2026, 08:03 - 二姨: 早\n25/12/2026, 08:10 - 表哥: 周六谁有空",
            "[8:01 AM, 12/25/2026] 妈妈: 早\n[8:03 AM, 12/25/2026] 二姨: 早\n[8:10 AM, 12/25/2026] 表哥: 周六谁有空",
            "妈妈：早\n二姨：早\n表哥：周六谁有空\n妈妈：我",
            "妈妈:\n早\n二姨:\n早\n表哥:\n周六谁有空\n妈妈:\n我",
        ]
        for chat in chats {
            XCTAssertEqual(CopiedChat(chat).senders, ["妈妈", "二姨", "表哥"], chat)
            XCTAssertEqual(CopiedChat(chat).messages.first, .init(sender: "妈妈", text: "早"), chat)
            XCTAssertEqual(ReplyAudience.infer(from: chat), .everyone, chat)
        }
        XCTAssertEqual(ReplyAudience.infer(from: "妈妈：圣诞快乐\n二姨：圣诞快乐！\n表哥：节日快乐"), .everyone)
    }

    /// Lists that one person sends look like names and times too.
    func testAListIsNotAChat() {
        for message in [
            "时间：周六晚上\n地点：老地方\n人数：五个", "主题：圣诞快乐\n时间：周六\n地点：我家",
            "开会 10:30\n吃饭 12:00\n面试 15:00", "明天 9:00\n集合\n后天 10:00\n出发\n周日 8:00\n回家",
        ] {
            XCTAssertEqual(ReplyAudience.infer(from: message), .person, message)
        }
    }

    /// What is in the field already says who is meant.
    func testWhatWasTypedCanPickOneMember() {
        for typed in ["二姨，", "你也"] {
            let request = request(Self.familyChat, typed: typed)
            XCTAssertEqual(request.audience, .unclear, typed)
            XCTAssertEqual(request.drafts(#"{"short":"祝你圣诞快乐"}"#)?.count, 1, typed)
        }
        XCTAssertEqual(request(Self.familyChat, typed: "谢谢！").audience, .everyone)
    }
}
