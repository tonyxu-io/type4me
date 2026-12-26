import XCTest

/// Acceptance: a reply calls an older relative by the kinship term, never by
/// given name.
final class KinshipTests: XCTestCase {
    func testTheGivenNameBesideATermIsFound() {
        let cases: [(shown: String, name: String?)] = [
            ("姑姑王芳", "王芳"), ("王芳姑姑", "王芳"), ("王芳（二姨）", "王芳"), ("二姨-王芳", "王芳"), ("妈妈 李秀英", "李秀英"),
            ("Aunt Mary", "Mary"), ("Mary (Auntie)", "Mary"), ("Mom Susan Lee", "Susan Lee"),
            ("姑姑", nil), ("Mom", nil), ("王芳", nil), ("Tony", nil),
            ("王小明妈妈", nil), ("Tim's mom", nil),
            ("姑姑芳", nil),
        ]
        for (shown, name) in cases { XCTAssertEqual(Kinship.givenName(in: shown), name, shown) }
    }

    func testTheModelsListCountsWithoutTheTermsInIt() {
        XCTAssertEqual(Kinship.forbidden(in: ["姑姑王芳", "Tony"], told: [" 李秀英 ", "二姨陈静", "妈妈", "芳"]), ["王芳", "李秀英", "陈静"])
        XCTAssertEqual(Kinship.forbidden(in: ["Tony"], told: []), [])
    }

    func testDraftsWithAnEldersNameAreLeftOut() throws {
        let request = ReplyRequest(source: ReplySource(message: "姑姑王芳 2026/12/25 08:01\n周六来吃饭吗？"))
        XCTAssertTrue(request.system.contains(Kinship.rule))
        XCTAssertFalse(request.system.contains("王芳"), "names stay in the material")
        XCTAssertEqual(
            request.drafts(#"{"short":"好的，姑姑","warm":"谢谢王芳姑姑，周六见～","formal":"王芳您好，周六见。"}"#),
            [ReplyDraft(tone: .short, text: "好的，姑姑")]
        )
        XCTAssertNil(request.drafts(#"{"short":"好的，王芳"}"#))
    }

    /// The sender alone doesn't show who is an elder; the model says so.
    func testANameOnlyTheModelKnowsToBeAnEldersIsLeftOutToo() {
        let request = ReplyRequest(source: ReplySource(message: "李秀英 2026/12/25 08:01\n妈给你寄了点吃的"))
        XCTAssertEqual(
            request.drafts(#"{"short":"谢谢妈！","warm":"谢谢李秀英妈妈～","formal":"妈，收到了，谢谢您。","elders":["李秀英"]}"#),
            [ReplyDraft(tone: .short, text: "谢谢妈！"), ReplyDraft(tone: .formal, text: "妈，收到了，谢谢您。")]
        )
    }

    func testAFriendsNameAndAChildsNameMayBeUsed() {
        let friend = ReplyRequest(source: ReplySource(message: "王芳 2026/12/25 08:01\n周六来吃饭吗？"))
        XCTAssertEqual(friend.drafts(#"{"short":"好的，王芳"}"#), [ReplyDraft(tone: .short, text: "好的，王芳")])
        let parent = ReplyRequest(source: ReplySource(message: "王小明妈妈 2026/12/25 08:01\n明天要带画笔吗？"))
        XCTAssertEqual(parent.drafts(#"{"short":"要带，王小明也要带"}"#), [ReplyDraft(tone: .short, text: "要带，王小明也要带")])
    }
}
