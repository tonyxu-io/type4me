import XCTest

final class LocalCleanupTests: XCTestCase {
    private func check(_ cases: [(String, String)], line: UInt = #line) {
        for (spoken, expected) in cases {
            XCTAssertEqual(LocalCleanup.apply(spoken), expected, spoken, line: line)
        }
    }

    func testCarriesOutSpokenCorrections() {
        check([
            ("我们明天下午三点哦不四点开会", "我们明天下午四点开会。"),
            ("明天7点见，哦不8点", "明天8点见。"),
            ("我们周三，不对，周四下午开会", "我们周四下午开会。"),
            ("一共三个人，说错了，五个人", "一共五个人。"),
            ("预算是300不对应该是500", "预算是500。"),
            ("三点，哦不，四点，不对，五点出发", "五点出发。"),
            ("let's meet at 3 pm, no wait, 4", "Let's meet at 4 pm."),
            ("see you on Tuesday, I mean Wednesday", "See you on Wednesday."),
        ])
    }

    func testLeavesWhatOnlySoundsLikeACorrection() {
        check([
            ("这个答案不对，三点才对。", "这个答案不对，三点才对。"),
            ("你说三点不对四点也不对。", "你说三点不对四点也不对。"),
            ("他三点来，四点走。", "他三点来，四点走。"),
            ("他说三点不对，应该是四点。", "他说三点不对，应该是四点。"),
            ("Meet at 3, no wait, 4 people are coming.", "Meet at 3, no wait, 4 people are coming."),
            ("三个苹果，不对，五块钱。", "三个苹果，不对，五块钱。"),
            ("下周三，不对，周四见。", "下周三，不对，周四见。"),
            ("上午三点到四点开会，不对，五点。", "上午三点到四点开会，不对，五点。"),
            ("I got 3 of them, I mean the red ones.", "I got 3 of them, I mean the red ones."),
            ("We make that 4 times a day.", "We make that 4 times a day."),
        ])
    }

    func testStartsOverOnlyWhenAsked() {
        check([
            ("今天天气很好。我想说，算了，重说，明天再聊吧", "今天天气很好。明天再聊吧。"),
            ("Tell him no, scratch that, tell him yes", "Tell him yes."),
            ("老师让我重新说一遍，我没听懂。", "老师让我重新说一遍，我没听懂。"),
        ])
    }

    func testRemovesHesitationButKeepsAnswersAndWords() {
        check([
            ("呃，我觉得，嗯，可以", "我觉得，可以。"),
            ("嗯，可以的呀", "嗯，可以的呀。"),
            ("他一直打呃。", "他一直打呃。"),
            ("Um, I think, uh, we should go", "I think we should go."),
            ("The UM campus said uh-huh.", "The UM campus said uh-huh."),
        ])
    }

    func testCompletesPunctuation() {
        check([
            ("你明天有时间吗", "你明天有时间吗？"),
            ("我不知道他去了哪里", "我不知道他去了哪里。"),
            ("你在干什么", "你在干什么"),
            ("好的,明天见", "好的，明天见。"),
            ("版本是1,000和3.14吧", "版本是1,000和3.14吧。"),
            ("can you send it today", "Can you send it today?"),
            ("what I need is time", "What I need is time."),
            ("what time is it", "What time is it"),
            ("iPhone is on the table", "iPhone is on the table."),
            ("好的", "好的"),
            ("发到 me@example.com", "发到 me@example.com"),
            ("", ""),
        ])
        XCTAssertEqual(LocalCleanup.apply("附近的咖啡店", endsSentence: false), "附近的咖啡店")
    }
}
