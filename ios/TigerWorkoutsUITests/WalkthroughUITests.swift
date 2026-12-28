import XCTest

/// Walks the app the way it gets used and attaches a screenshot at each stop. It is a smoke test
/// first — every step waits for the thing it needs and fails loudly if it is missing — and a
/// visual record second: `xcrun xcresulttool export attachments` pulls the pictures out.
final class WalkthroughUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // The rest-end notification prompt would sit over every walkthrough; one test asks for it.
        app.launchEnvironment["UITEST_NO_PROMPTS"] = "1"
        app.launchEnvironment["UITEST_MUTE"] = "1"
        app.launch()
        // A test that ended mid-session leaves one to resume; start each test from a clean slate.
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
    }

    func testInterruptedSessionIsOfferedNotForced() {
        open("Tabata This")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        sleep(7) // past the lead-in and into the first work slot

        // Killed mid-workout, the way a phone does it.
        app.terminate()
        app.launch()

        let alert = app.alerts["Pick up where you left off?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "reopening after a kill should ask, not throw you back in")
        snap("19 Resume offer")
        tap(alert.buttons["Resume"])

        // It comes back paused, so the time the app was closed is not counted as work.
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5), "a resumed session should be paused")
        snap("20 Resumed, paused")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// An accidental start: the timer's X offers Discard, and nothing lands in History.
    func testDiscardFromTimer() {
        tap(app.tabBars.buttons["History"])
        sleep(1)
        let before = app.cells.count
        tap(app.tabBars.buttons["Workouts"])
        open("Tabata This")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        sleep(7)
        tap(app.buttons["End session"])
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5), "the X should offer Discard, not only Finish and save")
        snap("97 Timer X offers Discard")
        tap(app.buttons["Discard"])
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5), "Discard should close the timer")
        tap(app.tabBars.buttons["History"])
        sleep(1)
        XCTAssertEqual(app.cells.count, before, "a discarded session should not be in History")
        snap("98 History after a discard")
    }

    func testBrowseRunAndFinish() {
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        snap("01 Workouts")
        // The last carousel has to clear the tab bar.
        for _ in 0..<6 { app.swipeUp() }
        snap("01b Workouts, scrolled to the end")
        app.swipeDown()
        app.swipeDown()

        open("Tabata This")
        snap("02 Workout detail")

        // Any exercise on the page opens with its steppers — there is no edit mode to find.
        let firstExercise = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] '20s'")).firstMatch
        if firstExercise.waitForExistence(timeout: 3) {
            firstExercise.tap()
            XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
            snap("03 Exercise sheet")
            app.buttons["Done"].tap()
        }

        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.staticTexts["Get ready"].waitForExistence(timeout: 5))
        snap("04 Lead-in")

        // The five-second lead-in runs out on its own. Tabata's work is on the clock, so Done reads Done early.
        XCTAssertTrue(app.buttons["Done early"].waitForExistence(timeout: 10))
        sleep(2)
        snap("05 Timer")

        openOverview()
        snap("06 Session overview")
        tap(app.buttons["Close"])

        // Out to the home screen: the session carries on in the Dynamic Island.
        XCUIDevice.shared.press(.home)
        sleep(3)
        snap("07 Dynamic Island")
        app.activate()
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 10))

        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        snap("08 Finished")
        app.swipeUp()
        snap("09 Finished, stats")
        // Asked once, on the first finish screen with no bodyweight; later runs never see it.
        let saveWeight = app.buttons["Save"]
        if app.staticTexts["What do you weigh?"].exists && saveWeight.exists {
            snap("09b Bodyweight, asked once")
            saveWeight.tap()
            XCTAssertFalse(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 2))
        }
        tap(app.buttons["Done"])

        tap(app.tabBars.buttons["History"])
        // The week so far sits at the top of History since home went plain (17 Oct 2026).
        XCTAssertTrue(app.descendants(matching: .any)["week-line"].waitForExistence(timeout: 5), "History should open on the week so far")
        snap("10 History")

        // Saved, it is on Mine, one tap to start it: under your own not yet done (pinned on top since
        // 18 Oct 2026), first of the rest once done.
        home()
        open("Tabata This")
        let save = app.buttons["Save to my list"]
        if save.waitForExistence(timeout: 2) { save.tap() }
        home()
        // An earlier walkthrough's copy, "Tabata This (mine)", stands in for the original on Mine.
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start Tabata This'")).firstMatch
        for _ in 0..<6 where !play.waitForExistence(timeout: 2) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(play.waitForExistence(timeout: 5), "a saved workout should be on Mine with a play button")
        snap("10b Home, Mine")

        tap(app.tabBars.buttons["Me"])
        XCTAssertTrue(app.navigationBars["Me"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Last 4 weeks"].waitForExistence(timeout: 5))
        snap("10c Me, profile")
        app.swipeUp()
        snap("10d Me, profile scrolled")

        home()
        tap(play)
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5), "play on home should run the workout straight away")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// The bench is taken: the session carries on with the machine, from here to the end.
    func testSwapWhenTheKitIsBusy() {
        open("Tabata This")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        sleep(7) // past the lead-in, into the first work slot

        // The card on the timer itself, which is what you tap with a machine in front of you.
        // The workout page behind it carries the same name, so take the one actually on screen.
        let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Rowing machine'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        guard let card = cards.allElementsBoundByIndex.first(where: \.isHittable) else {
            return XCTFail("the running exercise should be tappable")
        }
        card.tap()

        let heading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'swap exercise'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "an exercise should offer alternatives")
        snap("24 Alternatives")
        let alternative = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Assault bike'")).firstMatch
        XCTAssertTrue(alternative.waitForExistence(timeout: 3), "the rower should offer other cardio")
        alternative.tap()

        // The swap lands on the timer: the card now names what is actually being done.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Assault bike'")).firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        snap("25 After the swap")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// Taps blocks open one at a time, scrolling down, until one shows its set grid.
    private func openBlockWithSetGrid() -> XCUIElement {
        let grid = app.descendants(matching: .any)["set-grid"].firstMatch
        for _ in 0..<6 where !grid.exists {
            let headers = app.buttons.matching(identifier: "block-header")
            for i in 0..<headers.count where !grid.exists {
                let h = headers.element(boundBy: i)
                if h.isHittable { h.tap(); _ = grid.waitForExistence(timeout: 1) }
            }
            if !grid.exists { app.swipeUp(velocity: .slow) }
        }
        for _ in 0..<6 where !(grid.exists && grid.isHittable) { app.swipeUp(velocity: .slow) }
        return grid
    }

    /// One exercise for sets is a grid: on the workout page a row per set, on the timer a tick per set.
    func testStraightSets() {
        open("Iron Base · Whole Body A")
        // The set grid is an editing control: it shows once its block is tapped open (Nick, 1 Nov 2026).
        XCTAssertFalse(app.descendants(matching: .any)["set-grid"].exists, "the page reads plain until a block is opened")
        XCTAssertTrue(app.buttons["block-grip"].firstMatch.exists, "the reorder grip shows while reading")
        let grid = openBlockWithSetGrid()
        XCTAssertTrue(grid.waitForExistence(timeout: 5), "a one-exercise block should show its sets")
        snap("31 Set grid on the workout page")
        let sets = app.buttons["Sets, more"]
        for _ in 0..<4 where !(sets.exists && sets.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(sets.exists, "the set count is a stepper under the grid")
        snap("31b Sets stepper and add chips")
        for _ in 0..<6 where !app.buttons["block-done"].isHittable { app.swipeDown(velocity: .slow) }
        tap(app.buttons["block-done"])
        XCTAssertFalse(grid.exists, "Done closes the block again")
        for _ in 0..<6 where !app.buttons["Start workout"].isHittable { app.swipeDown(velocity: .slow) }

        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        // Skip through the warm-up and the first block to the Pull block's gate.
        let startPull = app.buttons["Start Pull"]
        for _ in 0..<60 where !startPull.exists {
            let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
            if start.exists, start.isHittable {
                start.tap()
            } else if app.buttons["Skip"].exists {
                app.buttons["Skip"].tap()
            }
        }
        tap(startPull)
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 5), "the timer should show the sets")
        snap("32 Set grid on the timer")

        tap(app.buttons["Tick set 1"])
        XCTAssertTrue(app.buttons["Un-tick set 1"].waitForExistence(timeout: 5), "a ticked set shows as done")
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 3), "the rest between sets counts down")
        snap("33 Rest between sets")

        // Starting before the rest runs out: the tick on set 2 ends the rest and logs the set.
        tap(app.buttons["Tick set 2"])
        XCTAssertTrue(app.buttons["Un-tick set 2"].waitForExistence(timeout: 5), "ticking the next set during the rest should log it")
        snap("34 Set 2 ticked during the rest")

        // A done set is corrected in place: a tap on its line opens it, still ticked.
        tap(app.buttons["done-set-2"])
        let more = app.buttons["Set 2 load, more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "a tap on a done set should open it to correct")
        more.tap()
        XCTAssertTrue(app.buttons["Un-tick set 2"].exists, "a corrected set stays ticked")
        snap("34b Done set 2 open for correction")

        tap(app.buttons["Un-tick set 1"])
        XCTAssertTrue(app.buttons["Set 1 load, more"].waitForExistence(timeout: 5), "an un-ticked set can be changed")
        snap("35 Set un-ticked to fix its weight")

        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        // The finish screen has the sets too, with the editor History has.
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        let edit = app.buttons["edit-sets"]
        for _ in 0..<6 where !(edit.exists && edit.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertEqual(edit.label, "Edit")
        snap("35b Finish screen, Sets card")
        edit.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'add-set-'")).firstMatch.waitForExistence(timeout: 5), "Edit should open the set editor")
        snap("35c Finish screen, sets being edited")
        tap(app.buttons["edit-sets"])
        let done = app.buttons["Done"]
        for _ in 0..<10 where !(done.exists && done.isHittable) { app.swipeUp() }
        tap(app.buttons["Done"])
    }

    /// At a block's gate, Previous step takes back a stray Done; mid-block, the X ends the block in
    /// one tap and parks at the next gate.
    func testGateBackAndEndBlock() {
        open("Iron Base · Whole Body A")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        let gate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
        for _ in 0..<60 where !(gate.exists && gate.isHittable) {
            if app.buttons["Skip"].exists { app.buttons["Skip"].tap() }
        }
        XCTAssertTrue(gate.waitForExistence(timeout: 5), "the session should reach a block's gate")
        XCTAssertTrue(app.buttons["Previous step"].isHittable, "the gate should offer Previous step")
        snap("32a Gate with Previous step")
        let name = gate.label
        tap(gate)
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        tap(app.buttons["End session"])
        let end = app.buttons["End this block"]
        XCTAssertTrue(end.waitForExistence(timeout: 5), "a running block can be ended from the X")
        snap("32b End this block")
        end.tap()
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout' AND label != %@", name)).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5), "ending the block should park at the next gate")
        snap("32c Next gate after ending a block")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// A program's rule on the finish screen, as on the web's result sheet: Made it / Missed on
    /// each lift it reads, and "Next time" with the load it makes of the session.
    func testMadeItOnTheFinishScreen() {
        open("Iron Base · Whole Body A")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        let startBlock = app.buttons["Start Squat and press"]
        for _ in 0..<60 where !startBlock.exists {
            if app.buttons["Skip"].exists { app.buttons["Skip"].tap() } else { sleep(1) }
        }
        tap(startBlock)
        // The goblet squats of round 1, logged.
        tap(app.buttons["Done"])
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        let missed = app.buttons["made-it-no"].firstMatch
        for _ in 0..<6 where !(missed.exists && missed.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(missed.waitForExistence(timeout: 5), "a lift the program's rule reads gets Made it / Missed")
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Goblet squat' AND label CONTAINS 'kg'")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5), "Next time shows the load the rule makes of it")
        snap("57 Finish, Made it and Next time")
        missed.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'repeat the weight'")).firstMatch.waitForExistence(timeout: 5), "Missed repeats the weight")
        snap("58 Finish, Missed repeats the weight")
        let done = app.buttons["Done"]
        for _ in 0..<4 where !(done.exists && done.isHittable) { app.swipeUp() }
        tap(done)
    }

    /// Logging in the gym: last time's set in one tap, ±15 s on the rest, and the header racing the
    /// last session of the same workout.
    func testGymLogging() {
        app.terminate()
        app.launchArguments = ["-seedPace"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        open("Iron Base · Whole Body A")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        let startPull = app.buttons["Start Pull"]
        for _ in 0..<60 where !startPull.exists {
            let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
            if start.exists, start.isHittable {
                start.tap()
            } else if app.buttons["Skip"].exists {
                app.buttons["Skip"].tap()
            }
        }
        tap(startPull)
        // Tones off from the ⋯ menu, then back on so later walks keep them.
        tap(app.buttons["Session menu"])
        tap(app.buttons["Mute tones"])
        tap(app.buttons["Session menu"])
        XCTAssertTrue(app.buttons["Unmute tones"].waitForExistence(timeout: 3), "the menu should show tones are off")
        snap("36a Tones muted on the timer")
        tap(app.buttons["Unmute tones"])
        let useLast = app.buttons["Use last time for set 1"]
        XCTAssertTrue(useLast.waitForExistence(timeout: 5), "a set with a last time should offer it")
        snap("37 Last time on each set")
        useLast.tap()
        snap("38 Last time copied into set 1")

        tap(app.buttons["Tick set 1"])
        let more = app.buttons["15 seconds more rest"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "a rest should take ±15 s")
        more.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ghost"].waitForExistence(timeout: 5), "a timed last session should be raced")
        snap("39 Rest with ±15 s, racing last time")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])

        // A fresh launch rather than navigating back: the seed is back to the only timed Cindy.
        app.terminate()
        app.launch()
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        open("Cindy")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.descendants(matching: .any)["cap-left"].waitForExistence(timeout: 12))
        // Review D17: Cindy's round of plain reps is one card with one button.
        XCTAssertTrue(app.descendants(matching: .any)["round-card"].firstMatch.waitForExistence(timeout: 5), "a round of plain reps should be one card")
        snap("40 Cindy's round on one card")
        tap(app.buttons["Round 1 done"])
        XCTAssertTrue(app.descendants(matching: .any)["ghost"].waitForExistence(timeout: 5), "round 1 should be raced against last time")
        snap("41 Round 1 against last time")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// Pull to refresh on home springs back to the top once the sync is done (#155).
    func testPullToRefreshSpringsBack() {
        app.terminate()
        app.launchArguments = ["-slowSync", "-seedLogbook", "-seedLoads"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        let pill = app.buttons["Discover"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        sleep(2) // the launch sync
        let top = pill.frame.minY
        for (pass, list) in ["Mine", "Discover", "Mine"].enumerated() {
            tap(app.buttons[list].firstMatch)
            sleep(1)
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 350)))
            sleep(4)
            snap("PTR \(pass) \(list) after refresh")
            XCTAssertEqual(pill.frame.minY, top, accuracy: 2, "\(list): the list should spring back to the top after the refresh")
        }
    }

    /// An AMRAP runs against its cap, and the timer says how much of it is left.
    func testCapClock() {
        open("Cindy")
        tap(app.buttons["Start workout"])
        let cap = app.descendants(matching: .any)["cap-left"].firstMatch
        XCTAssertTrue(cap.waitForExistence(timeout: 12), "a capped block should show the time left on it")
        // Review D17: the whole round on one card, each exercise with its clip, and one button.
        XCTAssertTrue(app.descendants(matching: .any)["round-card"].firstMatch.waitForExistence(timeout: 5), "a round of plain reps should be one card")
        XCTAssertTrue(app.descendants(matching: .any)["round-row-2"].firstMatch.exists, "every exercise of the round should be on the card")
        snap("36 Cap clock on an AMRAP")
        tap(app.buttons["Round 1 done"])
        XCTAssertTrue(app.buttons["Round 2 done"].waitForExistence(timeout: 5), "one tap should finish the round")
        snap("36b Round 2 on the round card")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
    }

    /// EMOM work counts down its minute, and its big button logs the set; Previous step undoes a
    /// stray tap; a finished session can be discarded, which asks first.
    func testEmomPreviousAndDiscard() {
        open("EMOM 10: 5 burpees")
        tap(app.buttons["Start workout"])
        let minute = app.descendants(matching: .any)["cap-left"].firstMatch
        XCTAssertTrue(minute.waitForExistence(timeout: 12), "EMOM work should show the time left in the minute")
        XCTAssertTrue(minute.label.contains("left in the minute"))
        snap("37 EMOM minute clock")
        tap(app.buttons["Round 1 done"])
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 5))
        tap(app.buttons["Previous step"])
        XCTAssertTrue(minute.waitForExistence(timeout: 5), "Previous step should go back to the set")
        snap("38 Previous step, back on the set")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        let discard = app.buttons["discard-workout"]
        for _ in 0..<6 where !(discard.exists && discard.isHittable) { app.swipeUp() }
        snap("39 Finish, Discard workout")
        tap(discard)
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Discard workout' AND identifier != 'discard-workout'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Discard should ask first")
        snap("40 Discard, asked first")
        confirm.tap()
        XCTAssertFalse(app.staticTexts["Workout saved"].waitForExistence(timeout: 3))
    }

    /// The workout page reads plain until Edit (Nick, 18 Oct 2026); in edit mode drag, remove and
    /// add, and Done goes back to reading.
    func testEditOnTheWorkoutPage() {
        open("Tabata This")
        let rower = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Rowing machine'")).firstMatch
        let rest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Rest'")).firstMatch
        XCTAssertTrue(rower.waitForExistence(timeout: 5))
        XCTAssertLessThan(rower.frame.minY, rest.frame.minY)
        XCTAssertFalse(app.buttons["Add exercise"].exists, "no editing controls until a block is opened")
        XCTAssertFalse(app.navigationBars["Tabata This"].buttons["Edit"].exists, "there is no page-wide Edit (Nick, 1 Nov 2026)")
        XCTAssertTrue(app.buttons["block-grip"].firstMatch.exists, "the reorder grip shows while reading")
        XCTAssertFalse(app.staticTexts["Hold and drag to move a step or a whole block · swipe to remove · tap to change"].exists, "the drag hint is gone")
        snap("21 Workout page, reading")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Row'")).firstMatch)
        XCTAssertTrue(app.buttons["block-done"].waitForExistence(timeout: 5), "a tap on a header opens that block, with a Done")
        XCTAssertEqual(app.buttons.matching(identifier: "block-done").count, 1, "only that block opens")
        snap("21b Workout page, one block open")

        // Hold and drag the rest above the rower.
        // The page opens with these rows at the bottom, right above the Start bar. A drag that
        // starts there makes the list auto-scroll under the finger, so where it drops depended on
        // how tall the rows above had come out and how fast the run was: the flake. Scroll them
        // to the middle first.
        centre([rower, rest])
        drag(rest, onto: rower)
        updateIfAsked()
        // The first edit swaps the catalogue workout for a copy with fresh ids, so every row is
        // replaced and animates in; read the order once that settles rather than after a fixed wait.
        waitFor("dragging should reorder in place") { rest.frame.minY < rower.frame.minY }

        // A catalogue workout is never written over: the first edit silently makes it yours.
        XCTAssertTrue(app.navigationBars["Tabata This (mine)"].waitForExistence(timeout: 5))
        snap("22 Reordered, now my copy")

        // Add straight from the page.
        tap(app.buttons["Add exercise"].firstMatch)
        let search = app.searchFields["Exercise"]
        tap(search)
        search.typeText("Kettlebell swing")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swing'")).firstMatch)
        let swing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swing'")).firstMatch
        XCTAssertTrue(swing.waitForExistence(timeout: 5), "an added exercise should appear on the page")

        // Swipe it away again.
        swing.swipeLeft()
        tap(app.buttons["Delete"])
        XCTAssertFalse(swing.waitForExistence(timeout: 2))
        snap("23 My copy, edited")

        // Done goes back to reading.
        tap(app.buttons["block-done"])
        XCTAssertFalse(app.buttons["Add exercise"].waitForExistence(timeout: 2), "Done puts the editing controls away")

        // Every run made another "Tabata This (mine)", and once enough of them filled the search
        // results, open("Tabata This") in a later test landed on one with its rest moved first.
        tap(app.navigationBars["Tabata This (mine)"].buttons["More"])
        tap(app.buttons["Delete workout"])
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5), "deleting the copy should go back")
    }

    /// Hold an exercise on the workout page, or tap it, to duplicate it (Priyanka via Nick, 25 Dec
    /// 2026): the copy sits right after it. A workout done before asks who the change is for first.
    func testDuplicateAnExercise() {
        app.terminate()
        app.launchArguments = ["-seedWeekOne"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        open("Hip thrust focus week 1")

        let thrusts = app.buttons.matching(NSPredicate(format: "label CONTAINS 'last time 100 × 8, 110 × 4 (×2), 115 × 1'"))
        XCTAssertTrue(thrusts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(thrusts.count, 1)
        centre([thrusts.firstMatch])
        thrusts.firstMatch.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["duplicate-step"].waitForExistence(timeout: 5), "holding an exercise offers Duplicate")
        snap("85 Hold an exercise: Duplicate")
        tap(app.buttons["duplicate-step"])
        tap(app.buttons["scope-once"].firstMatch)
        let name = NSPredicate(format: "label BEGINSWITH[c] 'Barbell hip thrust' OR label BEGINSWITH[c] 'Hip thrust,'")
        waitFor("the copy sits on the page") { self.app.buttons.matching(name).count == 2 }
        snap("86 Duplicated from the hold")

        // The same from the exercise's own sheet; the answer above holds for the visit.
        tap(app.buttons.matching(name).firstMatch)
        let button = app.buttons["sheet-duplicate"]
        for _ in 0..<6 where !(button.exists && button.isHittable) { app.swipeUp(velocity: .slow) }
        snap("87 Exercise sheet with Duplicate")
        tap(button)
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5), "a duplicate can be undone")
        snap("88 Duplicated from the sheet")
        tap(app.buttons["Undo"])
        waitFor("Undo takes the copy away") { self.app.buttons.matching(name).count == 2 }
    }

    /// Holding a block's header opens the reorder view, where the block moves as one card; the
    /// header row itself never lifts alone. A tap still opens its rounds and rest, and a one-time
    /// tip says how (specs/blocks-compact-and-drag.md, TW-042).
    func testHoldHeaderOpensReorder() {
        open("Tabata This")
        let tip = app.staticTexts["Hold a block's header to reorder blocks"]
        XCTAssertFalse(tip.waitForExistence(timeout: 2), "there is no drag tip (Nick, 18 Oct 2026)")

        let squat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Squat'")).firstMatch
        let pullup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Pull-up'")).firstMatch
        let pullStep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Pull-up'")).firstMatch
        XCTAssertTrue(squat.waitForExistence(timeout: 5))
        reveal(pullup)
        centre([squat, pullup])
        snap("24b Block headers with grips")

        // A tap opens the block; a tap on the open block's header is its rounds and rest.
        tap(pullup)
        XCTAssertTrue(app.buttons["block-done"].waitForExistence(timeout: 5), "a first tap opens the block for editing")
        tap(pullup)
        XCTAssertTrue(app.navigationBars["Block"].waitForExistence(timeout: 5), "a tap on an open block's header opens its rounds and rest")
        tap(app.navigationBars["Block"].buttons["Done"])
        XCTAssertFalse(app.navigationBars["Block"].waitForExistence(timeout: 2))

        // A hold opens the reorder view and lifts nothing in the editor.
        pullup.press(forDuration: 1.0)
        XCTAssertTrue(app.navigationBars["Reorder blocks"].waitForExistence(timeout: 5), "holding a header opens the reorder view")
        XCTAssertFalse(app.navigationBars["Block"].exists, "the hold does not also open rounds and rest")
        snap("24c Hold opened Reorder blocks")
        tap(app.navigationBars["Reorder blocks"].buttons["Cancel"])
        XCTAssertTrue(app.navigationBars["Tabata This"].waitForExistence(timeout: 5), "the hold changed nothing, so no copy was made")
        XCTAssertLessThan(squat.frame.minY, pullup.frame.minY, "the header did not move on its own")

        // In the reorder view the block moves as one card, its steps with it.
        pullup.press(forDuration: 1.0)
        XCTAssertTrue(app.navigationBars["Reorder blocks"].waitForExistence(timeout: 5))
        let squatCard = card("Tabata Squat")
        let pullCard = card("Tabata Pull-up")
        XCTAssertTrue(pullCard.waitForExistence(timeout: 5))
        reorder("Tabata Pull-up", above: squatCard)
        waitFor("the Pull-up card moves above Squat") { pullCard.frame.minY < squatCard.frame.minY }
        tap(app.navigationBars["Reorder blocks"].buttons["Done"])
        updateIfAsked()
        XCTAssertTrue(app.navigationBars["Tabata This (mine)"].waitForExistence(timeout: 5), "the reorder saves as a copy")
        reveal(pullup)
        XCTAssertTrue(pullStep.waitForExistence(timeout: 5))
        waitFor("the Pull-up block now comes before Squat") { pullup.frame.minY < squat.frame.minY }
        XCTAssertTrue(pullup.frame.minY < pullStep.frame.minY && pullStep.frame.minY < squat.frame.minY, "the Pull-up step moves with its header")
        snap("24c2 Block moved with its steps")

        tap(app.navigationBars["Tabata This (mine)"].buttons["More"])
        tap(app.buttons["Delete workout"])
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5), "deleting the copy should go back")

    }

    /// The grip opens the reorder view: every block one card, dragged by its reorder control, Done
    /// applies it with each block's steps (TW-026). Mid-session the running block's card is fixed
    /// and a card dropped above it lands right after it, with a line that says so (TW-034).
    func testBlockReorderView() {
        open("Tabata This")
        XCTAssertTrue(app.buttons["block-grip"].firstMatch.waitForExistence(timeout: 5), "the grip shows while reading")
        tap(app.buttons["block-grip"].firstMatch)
        XCTAssertTrue(app.navigationBars["Reorder blocks"].waitForExistence(timeout: 5))
        let squatCard = card("Tabata Squat")
        let pullCard = card("Tabata Pull-up")
        XCTAssertTrue(pullCard.waitForExistence(timeout: 5))
        snap("24d Reorder blocks")
        reorder("Tabata Pull-up", above: squatCard)
        waitFor("the Pull-up card moves above Squat") { pullCard.frame.minY < squatCard.frame.minY }
        snap("24e Reorder blocks, Pull-up moved up")
        tap(app.navigationBars["Reorder blocks"].buttons["Done"])
        updateIfAsked()

        let squat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Squat'")).firstMatch
        let pullup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Pull-up'")).firstMatch
        let pullStep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Pull-up'")).firstMatch
        XCTAssertTrue(app.navigationBars["Tabata This (mine)"].waitForExistence(timeout: 5), "the reorder saves as a copy")
        reveal(pullup)
        XCTAssertTrue(pullStep.waitForExistence(timeout: 5))
        XCTAssertTrue(pullup.frame.minY < pullStep.frame.minY, "the Pull-up step moves with its header")
        if squat.exists { XCTAssertTrue(pullStep.frame.minY < squat.frame.minY, "Pull-up and its step now come before Squat") }

        // Mid-session: past the count-in the first block is running and fixed at the top.
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        tap(app.buttons["Skip"])
        openOverview()
        tap(app.buttons["block-grip"].firstMatch)
        XCTAssertTrue(app.navigationBars["Reorder blocks"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["fixed-cards"].waitForExistence(timeout: 5), "the running block sits fixed above the list")
        let running = card("Tabata Row")
        XCTAssertEqual(running.buttons.count, 0, "the running block cannot be dragged")
        let last = card("Tabata Sit-up")
        reorder("Tabata Sit-up", above: running, at: 0.3)
        XCTAssertTrue(app.staticTexts["Moved to next — done and current blocks stay put"].waitForExistence(timeout: 5))
        snap("24f Reorder mid-session, clamped after the running block")
        waitFor("the card lands right after the running block") { last.frame.minY > running.frame.minY && last.frame.minY < running.frame.maxY + 10 }
        tap(app.navigationBars["Reorder blocks"].buttons["Done"])

        // Holding a header on the Session sheet opens the same view, the running block fixed.
        let sitHeader = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tabata Sit-up,'")).firstMatch
        XCTAssertTrue(sitHeader.waitForExistence(timeout: 5))
        reveal(sitHeader)
        sitHeader.press(forDuration: 1.0)
        XCTAssertTrue(app.navigationBars["Reorder blocks"].waitForExistence(timeout: 5), "holding a header on the Session sheet opens the reorder view")
        XCTAssertTrue(app.descendants(matching: .any)["fixed-cards"].waitForExistence(timeout: 5), "the running block sits fixed above the list")
        snap("24g Session sheet, hold opened Reorder blocks")
        tap(app.navigationBars["Reorder blocks"].buttons["Done"])
        tap(app.buttons["Close"])
        tap(app.buttons["End session"])
        tap(app.buttons["Discard"])

        tap(app.navigationBars["Tabata This (mine)"].buttons["More"])
        tap(app.buttons["Delete workout"])
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5))
    }

    /// A card in the reorder view, by its block's name; a card reads "name, detail, time".
    private func card(_ name: String) -> XCUIElement {
        reorderCells.containing(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    /// The reorder sheet's own cells; the screen under the sheet has cells too.
    private var reorderCells: XCUIElementQuery {
        app.collectionViews["reorder-list"].cells
    }

    /// Drags a card by its reorder control onto the top edge of another, holding at both ends.
    private func reorder(_ name: String, above target: XCUIElement, at edge: CGFloat = 0) {
        let handle = app.collectionViews["reorder-list"].buttons["Reorder \(name)"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "missing reorder control on \(name)")
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: edge)),
                   withVelocity: .slow, thenHoldForDuration: 0.6)
    }

    func testWriteAWorkout() {
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        tap(app.buttons["New workout"])
        // New workout opens the workout screen itself, asking for a name first.
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        snap("11 New workout")
        tap(name)
        name.typeText("Swings and sprints")
        // A new workout opens in edit mode, so the screen has a Done of its own under the sheet.
        tap(app.navigationBars["Workout"].buttons["Done"])
        XCTAssertTrue(app.navigationBars["Swings and sprints"].waitForExistence(timeout: 5))
        // Nothing to run yet, so nothing to start.
        XCTAssertFalse(app.buttons["Start workout"].exists, "an empty workout should not offer Start")
        snap("11b New workout, named, empty")

        // A new workout's Block 1 is open already, so Add exercise is offered without a tap on its
        // header (Nick, 15 Nov 2026: with it shut, Add block was the only button).
        XCTAssertTrue(app.buttons["Add exercise"].firstMatch.waitForExistence(timeout: 5), "Block 1 of a new workout should be open")
        tap(app.buttons["Add exercise"].firstMatch)
        XCTAssertTrue(app.navigationBars["Add exercise"].waitForExistence(timeout: 5))
        snap("12 Exercise picker")
        let search = app.searchFields["Exercise"]
        tap(search)
        search.typeText("Kettlebell swing")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swing'")).firstMatch)

        let swing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swing'")).firstMatch
        XCTAssertTrue(swing.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 3), "one exercise is enough to start")
        snap("13 Workout screen with an exercise")

        tap(swing)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'How long or how many'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Step"].waitForExistence(timeout: 5))
        snap("14 Step editor")
        tap(app.navigationBars["Step"].buttons["Done"])
        tap(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH[c] 'Kettlebell swing'")).buttons["Done"].firstMatch)

        // Saved as a draft already; Save keeps it, and back without Save asks first.
        tap(app.buttons["save-workout"])
        XCTAssertTrue(app.descendants(matching: .any)["saved-toast"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["save-workout"].exists, "kept: no Save, and back no longer asks")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Start Swings and sprints"].waitForExistence(timeout: 5), "a saved workout should appear under Mine")
        snap("15 Workouts with Mine")
    }

    /// Priyanka, 14 Nov 2026 (TestFlight): a workout built from New workout could not be saved — no
    /// Save, the bookmark did nothing and back lost it. Built the way she did: a second block with
    /// the exercises in it, the first block left empty.
    func testNewWorkoutWithAnEmptyBlockIsKept() {
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        tap(app.buttons["New workout"])
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        tap(name)
        let title = "Glutes \(Int(Date().timeIntervalSince1970) % 100_000)"
        name.typeText(title)
        tap(app.navigationBars["Workout"].buttons["Done"])
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))

        tap(app.buttons["Add block"])
        tap(app.buttons["Add exercise"].firstMatch)
        let search = app.searchFields["Exercise"]
        tap(search)
        search.typeText("Kettlebell swing")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swing'")).firstMatch)
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["save-workout"].exists, "a new workout has a Save")
        snap("11c New workout, exercise in block 2")

        // Back asks; Discard would delete the autosaved draft, Save keeps it.
        tap(app.buttons["new-back"])
        XCTAssertTrue(app.buttons["leave-save"].firstMatch.waitForExistence(timeout: 5))
        snap("11c2 Save this workout?")
        tap(app.buttons["leave-save"].firstMatch)
        XCTAssertTrue(app.buttons["Start \(title)"].waitForExistence(timeout: 5), "a new workout with an exercise should be kept in Mine")
        snap("11d Kept in Mine")
    }

    /// Priyanka's week-1 workout: every set last time on its row, today's one line with the reason
    /// behind a tap, the last block clear of the Start bar, and Duplicate → week 2.
    func testWorkoutPageWeekOne() {
        app.terminate()
        app.launchArguments = ["-seedWeekOne"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        open("Hip thrust focus week 1")
        let thrust = app.buttons.matching(NSPredicate(format: "label CONTAINS 'last time 100 × 8, 110 × 4 (×2), 115 × 1'")).firstMatch
        XCTAssertTrue(thrust.waitForExistence(timeout: 5), "last time lists every set, in order")
        let today = app.buttons["today-target"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(today.label.hasPrefix("Today: "), today.label)
        XCTAssertFalse(app.descendants(matching: .any)["today-why"].exists, "the reasoning waits for a tap")
        snap("81 Workout page, week 1")
        tap(today)
        XCTAssertTrue(app.descendants(matching: .any)["today-why"].waitForExistence(timeout: 3))
        snap("81b Today, opened")

        // The last block's last row scrolls clear of the Start bar.
        let plank = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plank'")).firstMatch
        for _ in 0..<6 { app.swipeUp() }
        XCTAssertTrue(plank.exists && plank.isHittable, "the last exercise should be reachable")
        XCTAssertLessThan(plank.frame.maxY, app.buttons["Start workout"].frame.minY, "nothing hides behind Start")
        snap("82 Workout page, scrolled to the end")

        tap(app.navigationBars["Hip thrust focus week 1"].buttons["More"])
        tap(app.buttons["Duplicate"])
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Hip thrust focus week 2")
        snap("83 Duplicate, named week 2")
        tap(app.navigationBars["Workout"].buttons["Done"])
        XCTAssertTrue(app.navigationBars["Hip thrust focus week 2"].waitForExistence(timeout: 5))
        snap("84 Week 2")

        // The original stays; the copy goes again so runs do not pile up.
        tap(app.navigationBars["Hip thrust focus week 2"].buttons["More"])
        tap(app.buttons["Delete workout"])
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hip thrust focus week 1'")).firstMatch.waitForExistence(timeout: 5), "the original is still there")
    }

    func testSettingsAndHealth() {
        tap(app.tabBars.buttons["Me"])
        XCTAssertTrue(app.navigationBars["Me"].waitForExistence(timeout: 5))
        snap("16 Me")
        for _ in 0..<4 where !(app.buttons["Settings"].exists && app.buttons["Settings"].isHittable) { app.swipeUp() }
        snap("16a Me, scrolled")
        // The exercise logbook opens from Me as well as from History.
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Exercises'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Exercises"].waitForExistence(timeout: 5))
        app.navigationBars["Exercises"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Me"].waitForExistence(timeout: 5))
        tap(app.buttons["Settings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // Test-build lines stay out of sight until a long press on Version (review U16).
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Haptic engine")).firstMatch.exists)
        tap(app.buttons["Test buzz"])
        snap("16b Settings")

        let health = app.switches["Apple Health"]
        // Below the suggestions section: scroll it into view.
        for _ in 0..<4 where !(health.exists && health.isHittable) { app.swipeUp() }
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        // A SwiftUI toggle flips on its knob, not on the middle of the row, which is the label.
        let knob = health.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        // An earlier run can leave it on; start from off so the tap asks.
        if (health.value as? String) == "1" { knob.tap(); sleep(1) }
        knob.tap()
        // The permission sheet is the system's, presented over the app. If it does not come up,
        // the switch goes back off and the row under it has to say why.
        sleep(4)
        snap("17 Health permission")
        // A simulator that has not been asked before keeps the sheet up over Settings until it is
        // answered, and the rows below stay out of reach. Don't Allow is followed by a note to OK.
        let deny = app.buttons["UIA.Health.DoNotAllow.Button"]
        if deny.exists {
            deny.tap()
            tap(app.alerts["Health Access"].buttons["OK"])
            sleep(1)
        }
        if (health.value as? String) == "0" {
            XCTAssertTrue(app.descendants(matching: .any)["health-error"].exists, "Health turned itself off without saying why")
        }
        // Only a signed build carries the entitlement; CI builds unsigned and says so.
        if ProcessInfo.processInfo.environment["UNSIGNED_BUILD"] != "1" {
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'entitlement'")).firstMatch.exists,
                           "HealthKit refused for want of the entitlement")
        }
        // App Review looks for these inside the app.
        let privacy = app.buttons["privacy-link"]
        for _ in 0..<4 where !(privacy.exists && privacy.isHittable) { app.swipeUp() }
        XCTAssertTrue(privacy.exists)
        XCTAssertTrue(app.buttons["support-link"].exists)
        // The simulator has no haptic hardware, and the row says so rather than staying quiet.
        app.descendants(matching: .any)["version"].press(forDuration: 1)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "not on this device")).firstMatch.waitForExistence(timeout: 5))
        snap("16c Settings, test-build lines")
    }

    func testLockScreen() {
        open("Tabata This")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.staticTexts["Get ready"].waitForExistence(timeout: 5))
        // The simulator has no public lock API; this private selector is the usual test-only way in.
        let lock = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: lock) else { return }

        XCUIDevice.shared.perform(lock)
        sleep(1)
        XCUIDevice.shared.perform(lock) // wakes to the Lock Screen without unlocking
        // First activity from an app asks permission on the Lock Screen itself.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }

        // Five seconds of lead-in and twenty of work: by 29 s the card must have moved on to the
        // first rest, with the phone locked the whole time.
        sleep(29)
        XCUIDevice.shared.perform(lock)
        sleep(1)
        XCUIDevice.shared.perform(lock)
        sleep(2)
        snap("18 Lock Screen, after a transition while locked")
    }

    /// The card's buttons, with the phone locked: Done on a set, then +15 s and Skip on the rest.
    /// A lifting block, because its sets wait for Done and its rests are long enough for the
    /// Lock Screen to be read between taps.
    func testLockScreenControls() {
        open("Iron Base · Whole Body A")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        let startPull = app.buttons["Start Pull"]
        for _ in 0..<60 where !startPull.exists {
            let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
            if start.exists, start.isHittable {
                start.tap()
            } else if app.buttons["Skip"].exists {
                app.buttons["Skip"].tap()
            }
        }
        tap(startPull)
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 5))

        let lock = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: lock) else { return }
        XCUIDevice.shared.perform(lock)
        sleep(1)
        XCUIDevice.shared.perform(lock)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "Always Allow"] where springboard.buttons[label].waitForExistence(timeout: 2) {
            springboard.buttons[label].tap()
        }

        let done = springboard.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the card should offer Done on a set")
        snap("18b Lock Screen, Done on a set")
        done.tap()
        let more = springboard.buttons["+15 s"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), "Done on the card should move the session on to the rest")
        sleep(1) // let the card finish its transition
        snap("18c Lock Screen, rest with +15 s and Skip")
        more.tap()
        sleep(2)
        snap("18d Lock Screen, 15 s added")
        tap(springboard.buttons["Skip rest"])
        XCTAssertTrue(done.waitForExistence(timeout: 10), "Skip rest should start the next set")
        snap("18e Lock Screen, rest skipped")
    }

    /// The Up next widget's tap: a workout link on a cold launch, before the catalogue has loaded,
    /// still lands on that workout's page with Start on it.
    func testWorkoutLinkOnColdLaunch() {
        app.terminate()
        app.open(URL(string: "tigerworkouts://w/proto-tabata-this")!)
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 15), "a workout link should open that workout")
        XCTAssertTrue(app.staticTexts["Tabata This"].exists || app.navigationBars.staticTexts["Tabata This"].exists
                      || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Tabata This'")).firstMatch.exists)
        snap("37 Workout opened from a link on a cold launch")
    }

    /// ⋯ → Share: a catalogue workout's link goes straight to the share sheet; your own private one
    /// needs an account first, since its link opens from the server.
    func testShareAWorkout() {
        app.terminate()
        app.open(URL(string: "tigerworkouts://w/proto-tabata-this")!)
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 15))
        tap(app.buttons["More"])
        snap("37b Workout menu with Share")
        tap(app.buttons["share-workout"])
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 2),
                      "Share should open the share sheet")
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "the sheet offers Copy")
        sleep(3)
        XCTAssertTrue(copy.isHittable, "the sheet is on screen, not only in the tree")
        snap("37c Share sheet with the workout link")

        app.terminate()
        app.launchArguments = ["-seedWeekOne"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        open("Hip thrust focus week 1")
        tap(app.navigationBars["Hip thrust focus week 1"].buttons["More"])
        tap(app.buttons["share-workout"])
        XCTAssertTrue(app.alerts.staticTexts["Sign in from Me to share your own workouts."].waitForExistence(timeout: 5))
        snap("37d Sharing your own workout, signed out")
        tap(app.alerts.buttons["OK"])
    }

    /// The logbook: History → Exercises → one lift's chart, records and sessions; then the same
    /// screen from a session's exercise row.
    func testLogbook() {
        app.terminate()
        app.launchArguments = ["-seedLogbook"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        tap(app.tabBars.buttons["History"])
        tap(app.navigationBars["History"].buttons["Exercises"])
        XCTAssertTrue(app.navigationBars["Exercises"].waitForExistence(timeout: 5))
        snap("26 Exercises")

        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Barbell bench press'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Best est. 1RM"].waitForExistence(timeout: 5), "a lift should show its records")
        // The session card is a link, so its PR tag is read as part of the link's label.
        let pr = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'personal record'")).firstMatch
        XCTAssertTrue(pr.waitForExistence(timeout: 3), "a set that beat a record should be marked")
        snap("27 Exercise history")
        app.swipeUp()
        snap("28 Exercise history, sessions")

        // A session's exercise row opens the same logbook.
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(app.navigationBars.buttons.element(boundBy: 0))
        // Sessions other walkthroughs logged today sit above the seeded ones; scroll down to it.
        let heavy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Heavy singles'")).firstMatch
        for _ in 0..<8 where !(heavy.exists && heavy.isHittable) { app.swipeUp() }
        tap(heavy)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Barbell bench press'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Best est. 1RM"].waitForExistence(timeout: 5))

        // Timed work shows what exists: top speed and sessions.
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(app.navigationBars["History"].buttons["Exercises"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Treadmill sprints'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Top speed"].waitForExistence(timeout: 5))
        snap("29 Timed exercise history")
    }

    /// My equipment clears and stays clear; training maxes list every % TM lift.
    func testClearEquipmentAndMaxes() {
        tap(app.tabBars.buttons["Me"])
        for _ in 0..<4 where !(app.buttons["Settings"].exists && app.buttons["Settings"].isHittable) { app.swipeUp() }
        tap(app.buttons["Settings"])
        let kit = app.buttons["my-equipment"]
        for _ in 0..<6 where !(kit.exists && kit.isHittable) { app.swipeUp() }
        tap(kit)
        XCTAssertTrue(app.navigationBars["My equipment"].waitForExistence(timeout: 5))
        // Clearing the kit sticks, rather than coming back on the next sync.
        let tens = app.steppers["plates-10"]
        XCTAssertTrue(tens.waitForExistence(timeout: 5))
        tens.buttons.element(boundBy: 1).tap()
        let clear = app.buttons["clear-equipment"]
        snap("77 My equipment, clear")
        tap(clear)
        // A confirmation dialog lists its button twice (sheet and its inner view); take the first.
        tap(app.buttons["clear-equipment-confirm"].firstMatch)
        XCTAssertFalse(clear.waitForExistence(timeout: 2), "cleared equipment should leave nothing to clear")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["my-equipment"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["my-equipment"].label.contains("Not set"))

        // Training maxes for every lift a workout loads as % TM, and a way to take them all off.
        tap(app.buttons["training-maxes"])
        XCTAssertTrue(app.navigationBars["Training maxes"].waitForExistence(timeout: 5))
        snap("78 Training maxes")
    }

    /// A past session opened from an exercise's history starts again from there, on last time's loads.
    func testDoItAgainFromExerciseHistory() {
        app.terminate()
        app.launchArguments = ["-seedPace"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        tap(app.tabBars.buttons["History"])
        tap(app.navigationBars["History"].buttons["Exercises"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Pull'")).firstMatch)
        let session = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Cindy'")).firstMatch
        for _ in 0..<6 where !(session.exists && session.isHittable) { app.swipeUp() }
        tap(session)
        let again = app.buttons["do-it-again"]
        for _ in 0..<6 where !(again.exists && again.isHittable) { app.swipeUp() }
        snap("80 Session from an exercise's history")
        tap(again)
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 8), "Do it again should start the timer from here too")
        snap("81 Started again from an exercise's history")
        tap(app.buttons["End session"])
        let drop = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Discard'")).firstMatch
        if drop.waitForExistence(timeout: 3) { drop.tap() } else { tap(app.buttons["Finish and save"]); tap(app.buttons["Done"]) }
    }

    /// After the session: the finish screen's count, records, effort and notes, the share card, then
    /// the session in History — edited, started again, and deleted.
    func testAfterTheSession() {
        app.terminate()
        app.launchArguments = ["-seedLogbook"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        // testSettingsAndHealth can leave Health on with its sheet unanswered. This test is about the
        // app's own history, not Health's permission sheets: Health off.
        tap(app.tabBars.buttons["Me"])
        for _ in 0..<4 where !(app.buttons["Settings"].exists && app.buttons["Settings"].isHittable) { app.swipeUp() }
        tap(app.buttons["Settings"])
        let health = app.switches["Apple Health"]
        for _ in 0..<4 where !(health.exists && health.isHittable) { app.swipeUp() }
        if health.waitForExistence(timeout: 5), (health.value as? String) == "1" {
            health.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            sleep(1)
        }
        home()

        open("Tabata This")
        tap(app.buttons["Start workout"])
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        let count = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Workout ' AND label != 'Workout saved'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), "the finish screen should lead with the workout count")
        snap("50 Finish, celebration")

        tap(app.buttons["effort-8"])
        XCTAssertTrue(app.staticTexts["8 · Hard"].waitForExistence(timeout: 3), "one tap sets the effort")
        let notes = app.descendants(matching: .any)["finish-notes"].firstMatch
        tap(notes)
        notes.typeText("Legs gone by round 6")
        app.swipeDown(velocity: .slow)
        snap("51 Finish, effort and notes")

        tap(app.buttons["share-card"])
        XCTAssertTrue(app.images["share-card-image"].waitForExistence(timeout: 5), "Share should show the card")
        snap("52 Share card")
        tap(app.navigationBars["Share"].buttons["Close"])
        tap(app.buttons["Done"])

        // In History the session shows its effort, and every field can be changed.
        tap(app.tabBars.buttons["History"])
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tabata This' AND label CONTAINS 'effort 8'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the effort should show in History")
        snap("53 History with effort")
        row.tap()
        XCTAssertTrue(app.staticTexts["8 · Hard"].waitForExistence(timeout: 5))
        for _ in 0..<3 { app.swipeUp(velocity: .slow) }
        let more = app.buttons["session-duration-Increment"]
        tap(more)
        tap(more)
        snap("54 Session detail, edited")

        // Do it again: the same workout, straight into the timer.
        tap(app.buttons["Do it again"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5), "Do it again should start the workout")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])

        // Delete asks first.
        for _ in 0..<3 { app.swipeUp(velocity: .slow) }
        tap(app.buttons["Delete session"])
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 3), "delete should ask first")
        snap("55 Delete, confirm")
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5), "a deleted session closes")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'effort 8'")).firstMatch.waitForExistence(timeout: 2), "the deleted session should be gone")

        // A seeded session that set a record: its card carries it.
        // Earlier runs on the same simulator leave sessions above it: scroll until it shows.
        let push = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push day'")).firstMatch
        for _ in 0..<10 where !(push.exists && push.isHittable) { app.swipeUp(velocity: .slow) }
        tap(push)
        for _ in 0..<3 { app.swipeUp(velocity: .slow) }
        tap(app.buttons["session-share"])
        XCTAssertTrue(app.images["share-card-image"].waitForExistence(timeout: 5))
        snap("56 Share card with a record")
        tap(app.navigationBars["Share"].buttons["Close"])
    }

    func testOwnExerciseAndExport() {
        app.terminate()
        app.launchArguments = ["-seedLogbook"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        // A machine the catalogue does not have, made from the picker and used straight away.
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        tap(app.buttons["New workout"])
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Machine day")
        tap(app.navigationBars["Workout"].buttons["Done"])
        tap(app.buttons["Add exercise"].firstMatch)
        let search = app.searchFields["Exercise"]
        tap(search)
        search.typeText("Hammer chest press")
        snap("38 Picker, offering a new exercise")
        tap(app.buttons["add-new-exercise"])
        XCTAssertTrue(app.navigationBars["New exercise"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["new-exercise-name"].value as? String, "Hammer chest press", "the search carries over as the name")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Equipment'")).firstMatch)
        tap(app.buttons["Barbell & machines"])
        snap("39 New exercise")
        tap(app.buttons["save-new-exercise"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Hammer chest press'")).firstMatch.waitForExistence(timeout: 5),
                      "the new exercise should be in the workout")
        snap("40 Workout with your own exercise")

        // It is in the picker from now on, marked as yours.
        tap(app.buttons["Add exercise"].firstMatch)
        tap(app.searchFields["Exercise"])
        app.searchFields["Exercise"].typeText("Hammer")
        XCTAssertTrue(app.staticTexts["yours · kg"].waitForExistence(timeout: 5))
        snap("41 Picker with your own exercise")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Hammer chest press'")).firstMatch)

        // History out as CSV, from Me.
        tap(app.tabBars.buttons["Me"])
        let export = app.buttons["export-history"]
        for _ in 0..<4 where !(export.exists && export.isHittable) { app.swipeUp() }
        snap("42 Me, export history")
        tap(export)
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 2),
                      "export should open the share sheet")
        sleep(1)
        snap("43 Export share sheet")
    }

    // MARK: - Helpers

    // MARK: - Round 4: gaps and polish

    /// For you ranks from history (a timed Cindy shares its exercises with other benchmarks), and a
    /// session started from it can be thrown away from the timer's X.
    func testForYouAndDiscardFromTimer() {
        app.terminate()
        app.launchArguments = ["-seedPace"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        home()
        tap(app.buttons["Discover"])
        let forYou = app.descendants(matching: .any)["for-you"].firstMatch
        XCTAssertTrue(forYou.waitForExistence(timeout: 5), "with history, For you should rank picks")
        snap("100 For you, ranked from history")

        let pick = forYou.buttons.firstMatch
        tap(pick)
        tap(app.buttons["Start workout"])
        tap(app.buttons["End session"])
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5), "the timer's X should offer Discard")
        XCTAssertTrue(app.buttons["Keep going"].exists, "Keep going should be offered")
        snap("101 End session: Finish and save, Discard, Keep going")
        app.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5), "Discard should close the timer")
        XCTAssertFalse(app.staticTexts["Workout saved"].exists)
    }

    /// A heavier set than ever gets a medal the moment it is ticked; a held + speeds up; Skip can be
    /// undone.
    func testRecordOnTickAndUndo() {
        app.terminate()
        app.launchArguments = ["-seedPace"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        open("Iron Base · Whole Body A")
        tap(app.buttons["Start workout"])
        let startPull = app.buttons["Start Pull"]
        for _ in 0..<60 where !startPull.exists {
            let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
            if start.exists, start.isHittable {
                start.tap()
            } else if app.buttons["Skip"].exists {
                app.buttons["Skip"].tap()
            }
        }
        tap(startPull)
        // The number is a button: a tap types one in.
        let load = app.buttons["Set 1 load"]
        XCTAssertTrue(load.waitForExistence(timeout: 5))
        let before = Double(load.value as? String ?? "") ?? 0
        app.buttons["Set 1 load, more"].press(forDuration: 2.5)
        let after = Double(load.value as? String ?? "") ?? 0
        XCTAssertGreaterThan(after - before, 5 * 2.5, "holding + should repeat and speed up (\(before) → \(after))")
        snap("102 Load after holding +")

        tap(app.buttons["Tick set 1"])
        XCTAssertTrue(app.images["set-record"].waitForExistence(timeout: 5) || app.descendants(matching: .any)["set-record"].waitForExistence(timeout: 2), "a heavier set than ever should carry a medal")
        usleep(600_000) // let the toast finish sliding in
        snap("103 Record on tick")

        // The rest after it, skipped by mistake, and put back.
        tap(app.buttons["Skip"])
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "Skip should offer Undo")
        usleep(600_000) // let the toast finish sliding in
        snap("104 Skipped, Undo")
        undo.tap()
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 3), "Undo should bring the rest back")

        tap(app.buttons["End session"])
        tap(app.buttons["Discard"])
    }

    /// Removing a step from the workout page can be undone.
    func testRemoveStepUndo() {
        open("Tabata This")
        let rower = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Rowing machine'")).firstMatch
        XCTAssertTrue(rower.waitForExistence(timeout: 5))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tabata Row'")).firstMatch)
        centre([rower])
        rower.swipeLeft()
        tap(app.buttons["Delete"])
        // The toast lasts five seconds. On a workout not done yet there is no question, and
        // updateIfAsked's wait for one used most of them: whichever comes first is answered.
        let undo = app.buttons["undo"]
        let base = app.buttons["scope-base"].firstMatch
        waitFor("a removed step should offer Undo or ask what the change is for") { undo.exists || base.exists }
        if base.exists { base.tap() }
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "a removed step should offer Undo")
        undo.tap()
        snap("105 Removed, then Undo")
        XCTAssertTrue(rower.waitForExistence(timeout: 5), "Undo should put the step back")

        // The removal made a copy of the catalogue workout; take it away again.
        let nav = app.navigationBars["Tabata This (mine)"]
        if nav.waitForExistence(timeout: 3) {
            tap(nav.buttons["More"])
            tap(app.buttons["Delete workout"])
            tap(app.buttons["Delete"].firstMatch)
        }
    }

    /// After the session: sets added and removed, and the score put right.
    func testFixASessionAfterwards() {
        app.terminate()
        app.launchArguments = ["-seedPace"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        tap(app.tabBars.buttons["History"])
        // The seeded 20-minute Cindy, not a short one another walkthrough logged.
        let cindy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cindy' AND label CONTAINS '20 min'")).firstMatch
        for _ in 0..<8 where !(cindy.exists && cindy.isHittable) { app.swipeUp(velocity: .slow) }
        tap(cindy)
        // Sets first: Edit sets sits near the top of the session.
        let edit = app.buttons["edit-sets"]
        for _ in 0..<6 where !(edit.exists && edit.isHittable) { app.swipeUp(velocity: .slow) }
        tap(edit)
        let add = app.buttons["add-set-bw_pullup"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Edit sets should offer Add set")
        reveal(add)
        add.tap()
        XCTAssertTrue(app.buttons["remove-set-bw_pullup-8"].waitForExistence(timeout: 3), "Add set should add a ninth set")
        snap("107 Set added")
        app.buttons["remove-set-bw_pullup-8"].tap()
        XCTAssertFalse(app.buttons["remove-set-bw_pullup-8"].waitForExistence(timeout: 2), "the added set should go again")

        // Then the score, further down.
        let rounds = app.buttons["score-rounds-Increment"]
        for _ in 0..<10 where !(rounds.exists && rounds.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(rounds.waitForExistence(timeout: 5), "an AMRAP's score should be editable")
        rounds.tap()
        snap("106 Score corrected")
    }

    /// The logbook chart: another line for a lift, and a shorter range.
    func testChartMetricAndRange() {
        app.terminate()
        app.launchArguments = ["-seedLogbook"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        tap(app.tabBars.buttons["History"])
        tap(app.navigationBars["History"].buttons["Exercises"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Barbell bench press'")).firstMatch)
        tap(app.buttons["Volume"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Volume'")).firstMatch.waitForExistence(timeout: 3))
        tap(app.buttons["3 m"])
        snap("108 Chart, volume over 3 months")
    }

    /// Sign in: Apple first, then Google, then an email code.
    func testSignInOptions() {
        app.terminate()
        app.launchEnvironment["UITEST_APPLE_SIGN_IN"] = "1"
        app.launch()
        tap(app.tabBars.buttons["Me"])
        let signIn = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign in'")).firstMatch
        guard signIn.waitForExistence(timeout: 5) else { return } // already signed in on this simulator
        signIn.tap()
        XCTAssertTrue(app.buttons["sign-in-apple"].waitForExistence(timeout: 5), "Sign in with Apple should be offered")
        snap("109 Sign in, Apple first")
        tap(app.buttons["use-password"])
        XCTAssertTrue(app.secureTextFields["password-field"].waitForExistence(timeout: 3), "the password route reveals a password field")
        snap("109b Sign in with a password")
        tap(app.buttons["Cancel"])
    }

    /// Mid-session, the Session sheet's set grid for a treadmill block has an Incline row.
    func testSessionSheetIncline() {
        open("Engine Room · Ten by One")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        openOverview()
        let incline = app.descendants(matching: .any)["grid-incline"]
        for _ in 0..<4 where !(incline.exists && incline.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(incline.waitForExistence(timeout: 5), "the treadmill block's grid should show its incline")
        snap("111 Session sheet, treadmill incline")
        tap(app.buttons["Close"])
        tap(app.buttons["End session"])
        tap(app.buttons["Discard"])
    }

    /// Notifications, for the end of a rest in the background, are asked once on the first finish
    /// screen, never over the get-ready countdown (review U8).
    func testRestNotificationAsked() {
        app.terminate()
        app.launchEnvironment["UITEST_NO_PROMPTS"] = nil
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        open("Tabata This")
        tap(app.buttons["Start workout"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["Allow"]
        XCTAssertFalse(allow.waitForExistence(timeout: 3), "asked over the countdown")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        if allow.waitForExistence(timeout: 6) {
            snap("110 Notifications asked on the finish screen")
            allow.tap()
        }
        let done = app.buttons["Done"]
        for _ in 0..<4 where !(done.exists && done.isHittable) { app.swipeUp() }
        tap(done)
        app.launchEnvironment["UITEST_NO_PROMPTS"] = "1"
    }

    /// A session done without the phone, logged from + on History (review U9): the row then shows
    /// its score (U13). The session is deleted again so runs do not pile up.
    func testLogWithoutTimer() {
        tap(app.tabBars.buttons["History"])
        tap(app.buttons["history-log"])
        let search = app.searchFields["Find a workout"]
        tap(search)
        search.typeText("Cindy")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cindy'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Log a session"].waitForExistence(timeout: 5))
        let rounds = app.buttons["score-rounds-Increment"]
        XCTAssertTrue(rounds.waitForExistence(timeout: 5))
        for _ in 0..<3 { rounds.tap() }
        snap("112 Log without the timer")
        tap(app.buttons["log-save"])
        let row = app.descendants(matching: .any)["history-score"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3 rounds")).firstMatch.exists, "the row shows the score")
        snap("113 History row with its score")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cindy'")).firstMatch)
        let delete = app.buttons["Delete session"]
        for _ in 0..<4 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        tap(delete)
        tap(app.buttons["Delete"].firstMatch)
    }

    /// Your versions: a workout done with changes shows them, Edit asks whether a change is for
    /// this time only, and running a version again counts it once more.
    func testWorkoutVersions() {
        app.terminate()
        app.launchArguments = ["-seedVersions"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        open("Cindy")
        let chip = app.buttons["family-row"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "a workout run with changes should count them as versions beside done")
        tap(chip)
        let card = app.descendants(matching: .any)["versions-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the versions menu should list the ways it was run")
        snap("120 Your versions in the versions menu")
        app.swipeDown(velocity: .fast)
        if card.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }

        // No page-wide Edit (Nick, 1 Nov 2026): open the block, and the first change asks.
        tap(app.buttons["block-header"].firstMatch)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pull-up'")).firstMatch
        if row.waitForExistence(timeout: 3) {
            row.swipeLeft()
            let delete = app.buttons["Delete"]
            if delete.waitForExistence(timeout: 2) {
                delete.tap()
                XCTAssertTrue(app.buttons["scope-once"].firstMatch.waitForExistence(timeout: 5), "a change on a workout that has been done should ask what it is for")
                snap("121 The first change asks: just this time or the workout")
                // The popover's buttons are in the tree twice.
                tap(app.buttons["scope-once"].firstMatch)
                // A row removed just this time: the banner says so, and Undo puts it back.
                XCTAssertTrue(app.descendants(matching: .any)["once-banner"].waitForExistence(timeout: 5), "a change made just this time should say so")
                snap("122 Just this time banner")
                tap(app.buttons["once-undo"])
            }
        }
        // Close the block; a tap while the popover is still going away can be lost.
        let done = app.buttons["block-done"]
        for _ in 0..<3 where done.exists {
            sleep(1)
            done.tap()
        }

        // Earlier runs on this simulator may have run it too: count from what the card says now.
        tap(app.buttons["family-row"])
        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+× · last .*'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), "the version should say how often it was run")
        let times = Int(count.label.prefix { $0.isNumber }) ?? 0
        XCTAssertGreaterThanOrEqual(times, 2, "the seeded version was run twice")
        tap(app.buttons["version-run"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        sleep(7)
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])
        // The count sits in the versions menu, behind the chip.
        tap(app.buttons["family-row"])
        let after = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(times + 1)×")).firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 8), "running a version again should keep it as that version")
        snap("123 The version run again")
    }

    /// On a workout already done the first change asks what it is for; these walks change the
    /// workout itself.
    private func updateIfAsked() {
        let base = app.buttons["scope-base"].firstMatch
        if base.waitForExistence(timeout: 2) { base.tap() }
    }

    private func open(_ title: String) {
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        tap(search)
        search.typeText(title)
        // BEGINSWITH would also match a copy an earlier run saved as "<title> (mine)".
        let exact = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
        // Copies ("<title> (mine)") list first; the catalogue row can sit below them, out of the
        // lazily built list until it is scrolled to.
        if !exact.waitForExistence(timeout: 2) {
            app.keyboards.buttons["search"].firstMatch.tap()
            for _ in 0..<15 where !exact.waitForExistence(timeout: 1) {
                app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            }
        }
        let row = exact.exists ? exact : app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        tap(row)
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
    }

    /// Back to the top of the Workouts tab with the search cleared, where Mine lives.
    private func home() {
        tap(app.tabBars.buttons["Workouts"])
        for _ in 0..<3 where !app.navigationBars["Workouts"].exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        // The search that found the workout is still filled in; Mine only shows without one.
        // The clear button belongs to the field, wherever the field sits.
        let search = app.searchFields.firstMatch
        let clear = search.buttons["Clear text"]
        if clear.exists { clear.tap() }
        for label in ["Close", "Cancel"] where app.navigationBars["Workouts"].buttons[label].exists {
            app.navigationBars["Workouts"].buttons[label].tap()
        }
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5))
        // An empty field reads back its placeholder.
        let text = search.value as? String ?? ""
        XCTAssertTrue(text.isEmpty || text == search.placeholderValue, "search still filled: \(text)")
    }

    /// The Session sheet is in the timer's ⋯ menu.
    private func openOverview(file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["Session menu"], file: file, line: line)
        tap(app.buttons["Session overview"], file: file, line: line)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "missing: \(element)", file: file, line: line)
        element.tap()
    }

    /// Scrolls until the elements sit in the middle band of the screen: clear of the navigation
    /// bar and the Start bar, and of the edges where a drag makes a list auto-scroll. Each scroll
    /// ends in a hold so it stops where it was dragged to instead of flinging on.
    private func centre(_ elements: [XCUIElement], file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        let band = (screen.minY + screen.height * 0.2)...(screen.minY + screen.height * 0.7)
        for _ in 0..<6 {
            let top = elements.map(\.frame.minY).min() ?? 0
            let bottom = elements.map(\.frame.maxY).max() ?? 0
            if band.contains(top), band.contains(bottom) { return }
            let shift = (band.lowerBound + band.upperBound) / 2 - (top + bottom) / 2
            // A drag this short would land as a tap on a row.
            if abs(shift) < 20 { return }
            let from = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: shift < 0 ? 0.65 : 0.35))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: shift)), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTFail("could not scroll \(elements) into the middle of the screen", file: file, line: line)
    }

    /// Scrolls down a third of the screen at a time, each step held so the list stops there,
    /// until the element is on screen.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -window.frame.height / 3)), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertTrue(element.isHittable, "could not scroll to \(element)", file: file, line: line)
    }

    /// Hold a row until the list lifts it, move it slowly onto the top edge of another, and hold
    /// there before letting go. A 0.8 s press followed by a fast move was a race: on a busy
    /// simulator the list lifted the row only after the finger had already moved, so the row went
    /// back where it was (seen on the screen recording of a failed full run). The slow move and
    /// the hold at the end give the list time to lift the row and to settle on where it lands.
    private func drag(_ row: XCUIElement, onto target: XCUIElement) {
        // The top edge of the target, not its middle: a row with history is taller ("last time"
        // under the name), and a drop on its middle lands below it.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.2, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)),
                   withVelocity: .slow, thenHoldForDuration: 0.6)
    }

    /// Polls a condition on the screen until it holds, instead of sleeping a fixed time and hoping.
    private func waitFor(_ message: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: timeout), .completed, message, file: file, line: line)
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Today's target and a stall, from seeded history: Engine AMRAP at 7, 7 and 8 rounds, kettlebell swings
    /// stuck at 24 kg × 10 for five weeks.
    func testProgress() {
        app.terminate()
        app.launchArguments = ["-seedProgress"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        // The stall is on the exercise's logbook, where the two options are.
        tap(app.tabBars.buttons["History"])
        tap(app.navigationBars["History"].buttons["Exercises"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Kettlebell swings'")).firstMatch)
        XCTAssertTrue(app.descendants(matching: .any)["stall-card"].waitForExistence(timeout: 5), "the logbook should show the stall")
        snap("61 Exercise logbook with a stall")
        tap(app.tabBars.buttons["Workouts"])

        open("Engine AMRAP")
        XCTAssertTrue(app.descendants(matching: .any)["today-target"].waitForExistence(timeout: 5), "the workout page should carry the Today target")
        snap("62 Workout page with Today")
        tap(app.buttons["Start workout"])
        let target = app.descendants(matching: .any)["target"]
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
        for _ in 0..<20 where !target.exists {
            if start.exists, start.isHittable { start.tap() } else if app.buttons["Done"].exists { app.buttons["Done"].tap() } else if app.buttons["Skip"].exists { app.buttons["Skip"].tap() }
            _ = target.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(target.exists, "the AMRAP should show today's target")
        snap("63 Timer with today's target")
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        let next = app.descendants(matching: .any)["next-time"]
        for _ in 0..<4 where !(next.exists && next.isHittable) { app.swipeUp() }
        snap("64 Finish with Next time")
        tap(app.buttons["Done"])

        // Settings: how hard the suggestions push.
        tap(app.tabBars.buttons["Me"])
        for _ in 0..<4 where !(app.buttons["Settings"].exists && app.buttons["Settings"].isHittable) { app.swipeUp() }
        tap(app.buttons["Settings"])
        let overreach = app.buttons["Overreach"]
        for _ in 0..<6 where !(overreach.exists && overreach.isHittable) { app.swipeUp() }
        app.swipeUp()
        snap("65 Settings, suggestions")
        tap(app.tabBars.buttons["Discover"].exists ? app.tabBars.buttons["Discover"] : app.tabBars.buttons.element(boundBy: 0))
    }


    /// Set types, the plate calculator, a % of a training max and a shared warm-up, from a seeded
    /// workout of your own ("Loads check").
    func testLoadsAndSetTypes() {
        app.terminate()
        app.launchArguments = ["-seedLoads"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        open("Loads check")
        XCTAssertTrue(app.descendants(matching: .any)["ref-row"].waitForExistence(timeout: 5), "the embedded warm-up should be listed")
        snap("70 Workout page, shared warm-up and training maxes")
        _ = openBlockWithSetGrid()
        XCTAssertTrue(app.buttons["Set 1: Warm-up"].waitForExistence(timeout: 5), "the plan's warm-up shows as W")
        snap("71 Set types in the editor")
        tap(app.buttons["block-done"])

        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 5))
        // Through the shared warm-up to the bench block's gate.
        let startBench = app.buttons["Start Bench"]
        for _ in 0..<40 where !startBench.exists {
            let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start ' AND label != 'Start workout'")).firstMatch
            if start.exists, start.isHittable { start.tap() } else if app.buttons["Skip"].exists { app.buttons["Skip"].tap() } else if app.buttons["Done"].exists { app.buttons["Done"].tap() }
            _ = startBench.waitForExistence(timeout: 1)
        }
        tap(startBench)
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 5))
        // Every set is its own row (15 Nov 2026), the drop set among them.
        XCTAssertTrue(app.buttons["Set 4: Drop set"].waitForExistence(timeout: 5), "the drop set shows as D")
        snap("72 Set types on the timer")

        // The plates sit by the name, for the set being done: the 40 kg warm-up.
        tap(app.buttons["Plates for 40 kg"].firstMatch)
        XCTAssertTrue(app.staticTexts["20 kg bar + 10 per side"].waitForExistence(timeout: 5), "the calculator should load 40 kg as a 10 each side")
        snap("73 Plate calculator")
        // Close it by a tap above the sheet. A swipe from the screen's middle started above the
        // half sheet on a Pro Max, and a swipe on the sheet's text did not move it either.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertFalse(app.staticTexts["20 kg bar + 10 per side"].waitForExistence(timeout: 2) && app.staticTexts["20 kg bar + 10 per side"].isHittable, "the plate sheet should close")
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 5))

        // A tap on a set number changes its type: set 3 becomes a warm-up.
        tap(app.buttons["Set 3: Normal"].firstMatch)
        XCTAssertTrue(app.buttons["Set 3: Warm-up"].firstMatch.waitForExistence(timeout: 5), "a tap steps normal to warm-up")
        snap("74 Set 3 changed to a warm-up on the timer")

        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        tap(app.buttons["Done"])

        tap(app.tabBars.buttons["Me"])
        for _ in 0..<4 where !(app.buttons["Settings"].exists && app.buttons["Settings"].isHittable) { app.swipeUp() }
        tap(app.buttons["Settings"])
        let kit = app.buttons["my-equipment"]
        for _ in 0..<6 where !(kit.exists && kit.isHittable) { app.swipeUp() }
        snap("75 Settings, loads")
        tap(kit)
        XCTAssertTrue(app.navigationBars["My equipment"].waitForExistence(timeout: 5))
        snap("76 My equipment")

    }

    /// Timed and distance work, from a seeded workout of your own ("Row intervals") done twice: the
    /// round times against last time and the logged sets on the session, a set edited afterwards,
    /// the rower's pace chart, then metres counted on the timer and a hold ended early.
    func testTimedAndDistance() {
        app.terminate()
        app.launchArguments = ["-seedTimed"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        tap(app.tabBars.buttons["History"])
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        // Newest first: the seeded session a day back is near the top, under anything this run logged.
        let session = app.staticTexts["Row intervals"].firstMatch
        for _ in 0..<8 where !(session.exists && session.isHittable) { app.swipeUp(velocity: .slow) }
        tap(session)
        let rounds = app.descendants(matching: .any)["round-times"]
        XCTAssertTrue(rounds.waitForExistence(timeout: 5), "a circuit's session should show its round times")
        for _ in 0..<3 where !app.buttons["edit-sets"].isHittable { app.swipeUp(velocity: .slow) }
        snap("90 Session, round times and sets")

        tap(app.buttons["edit-sets"])
        let seconds = app.textFields["set-cardio_rower-0-seconds"]
        XCTAssertTrue(seconds.waitForExistence(timeout: 5), "editing should offer the row's time")
        snap("91 Editing logged sets")
        seconds.tap()
        seconds.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        seconds.typeText("52")
        tap(app.buttons["edit-sets"]) // Done: the edit is saved
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '250 m in 52 s'")).firstMatch.waitForExistence(timeout: 5), "the edited time should show on the set")
        snap("92 Set edited")

        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rowing machine'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Fastest pace · per 500 m"].waitForExistence(timeout: 5), "a timed distance should chart its pace")
        snap("93 Rower logbook, pace and fastest times")

        tap(app.tabBars.buttons["Discover"].exists ? app.tabBars.buttons["Discover"] : app.tabBars.buttons.element(boundBy: 0))
        open("Row intervals")
        tap(app.buttons["Start workout"])
        // The first block starts after the lead-in, with no gate.
        XCTAssertTrue(app.buttons["Change"].waitForExistence(timeout: 12), "the metres should sit folded under Change")
        tap(app.buttons["Change"])
        // The metres are typed in as well as nudged, so the number is a button.
        XCTAssertTrue(app.buttons["amount-done"].waitForExistence(timeout: 12), "a distance should have its metres to change")
        tap(app.buttons["More metres"])
        snap("94 Timer, metres done")
        tap(app.buttons["Done"])
        let early = app.buttons["Done early"]
        XCTAssertTrue(early.waitForExistence(timeout: 5), "a hold should end with Done early")
        sleep(3)
        snap("95 Hold, Done early")
        tap(early)
        tap(app.buttons["End session"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        snap("96 Finished, round times")
        tap(app.buttons["Done"])
    }

    /// The AI coach, from a seeded send: its workout tops Mine "from Coach Claude" with its note,
    /// the workout page shows the note with no reply, and Me names it with Rename and Remove.
    func testAICoach() {
        app.terminate()
        app.launchArguments = ["-seedAICoach"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'from Coach Claude'")).firstMatch.waitForExistence(timeout: 5),
                      "the AI coach's workout should say who sent it")
        snap("95 Mine, from the AI coach")
        open("Lower body, heavier")
        XCTAssertTrue(app.descendants(matching: .any)["coach-notes"].waitForExistence(timeout: 5), "the AI coach's note should show")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Reply'")).firstMatch.exists, "there is no one to reply to")
        snap("96 Workout page, AI coach's note")

        tap(app.tabBars.buttons["Me"])
        let rename = app.buttons["rename-ai-coach"]
        for _ in 0..<6 where !(rename.exists && rename.isHittable) { app.swipeUp() }
        XCTAssertTrue(app.buttons["remove-ai-coach"].exists, "Me should offer to remove the AI coach")
        snap("97 Me, AI coach")
    }

    /// An influencer's post adapted by an admin, from a seed: its card says "Adapted from @janedoe",
    /// its page says "… · original post" and opens the post in Safari. An ordinary workout says neither.
    func testAdaptedFromCredit() {
        app.terminate()
        app.launchArguments = ["-seedCredited", "-seedLoads"]
        app.launch()
        let discard = app.alerts.buttons["Discard"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }

        let adapted = NSPredicate(format: "label CONTAINS 'Adapted from'")
        let credited = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump rope ladder,'")).firstMatch
        XCTAssertTrue(credited.waitForExistence(timeout: 5), "the seeded import should be on Mine")
        XCTAssertTrue(credited.label.contains("Adapted from @janedoe"), "its card credits the creator: \(credited.label)")
        let plain = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Loads check,'")).firstMatch
        XCTAssertTrue(plain.exists)
        XCTAssertFalse(plain.label.contains("Adapted from"), "an ordinary card has no credit: \(plain.label)")
        snap("98 Mine, adapted from a creator")

        open("Jump rope ladder")
        // A SwiftUI Link reaches XCUI as a button.
        let post = app.buttons["Adapted from @janedoe · original post"]
        XCTAssertTrue(post.waitForExistence(timeout: 5), "the page credits the creator with a link to the post")
        snap("99 Workout page, adapted from a creator")
        tap(post)
        // Safari's address bar shows the host only; the full URL is the source's, pinned in SyncTests.
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10), "the original post opens in Safari")
        let address = safari.textFields.matching(NSPredicate(format: "value CONTAINS 'instagram.com'")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "Safari opens the post on Instagram")
        app.activate()

        home()
        open("Loads check")
        XCTAssertFalse(app.descendants(matching: .any).matching(adapted).firstMatch.exists, "an ordinary workout's page has no credit")
    }

    /// Pause is big on the lead-in, "Round 1 done" on the burpees; Finish is in the ⋯ menu, and
    /// asks first while sets are still to come.
    func testTimerControls() {
        open("EMOM 10: 5 burpees")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "a countdown's big button is Pause")
        XCTAssertTrue(app.buttons["Round 1 done"].waitForExistence(timeout: 12), "an EMOM round of plain reps is one Round n done")
        XCTAssertEqual(app.buttons["Skip"].label, "Skip this step")
        snap("110 Round 1 done")
        tap(app.buttons["Session menu"])
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5), "the ⋯ menu should offer Discard")
        // Ten sets still to come: Finish asks first, and Keep going stays in the session.
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Finish now?"].waitForExistence(timeout: 5), "with work still to come, the menu's Finish should ask first")
        // "10 sets left." at once; fewer if the EMOM's minutes moved on while the test waited.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'left. What you have done is saved.'")).firstMatch.exists, "the question should say what is left")
        snap("112 Menu Finish, asked first")
        tap(app.buttons["Keep going"].firstMatch)
        XCTAssertTrue(app.buttons["Round 1 done"].waitForExistence(timeout: 5), "Keep going should stay in the session")
        tap(app.buttons["Session menu"])
        tap(app.buttons["Finish and save"])
        XCTAssertTrue(app.staticTexts["Finish now?"].waitForExistence(timeout: 5))
        tap(app.buttons["Finish and save"].firstMatch)
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10), "Finish and save should save the session")
        tap(app.buttons["Done"])
    }

    /// Discard in the ⋯ menu asks first: Keep going stays in the session, Discard leaves it.
    func testMenuDiscardAsksFirst() {
        open("Tabata Kettlebell Swings")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 12))
        tap(app.buttons["Session menu"])
        tap(app.buttons["Discard"])
        XCTAssertTrue(app.staticTexts["Discard this session?"].waitForExistence(timeout: 5), "the menu's Discard should ask first")
        snap("111 Menu Discard, asked first")
        tap(app.buttons["Keep going"].firstMatch)
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 5), "Keep going should stay in the session")
        tap(app.buttons["Session menu"])
        tap(app.buttons["Discard"])
        XCTAssertTrue(app.buttons["Keep going"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Discard"].firstMatch)
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5), "Discard should close the timer")
    }

    /// Eight sets of swings: the set you are on comes into view without a swipe, and the table
    /// fades out only at an edge with more of it behind.
    func testSetTableFollowsTheSet() {
        open("Tabata Kettlebell Swings")
        tap(app.buttons["Start workout"])
        XCTAssertTrue(app.buttons["Tick set 1"].waitForExistence(timeout: 12), "the swings should run as a set table")
        let rows = app.scrollViews["set-rows"]
        XCTAssertFalse((rows.value as? String ?? "").contains("faded top"), "at the top of the table nothing fades above set 1")
        // The window onto the table, for a side-by-side with main (the header is not pinned).
        let height = XCTAttachment(string: "set table window \(rows.frame.height) pt")
        height.name = "Set table window height"
        height.lifetime = .keepAlways
        add(height)
        snap("120 Set table at the top, no fade above")

        // Each set ended by its tick (set 3 by a tap on set 3), each rest skipped, up to set 7.
        for n in 1...6 {
            let tick = app.buttons["Tick set \(n)"]
            XCTAssertTrue(tick.waitForExistence(timeout: 5))
            if n == 6 {
                XCTAssertTrue(tick.isHittable, "after a tap on set 3, set 6 should come into view on its own")
            }
            tick.tap()
            XCTAssertTrue(app.buttons["Un-tick set \(n)"].waitForExistence(timeout: 5))
            // "Done early" is on a timed set and gone in the rest. ("Rest" is also on the page under the timer.)
            let early = app.buttons["Done early"]
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: early)
            waitForExpectations(timeout: 5)
            tap(app.buttons["Skip"])
            XCTAssertTrue(early.waitForExistence(timeout: 5), "skipping the rest should start set \(n + 1)")
        }

        // Set 7 runs out on its 20 s clock; set 8 is next, and in view.
        XCTAssertTrue(app.buttons["Un-tick set 7"].waitForExistence(timeout: 30), "set 7 should end by its timer")
        sleep(1)
        XCTAssertTrue(app.buttons["Tick set 8"].isHittable, "set 8 should be on screen without a scroll")
        XCTAssertTrue((rows.value as? String ?? "").contains("faded top"), "with sets above, the top edge should fade")
        snap("121 Set table on set 8, sets above fade")

        tap(app.buttons["Session menu"])
        tap(app.buttons["Finish and save"])
        // Set 8 is still to do, so Finish asks.
        XCTAssertTrue(app.staticTexts["1 set left. What you have done is saved."].waitForExistence(timeout: 5))
        tap(app.buttons["Finish and save"].firstMatch)
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        tap(app.buttons["Done"])
    }

    /// Treadmill sprints counted in metres: the set being done has −/+ on speed, metres and incline,
    /// and none of them is pushed past the edge of the table.
    func testSetTableInclineOnMetres() {
        open("Engine Room · Ten by One")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Treadmill sprints'")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'How long or how many'")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Measured in'")).firstMatch)
        tap(app.buttons["Metres"])
        for done in ["Done", "Done", "Start workout"] { tap(app.buttons[done]) }
        // Past the lead-in and the warm-up walk, then start the parked block.
        for _ in 0..<4 where !app.buttons["Tick set 1"].waitForExistence(timeout: 3) { tap(app.buttons["Skip"].exists ? app.buttons["Skip"] : app.buttons["Start Ten by one"]) }
        let table = app.descendants(matching: .any)["timer-set-grid"]
        let names = ["Set 1 load, less", "Set 1 load, more", "Set 1 incline, less", "Set 1 incline, more", "Set 1 m, less", "Set 1 m, more", "Tick set 1"]
        let frames = names.map { table.buttons[$0].frame }
        for (i, at) in frames.enumerated() {
            XCTAssertTrue(table.frame.minX <= at.minX && at.maxX <= table.frame.maxX && !frames[(i + 1)...].contains { at.insetBy(dx: 1, dy: 1).intersects($0) }, "\(names[i]) at \(at) is outside \(table.frame) or under another control: \(frames)") }
        snap("125 Set table, metres and incline")
        tap(app.buttons["End session"])
        tap(app.buttons["Discard"])
    }


}
