import XCTest

final class KeyboardPresenceTests: XCTestCase {
    func testAppearingAsUsualIsLeftAlone() {
        var presence = KeyboardPresence()
        XCTAssertTrue(presence.willAppear())
        XCTAssertNil(presence.moved(toWindow: true))
        XCTAssertFalse(presence.isOverlooked)
        presence.willDisappear()
        XCTAssertFalse(presence.isOverlooked, "still in the window while it slides away")
        XCTAssertNil(presence.moved(toWindow: false))
        XCTAssertTrue(presence.willAppear(), "the same controller comes back")
    }

    func testInAWindowWithoutBeingToldSetsItselfUp() {
        var presence = KeyboardPresence()
        XCTAssertFalse(presence.isOverlooked, "loaded ahead, not in a window")
        XCTAssertEqual(presence.moved(toWindow: true), .prepareUnlessTold)
        XCTAssertTrue(presence.isOverlooked)
        presence.recovered()
        XCTAssertFalse(presence.isOverlooked)
        XCTAssertEqual(presence.moved(toWindow: false), .leave, "nobody will say that it went")
        XCTAssertEqual(presence.moved(toWindow: true), .prepareUnlessTold, "and again the next time")
    }

    func testToldBeforeRecoveringNeedsNoRecovery() {
        var presence = KeyboardPresence()
        XCTAssertEqual(presence.moved(toWindow: true), .prepareUnlessTold)
        XCTAssertTrue(presence.willAppear())
        XCTAssertFalse(presence.isOverlooked)
    }

    func testToldAfterRecoveringKeepsWhatWasTyped() {
        var presence = KeyboardPresence()
        _ = presence.moved(toWindow: true)
        presence.recovered()
        XCTAssertFalse(presence.willAppear())
        XCTAssertTrue(presence.willAppear(), "said twice sets up twice")
        XCTAssertNil(presence.moved(toWindow: false), "the system says when it goes")
    }

    func testMovedToAnotherWindowWhileLeavingComesBack() {
        var presence = KeyboardPresence()
        _ = presence.moved(toWindow: true)
        _ = presence.willAppear()
        presence.willDisappear()
        XCTAssertEqual(presence.moved(toWindow: true), .prepareUnlessTold)
        XCTAssertTrue(presence.isOverlooked)
    }

    func testShownIsWhatCanBeSeen() {
        let shown = KeyboardSighting(inWindow: true, isPrepared: true, width: 402, height: 268)
        XCTAssertTrue(shown.isShown, "even if the system never said so")
        let breaks: [(inout KeyboardSighting) -> Void] = [
            { $0.inWindow = false }, { $0.isPrepared = false }, { $0.isHidden = true }, { $0.isOffScreen = true },
            { $0.height = 874 }, { $0.height = 0 }, { $0.width = 0 },
        ]
        for (index, change) in breaks.enumerated() {
            var seen = shown
            change(&seen)
            XCTAssertFalse(seen.isShown, "\(index)")
        }
    }

    func testTheWatchdogTriesThreeTimesAndSaysSo() {
        var watchdog = KeyboardWatchdog()
        var steps: [KeyboardWatchdog.Step] = []
        var waited = 0.0
        while let wait = watchdog.wait {
            waited += wait
            steps.append(watchdog.looked(isShown: false))
        }
        XCTAssertEqual(steps, [.recover(isFirst: true), .recover(isFirst: false), .recover(isFirst: false), .giveUp])
        XCTAssertEqual(waited, 4)
    }

    func testTheWatchdogReportsARecoveryOnceAndKeepsLooking() {
        var watchdog = KeyboardWatchdog()
        XCTAssertEqual([false, false, true, true].map { watchdog.looked(isShown: $0) },
                       [.recover(isFirst: true), .recover(isFirst: false), .recovered(tries: 2), .shown])
        XCTAssertNil(watchdog.wait)

        watchdog = KeyboardWatchdog()
        XCTAssertEqual([true, false, true].map { watchdog.looked(isShown: $0) },
                       [.shown, .recover(isFirst: true), .recovered(tries: 1)], "it went wrong only later")
        XCTAssertNotNil(watchdog.wait)
    }

    func testAScreenfulIsNoKeyboard() {
        // The log of 2026-12-24 19:40, and phones on their side.
        for height in [874.0, 852, 667, 402, 375, 0, 100] {
            XCTAssertTrue(KeyboardSighting.isWrongSize(width: 402, height: height), "\(height)")
        }
        for height in [268.0, 216, 302, 343] {
            XCTAssertFalse(KeyboardSighting.isWrongSize(width: 402, height: height), "\(height)")
        }
        XCTAssertTrue(KeyboardSighting.isWrongSize(width: 0, height: 268))
        let seen = KeyboardSighting(inWindow: true, width: 402, height: 874, windowHeight: 874, heightRules: "268@999, 874@1000")
        XCTAssertTrue(seen.details.contains("size 402×874 of 268, window height 874, rules [268@999, 874@1000]"), seen.details)
    }

    func testTheHeightIsPutBackButNotForEver() {
        var keeper = KeyboardHeightKeeper()
        XCTAssertFalse(keeper.shouldCorrect(268), "right already")
        for _ in 0..<KeyboardHeightKeeper.limit { XCTAssertTrue(keeper.shouldCorrect(874)) }
        XCTAssertFalse(keeper.shouldCorrect(874), "the system insists")
        keeper.startOver()
        XCTAssertTrue(keeper.shouldCorrect(874), "in another window")
    }

    func testEveryLayerFillsTheSameHeight() {
        let bar = 48.0
        for width in [375.0, 402, 440, 874] {
            for rows in [KeyLayout.Rows.letters, .numbers(.chinese), .symbols(.english)] {
                let keys = KeyLayout(width: width, rows: rows, bottom: .keys(face: .numbers, emojiSlot: .emoji, globe: false))
                XCTAssertEqual(bar + keys.size.height, KeyboardSighting.expectedHeight)
            }
            // Under the emoji panel and while recording, which take the rest.
            let row = KeyLayout(width: width, rows: .none, bottom: .lockedRecording)
            XCTAssertEqual(row.size.height, KeyLayout.rowHeight + KeyLayout.bottomInset)
        }
    }

    func testEveryCauseIsToldApart() {
        let shown = KeyboardSighting(inWindow: true, hasSuperview: true, wasTold: true, width: 393, height: 268, sawField: true)
        func change(_ edit: (inout KeyboardSighting) -> Void) -> KeyboardSighting {
            var sighting = shown
            edit(&sighting)
            return sighting
        }
        let cases: [(KeyboardSighting, KeyboardSighting.Cause)] = [
            (KeyboardSighting(), .neverAttached),
            (KeyboardSighting(sawField: true), .neverAttached),
            (KeyboardSighting(hasSuperview: true), .attachedElsewhere),
            (KeyboardSighting(wasTold: true), .attachedElsewhere),
            (change { $0.wasTold = false }, .notTold),
            (change { $0.height = 0 }, .collapsed),
            (change { $0.width = 0 }, .collapsed),
            (change { $0.height = 216 }, .notFinished),
            (change { $0.height = 874 }, .oversized),
            (change { $0.height = 874; $0.wasTold = false }, .oversized),
            (change { $0.isOffScreen = true }, .offScreen),
            (change { $0.isHidden = true }, .hidden),
            (change { $0.mainThreadWait = 0.7 }, .mainThreadBusy),
            (change { $0.overslept = 30; $0.mainThreadWait = 0.7 }, .suspended),
            (shown, .notFinished),
        ]
        for (sighting, cause) in cases { XCTAssertEqual(sighting.cause, cause, sighting.details) }
        XCTAssertEqual(Set(cases.map(\.1)), Set(KeyboardSighting.Cause.allCases))
        XCTAssertNotEqual(cases[0].0.explanation, cases[1].0.explanation, "a field means that an app asked")
    }
}
