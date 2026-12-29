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
            { $0.inWindow = false }, { $0.isPrepared = false }, { $0.isHidden = true }, { $0.visible = 0 }, { $0.visible = 0.5 },
            { $0.height = 874 }, { $0.height = 0 }, { $0.width = 0 }, { $0.width = 1 },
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

    func testLateHeightFailuresShareOneBudgetUntilTheNextAppearance() {
        var keeper = KeyboardHeightKeeper()
        var seen = KeyboardSighting(inWindow: true, isPrepared: true, width: 402, height: 268)
        XCTAssertFalse(keeper.beginRestore(for: seen))
        for height in [874.0, 0, 402] {
            seen.height = height
            for _ in 0..<KeyboardHeightKeeper.limit { XCTAssertTrue(keeper.shouldCorrect(height)) }
            XCTAssertFalse(keeper.shouldCorrect(height))
            XCTAssertTrue(keeper.beginRestore(for: seen))
            seen.height = 268
            XCTAssertTrue(seen.isShown)
            XCTAssertFalse(keeper.beginRestore(for: seen))
        }
        seen.height = 874
        XCTAssertFalse(keeper.beginRestore(for: seen))
        keeper.startOver()
        seen.inWindow = false
        XCTAssertFalse(keeper.beginRestore(for: seen))
        seen.inWindow = true
        seen.isPrepared = false
        XCTAssertFalse(keeper.beginRestore(for: seen))
        seen.isPrepared = true
        XCTAssertTrue(keeper.beginRestore(for: seen))
        XCTAssertFalse(seen.isShown, "requesting a new height is not proof it appeared")
    }

    /// The log of 2026-12-27 09:58: the right size in a window as tall as the
    /// screen, without the system saying that the keyboard appears.
    func testTheLogSaysWhereItIsAndWhetherThereIsADocument() {
        var seen = KeyboardSighting(inWindow: true, isPrepared: true, width: 402, height: 268, windowHeight: 874, top: 606)
        XCTAssertTrue(seen.details.contains("document 0") && seen.details.contains("y 606"), seen.details)
        seen.hasDocument = true
        XCTAssertTrue(seen.details.contains("document 1"), seen.details)
        XCTAssertEqual(seen.place, "402×268, y 606, window height 874")
    }

    /// It looks right long before anyone knows that it works.
    func testOnlyATouchAndAnAnswerProveThatItWorks() {
        let start = ContinuousClock.now
        func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }
        var timeline = KeyboardTimeline()
        timeline.reached(.loaded, at: at(0))
        timeline.reached(.attached, at: at(20))
        XCTAssertFalse(timeline.isAppearance, "it may only have loaded ahead")
        timeline.reached(.prepared, at: at(120))
        timeline.reached(.laidOut, at: at(180))
        timeline.reached(.visible, at: at(180))
        XCTAssertNil(timeline.reached(.answered, at: at(190)), "the app changed the text by itself")
        XCTAssertTrue(timeline.isAppearance)
        XCTAssertTrue(timeline.summary.contains("looks shown +180 ms; never: field known, first touch, first edit, app answered"), timeline.summary)

        XCTAssertEqual(timeline.reached(.touched, at: at(900)), .milliseconds(900))
        XCTAssertNil(timeline.reached(.touched, at: at(950)), "only the first")
        timeline.reached(.typed, at: at(960))
        XCTAssertEqual(timeline.reached(.answered, at: at(970)), .milliseconds(970))
        timeline.reached(.fieldKnown, at: at(200))
        timeline.tries = 2
        XCTAssertFalse(timeline.summary.contains("never"), timeline.summary)
        XCTAssertTrue(timeline.summary.hasSuffix("field known +200 ms, first touch +900 ms, first edit +960 ms, app answered +970 ms; recovery tries: 2"), timeline.summary)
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
            (change { $0.visible = 0 }, .offScreen),
            (change { $0.visible = 0.8 }, .clipped),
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

@MainActor
final class KeyboardStageTests: XCTestCase {
    /// Behaves as the controller does, with a flag in place of the views.
    private final class Keyboard: StagedKeyboard {
        let stage: KeyboardStage
        var presence = KeyboardPresence()
        var isHidden = false
        private(set) var hasKeys = false
        private(set) var mounts = 0

        init(_ stage: KeyboardStage) { self.stage = stage }

        func mountKeys() {
            if !hasKeys { mounts += 1 }
            hasKeys = true
        }

        func unmountKeys() { hasKeys = false }

        func prepareIfOverlooked() {
            guard presence.isOverlooked, !stage.turnsAway(self) else { return }
            presence.recovered()
            stage.enter(self)
        }

        func appear() {
            _ = presence.willAppear()
            stage.enter(self)
        }

        func move(toWindow: Bool) {
            let step = presence.moved(toWindow: toWindow)
            if toWindow, presence.wasTold, presence.isPrepared { stage.enter(self) }
            if step == .leave || !toWindow { stage.leave(self) }
        }

        func disappear() {
            presence.willDisappear()
            stage.leave(self)
        }
    }

    func testTheNextKeyboardTakesTheKeysOfTheLastOneAway() {
        let stage = KeyboardStage()
        let old = Keyboard(stage), new = Keyboard(stage)
        old.appear()
        old.move(toWindow: true)
        new.appear()
        XCTAssertFalse(old.hasKeys, "before the system has taken the old one away")
        XCTAssertTrue(new.hasKeys)
        new.move(toWindow: true)
        old.disappear()
        old.move(toWindow: false)
        XCTAssertFalse(old.hasKeys)
        XCTAssertTrue(new.hasKeys, "the old one's going changes nothing")
    }

    func testAKeyboardSlidingAwayKeepsItsKeysUntilAnotherComes() {
        let stage = KeyboardStage()
        let old = Keyboard(stage), new = Keyboard(stage)
        old.appear()
        old.move(toWindow: true)
        old.disappear()
        XCTAssertTrue(old.hasKeys)
        new.appear()
        XCTAssertFalse(old.hasKeys)
    }

    func testComingBackMountsTheKeysOnce() {
        let stage = KeyboardStage()
        let keyboard = Keyboard(stage)
        for _ in 0..<3 {
            keyboard.appear()
            keyboard.move(toWindow: true)
            keyboard.appear()
            keyboard.disappear()
            keyboard.move(toWindow: false)
        }
        XCTAssertTrue(keyboard.hasKeys)
        XCTAssertEqual(keyboard.mounts, 1)
        XCTAssertEqual(stage.keyboards.count, 1)
    }

    func testAnUnannouncedKeyboardWaitsForTheOneOnScreen() {
        let stage = KeyboardStage()
        let shown = Keyboard(stage), stray = Keyboard(stage)
        shown.appear()
        shown.move(toWindow: true)
        stray.move(toWindow: true)
        stray.prepareIfOverlooked()
        XCTAssertTrue(shown.hasKeys)
        XCTAssertFalse(stray.hasKeys)
        shown.disappear()
        XCTAssertFalse(shown.hasKeys)
        XCTAssertTrue(stray.hasKeys, "or it would stay blank")
    }

    func testAKeyboardThatCannotBeSeenHoldsNobodyUp() {
        let edits: [(Keyboard) -> Void] = [{ $0.move(toWindow: false) }, { $0.isHidden = true }]
        for edit in edits {
            let stage = KeyboardStage()
            let gone = Keyboard(stage), stray = Keyboard(stage)
            gone.appear()
            gone.move(toWindow: true)
            edit(gone)
            stray.move(toWindow: true)
            stray.prepareIfOverlooked()
            XCTAssertTrue(stray.hasKeys)
            XCTAssertFalse(gone.hasKeys)
        }
    }

    func testOneThatGaveWayGetsItsKeysBack() {
        let stage = KeyboardStage()
        let first = Keyboard(stage), second = Keyboard(stage)
        first.appear()
        first.move(toWindow: true)
        second.appear()
        second.move(toWindow: true)
        second.disappear()
        XCTAssertTrue(first.hasKeys)
        XCTAssertFalse(second.hasKeys)
    }

    func testAnnouncedKeyboardTakesOverFromAnUnannouncedOneWhenItEntersItsWindow() {
        let stage = KeyboardStage()
        let told = Keyboard(stage), stray = Keyboard(stage)
        told.appear()
        stray.move(toWindow: true)
        stray.prepareIfOverlooked()
        told.move(toWindow: true)
        XCTAssertTrue(told.hasKeys)
        XCTAssertFalse(stray.hasKeys)
    }

    func testAReleasedKeyboardHandsBackToo() {
        let stage = KeyboardStage()
        let first = Keyboard(stage)
        first.appear()
        first.move(toWindow: true)
        var second: Keyboard? = Keyboard(stage)
        second?.appear()
        XCTAssertFalse(first.hasKeys)
        second = nil
        stage.handBack()
        XCTAssertTrue(first.hasKeys)
        XCTAssertEqual(stage.keyboards.count, 1)
    }
}
