import XCTest
import Type4MeIntelliSenseCore

/// A cleaned-up text only has names that were said.
final class TranscriptGroundingTests: XCTestCase {
    func testWhyWhyNeverBecomesLinkedIn() {
        let context = IntelliSenseContextSnapshot(
            bundleIdentifier: nil, appName: nil, appCategory: .other, controlCategory: .multiLine,
            contextBeforeCursor: "我在 LinkedIn 上看到的。", contextAfterCursor: "", availability: .full, wasTruncated: false
        )
        for (said, reply) in [
            ("为什么为什么", "LinkedIn"), ("为什么为什么", "LinkedIn LinkedIn"), ("为什么为什么", "为什么 LinkedIn？"),
            ("为什么为什么", "linkedin 为什么为什么"), ("为什么", "LinkedIn"), ("为什么？为什么？", "领英"), ("why why", "LinkedIn"),
        ] {
            let result = IntelliSenseOutputValidator.process(input: said, candidate: reply, context: context, knownTerms: ["LinkedIn", "领英"])
            XCTAssertEqual(result.finalText, said, reply)
        }
    }

    func testRepeatedPhrasesStayRepeated() {
        for (said, reply) in [("为什么为什么", "为什么？"), ("快点快点快点", "快点，快点。"), ("why why why", "Why?"), ("为什么为什么", "怎么回事？")] {
            XCTAssertEqual(TranscriptGrounding.violation(input: said, output: reply), .lostRepetition, reply)
        }
        for (said, reply) in [
            ("为什么为什么", "为什么为什么"), ("为什么为什么", "为什么？为什么？"), ("why why", "Why? Why?"), ("在见在见", "再见，再见！"),
            ("那个那个", "那个"), ("我觉得我觉得可以", "我觉得可以"),
        ] {
            XCTAssertNil(TranscriptGrounding.violation(input: said, output: reply), reply)
        }
    }

    func testNamesThatWereSaidAreKept() {
        for (said, reply) in [
            ("LinkedIn", "LinkedIn"), ("我在 linkedin 上找工作", "我在 LinkedIn 上找工作。"), ("我在 linked in 上找工作", "我在 LinkedIn 上找工作。"),
            ("我在领克定上找工作", "我在 LinkedIn 上找工作。"), ("用派森写一个脚本", "用 Python 写一个脚本。"),
            ("打开 chat gbt", "打开 ChatGPT。"), ("用拆 GPT 写", "用 ChatGPT 写。"), ("部署到 cooper netties 上", "部署到 Kubernetes 上。"),
            ("把日志发给章伟", "把日志发给张伟。"),
        ] {
            XCTAssertNil(TranscriptGrounding.violation(input: said, output: reply, knownTerms: ["LinkedIn", "张伟"]), said)
        }
    }

    func testNamesFromElsewhereAreTurnedDown() {
        for (said, reply) in [
            ("我想换个工作", "我想在 LinkedIn 上换个工作。"), ("把日志发给老板", "把日志发给张伟。"),
            ("let's post it tomorrow", "Let's post it on LinkedIn tomorrow."), ("send it to the team", "Send it to Kubernetes."),
        ] {
            guard case .ungroundedTerm = TranscriptGrounding.violation(input: said, output: reply, knownTerms: ["LinkedIn", "张伟"]) else {
                XCTFail(reply)
                continue
            }
        }
    }

    func testOrdinaryCleanupPasses() {
        for (said, reply) in [
            ("下午三点半开会", "3:30 PM 开会。"), ("大概五公斤", "大概 5 kg。"), ("I'm gonna go there", "I'm going to go there."),
            ("we should do it as soon as possible", "We should do it ASAP."),
            ("first check it second ship it", "1. Check it.\n2. Ship it."), ("so basically it works", "It basically works."),
        ] {
            XCTAssertNil(TranscriptGrounding.violation(input: said, output: reply), reply)
        }
    }

    func testFindsTranscriptsThatAreOnlyHotwords() {
        let hotwords = ["LinkedIn", "Qwen3-ASR", "In"]
        XCTAssertEqual(TranscriptGrounding.hotwordsMakingUp("LinkedIn, linkedin。", hotwords: hotwords), ["LinkedIn"])
        XCTAssertEqual(TranscriptGrounding.hotwordsMakingUp("打开 LinkedIn", hotwords: hotwords), [])
        XCTAssertEqual(TranscriptGrounding.hotwordsMakingUp("", hotwords: hotwords), [])
    }
}
