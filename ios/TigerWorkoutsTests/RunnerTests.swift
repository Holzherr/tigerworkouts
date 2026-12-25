import Foundation
import Testing
@testable import TigerWorkouts

/// Ported one for one from `src/features/timer/runner.test.ts`. The engine is the part that must
/// behave identically in both apps — a workout run on the phone has to log what the web app would.
enum Fixtures {
    static let swing = ExerciseRef(key: "kb_swing", name: "Kettlebell swings", unit: "kg", step: 4)
    static let press = ExerciseRef(key: "db_incline_press", name: "Incline chest press", unit: "kg per arm", step: 2.5)
    static let pullup = ExerciseRef(key: "bw_pullup", name: "Pull-ups", unit: "", step: 1)
    static let pushup = ExerciseRef(key: "bw_pushup", name: "Push-ups", unit: "", step: 1)
    static let burpee = ExerciseRef(key: "bw_burpee", name: "Burpees", unit: "", step: 1)
    static let squat = ExerciseRef(key: "bw_squat", name: "Squats", unit: "", step: 1)

    static func work(_ id: String, _ ex: ExerciseRef, target: Double? = nil, forMode: ForMode = .seconds, forValue: Double = 30) -> Step {
        .exercise(ExerciseStep(id: id, exercise: ex, target: target, forMode: forMode, forValue: forValue))
    }

    static func rest(_ id: String, _ seconds: Double) -> Step { .rest(RestStep(id: id, seconds: seconds)) }

    /// 2 rounds of: 30 s swings, 10 s rest, 30 s press, 10 s rest.
    static func interval() -> Runsheet {
        Runsheet(id: "i", title: "Interval", items: [.block(Block(
            id: "b", name: "B", repeatCount: 2,
            steps: [work("sw", swing, target: 28), rest("r1", 10), work("pr", press, target: 20), rest("r2", 10)]
        ))])
    }

    static func cindy() -> Runsheet {
        Runsheet(id: "c", title: "Cindy", items: [.block(Block(
            id: "b", name: "Cindy", repeatCount: 1, mode: .amrap,
            steps: [work("a", pullup, forMode: .reps, forValue: 5), work("b2", pushup, forMode: .reps, forValue: 10)],
            timeCapSec: 60
        ))])
    }
}

@Suite("expand")
struct ExpandTests {
    @Test("unrolls rounds and adds rest between them")
    func rounds() {
        let b = Block(id: "b", name: "B", repeatCount: 3, steps: [Fixtures.work("sw", Fixtures.swing)], restBetweenSec: 60)
        let slots = Runner.expand(Runsheet(title: "t", items: [.block(b)]))
        #expect(slots.map(\.kind) == [.work, .rest, .work, .rest, .work])
    }

    @Test("ladders scale reps per rung")
    func ladder() {
        let b = Block(
            id: "b", name: "B", repeatCount: 1, mode: .ladder,
            steps: [Fixtures.work("p", Fixtures.pullup, forMode: .reps, forValue: 21)],
            ladder: [21, 15, 9]
        )
        let slots = Runner.expand(Runsheet(title: "t", items: [.block(b)]))
        #expect(slots.map { $0.exercise?.forValue ?? 0 } == [21, 15, 9])
        #expect(slots[0].seconds == nil) // reps are user-paced
    }

    @Test("emom adds a wait-for-boundary rest each minute")
    func emom() {
        let b = Block(
            id: "b", name: "E", repeatCount: 2, mode: .emom,
            steps: [Fixtures.work("x", Fixtures.burpee, forMode: .reps, forValue: 5)],
            everySec: 60
        )
        let slots = Runner.expand(Runsheet(title: "t", items: [.block(b)]))
        #expect(slots.map(\.kind) == [.work, .rest, .work, .rest])
        #expect(slots[1].untilBoundary)
    }
}

@Suite("run")
struct RunTests {
    @Test("leads in, counts down, advances, and finishes")
    func lifecycle() {
        var s = Runner.start(Fixtures.interval(), now: 0)
        #expect(s.phase == .lead)
        s = Runner.tick(s, now: 5_000)
        #expect(s.phase == .running)
        #expect(s.i == 0)
        s = Runner.tick(s, now: 5_000 + 30_000) // 30 s swings
        #expect(s.i == 1)
        #expect(s.slots[1].kind == .rest)

        var t: Double = 35_000
        while t < 200_000, s.phase != .done {
            s = Runner.tick(s, now: t)
            t += 1_000
        }
        #expect(s.phase == .done)
        #expect(abs(Runner.elapsed(s, now: 200_000) - (s.endedAt ?? 0) / 1000) < 1)
    }

    @Test("pause freezes the countdown and resume restores it")
    func pauseResume() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.pause(s, now: 15_000) // 20 s left
        s = Runner.tick(s, now: 60_000)
        #expect(s.phase == .paused)
        s = Runner.resume(s, now: 60_000)
        #expect(((s.endsAt ?? 0) - 60_000) / 1000 == 20)
        #expect(s.pausedMs == 45_000)
    }

    @Test("extendRest moves the end of a running rest, and only a rest")
    func extendRest() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        #expect(Runner.extendRest(s, now: 6_000, by: 15) == s) // work: untouched
        s = Runner.advance(s, now: 20_000) // on to the 10 s rest, ends at 30 s
        s = Runner.extendRest(s, now: 21_000, by: 15)
        #expect(s.endsAt == 45_000)
        s = Runner.extendRest(s, now: 22_000, by: -60) // past now: ends on the next tick
        #expect(s.endsAt == 22_000)
        let t = Runner.tick(s, now: 22_000)
        #expect(t.slots[t.i].kind == .work)
    }

    @Test("extendRest while paused moves what is left")
    func extendRestPaused() {
        var s = Runner.advance(Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000), now: 20_000)
        s = Runner.pause(s, now: 25_000) // 5 s left
        s = Runner.extendRest(s, now: 26_000, by: 15)
        s = Runner.resume(s, now: 30_000)
        #expect(s.endsAt == 50_000)
    }

    @Test("adjust logs a change with the time into the step")
    func adjust() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.adjust(s, now: 12_000, target: 32)
        #expect(s.actuals[s.slots[0].id]?.changes == [Change(atSec: 7, target: 32)])
    }

    @Test("drop removes every later slot of that step")
    func drop() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.drop(s, now: 6_000, stepId: "pr")
        #expect(!s.slots.contains { $0.step.id == "pr" })
        #expect(s.slots.count == 5) // the last round's closing rest is not run
    }

    @Test("amrap stops at the cap and scores rounds + reps")
    func amrap() {
        var s = Runner.tick(Runner.start(Fixtures.cindy(), now: 0), now: 5_000)
        var t: Double = 5_000
        for _ in 0..<5 {
            t += 10_000
            s = Runner.advance(s, now: t)
        }
        s = Runner.tick(s, now: 5_000 + 61_000)
        #expect(s.phase == .done)
        let result = Runner.toResult(s, Fixtures.cindy(), now: 70_000)
        #expect(abs((result.score ?? 0) - 2.005) < 0.0005)
    }

    @Test("an amrap with an exercise dropped at the start scores rounds of what is left")
    func amrapDropped() {
        let sheet = Fixtures.cindy()
        let first = sheet.items.compactMap(\.asBlock)[0].steps.compactMap(\.asExercise)[0].id
        let per = sheet.items.compactMap(\.asBlock)[0].steps.compactMap(\.asExercise).count - 1
        var s = Runner.drop(Runner.tick(Runner.start(sheet, now: 0), now: 5_000), now: 5_000, stepId: first)
        var t: Double = 5_000
        for _ in 0..<(2 * per) {
            t += 5_000
            s = Runner.advance(s, now: t)
        }
        s = Runner.tick(s, now: 5_000 + 61_000)
        #expect(Runner.toResult(s, sheet, now: 70_000).score == 2)
    }

    @Test("a pace rounds the whole time, never 1:60")
    func paceClock() {
        #expect(Targets.clock(119.6) == "2:00" && Targets.clock(59.4) == "0:59")
    }

    @Test("a load set on a later round carries back to the rest of that step")
    func carriesForward() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.adjust(s, now: 6_000, target: 32)
        // Round two's swings slot is index 4; it inherits the change made in round one.
        #expect(Runner.effectiveTarget(s, 4) == 32)
    }

    @Test("a step changed from the overview applies from there to the end")
    func adjustAhead() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.adjustStep(s, stepId: "pr", target: 24)
        #expect(Runner.plannedTarget(s, stepId: "pr") == 24)
        #expect(Runner.effectiveTarget(s, 6) == 24) // round two's press, too
    }

    @Test("a new part parks the timer until Start block")
    func parksBetweenParts() {
        let sheet = Runsheet(id: "two", title: "Two", items: [
            .block(Block(id: "b1", name: "One", repeatCount: 1, steps: [Fixtures.work("a", Fixtures.swing)])),
            .block(Block(id: "b2", name: "Two", repeatCount: 1, steps: [Fixtures.work("b", Fixtures.press)])),
        ])
        var s = Runner.tick(Runner.start(sheet, now: 0), now: 5_000)
        s = Runner.tick(s, now: 5_000 + 30_000)
        #expect(s.phase == .ready)
        #expect(s.i == 1)
        s = Runner.startBlock(s, now: 40_000)
        #expect(s.phase == .lead) // a timed block gets its Get ready
        s = Runner.tick(s, now: 45_000)
        #expect(s.phase == .running)
    }

    @Test("toResult carries the adjusted target and the reps that were done")
    func result() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.adjust(s, now: 6_000, target: 32)
        var t: Double = 35_000
        while t < 200_000, s.phase != .done {
            s = Runner.tick(s, now: t)
            t += 1_000
        }
        let result = Runner.toResult(s, Fixtures.interval(), now: 200_000)
        #expect(result.steps.first { $0.stepId == "sw" }?.target == 32)
        #expect(result.steps.first { $0.stepId == "pr" }?.target == 20)
        #expect(result.completed == true)
    }
}

/// Ported one for one from `runner.test.ts`: same cases, same names (specs/unified-editing.md).
@Suite("replan: editing what is still to come")
struct ReplanTests {
    /// 2 rounds of swings, then 3 rounds of press, then 10 squats.
    static func plan() -> Runsheet {
        Runsheet(id: "p", title: "Plan", items: [
            .block(Block(id: "b1", name: "Swings", repeatCount: 2, steps: [Fixtures.work("sw", Fixtures.swing, target: 28)])),
            .block(Block(id: "b2", name: "Press", repeatCount: 3, steps: [Fixtures.work("pr", Fixtures.press, target: 20)])),
            .block(Block(id: "b3", name: "Squats", repeatCount: 1, steps: [Fixtures.work("sq", Fixtures.squat, forMode: .reps, forValue: 10)])),
        ])
    }

    static func withRounds(_ r: Runsheet, _ id: String, _ repeatCount: Int) -> Runsheet {
        Edit.updateBlock(r, id: id) { $0.repeatCount = repeatCount }
    }

    @Test("changing the next block's rounds from 3 to 4 adds one round after the cursor and leaves done slots and their actuals unchanged")
    func nextBlockRounds() {
        var s = Runner.tick(Runner.start(Self.plan(), now: 0), now: 5_000) // swings, round 1
        s = Runner.adjust(s, now: 6_000, target: 32)
        s = Runner.advance(s, now: 35_000) // round 1 done, round 2 running
        let before = s
        s = Runner.replan(s, Self.withRounds(Self.plan(), "b2", 4), now: 36_000)
        #expect(s.i == 1)
        #expect(s.phase == .running)
        #expect(Array(s.slots.prefix(2)) == Array(before.slots.prefix(2)))
        #expect(s.actuals[before.slots[0].id] == before.actuals[before.slots[0].id])
        #expect(s.slots.filter { $0.blockId == "b2" }.count == 4)
        #expect(s.slots.count == 2 + 4 + 1)
        #expect(Set(s.slots.map(\.id)).count == s.slots.count)
    }

    @Test("a block moved up runs next, and a block already done never runs again")
    func movedUp() {
        var s = Runner.tick(Runner.start(Self.plan(), now: 0), now: 5_000)
        s = Runner.advance(s, now: 35_000)
        s = Runner.advance(s, now: 65_000) // parked at the press gate
        #expect(s.phase == .ready)
        let items = Self.plan().items
        var moved = Self.plan()
        moved.items = [items[2], items[1], items[0]]
        s = Runner.replan(s, moved, now: 66_000)
        #expect(s.phase == .ready)
        #expect(s.i == 2)
        #expect(s.slots.dropFirst(2).map(\.blockId) == ["b3", "b2", "b2", "b2"])
        #expect(s.slots.map(\.part) == [0, 0, 1, 2, 2, 2])
        #expect(s.slots.allSatisfy { $0.parts == 3 })
        s = Runner.startBlock(s, now: 70_000)
        #expect(Runner.current(s)?.step.id == "sq")
    }

    @Test("a swap and a load set ahead survive the replan")
    func carries() {
        var s = Runner.tick(Runner.start(Self.plan(), now: 0), now: 5_000)
        s = Runner.swap(s, now: 6_000, stepId: "sq", to: Fixtures.pushup, target: nil)
        s = Runner.adjustStep(s, stepId: "pr", target: 24)
        s = Runner.replan(s, Self.withRounds(Self.plan(), "b2", 4), now: 7_000)
        #expect(s.slots.filter { $0.step.id == "sq" }.allSatisfy { $0.exercise?.exercise.key == "bw_pushup" })
        #expect(Runner.plannedTarget(s, stepId: "pr") == 24)
        #expect(s.slots.filter { $0.step.id == "pr" }.count == 4)
    }

    @Test("during the count-in the whole session is rebuilt")
    func countIn() {
        var s = Runner.start(Self.plan(), now: 0)
        s = Runner.replan(s, Self.withRounds(Self.plan(), "b1", 3), now: 1_000)
        #expect(s.phase == .lead)
        #expect(s.slots.filter { $0.blockId == "b1" }.count == 3)
    }

    @Test("removing everything still to come ends the session at the gate")
    func nothingLeft() {
        var s = Runner.tick(Runner.start(Self.plan(), now: 0), now: 5_000)
        s = Runner.advance(s, now: 35_000)
        s = Runner.advance(s, now: 65_000)
        var only = Self.plan()
        only.items = [only.items[0]]
        s = Runner.replan(s, only, now: 66_000)
        #expect(s.phase == .done)
        #expect(s.slots.count == 2)
    }
}

/// What the workout screen shows is what the session runs: last-used numbers are seeded there,
/// once, and the runner takes the sheet as handed over.
@Suite("session runner")
struct SessionRunnerTests {
    static let sprint = ExerciseRef(key: "sprint", name: "Treadmill sprints", unit: "kph", step: 0.5)

    /// 2 rounds of 30 s sprints at 10 kph, as written — no incline.
    static func sprints() -> Runsheet {
        Runsheet(id: "sp", title: "Sprints", items: [.block(Block(
            id: "b", name: "Sprints", repeatCount: 2,
            steps: [Fixtures.work("s1", sprint, target: 10), Fixtures.rest("r1", 30)]
        ))])
    }

    /// Last week's session: 12 kph at 1% incline.
    static func history() -> [SessionResult] {
        [SessionResult(
            runsheetId: "sp", title: "Sprints", startedAt: "2026-09-13T17:00:00.000Z",
            steps: [StepResult(stepId: "s1", exerciseKey: "sprint", target: 12, incline: 1, reps: nil, success: true)]
        )]
    }

    @Test("what is set on the workout screen is what the session starts with")
    @MainActor
    func screenIsWhatRuns() {
        // The screen seeds once, before the numbers are seen.
        let seeded = Settings.withLastUsed(Self.sprints(), results: Self.history())
        #expect(seeded.exerciseSteps.first?.target == 12)
        #expect(seeded.exerciseSteps.first?.incline == 1)
        // Then the incline is set to 5 on the screen, the way its sheet does it.
        let edited = Edit.updateStep(seeded, id: "s1") { $0.incline = 5 }
        let runner = SessionRunner(runsheet: edited)
        #expect(Runner.effectiveIncline(runner.state, 0) == 5)
        #expect(Runner.effectiveTarget(runner.state, 0) == 12)
    }

    // Step ids are per workout: "s1" is a step in hundreds of catalogue workouts.
    @Test("a step id from another workout does not seed this one")
    func noLeakAcrossWorkouts() {
        let other = SessionResult(runsheetId: "other", title: "Other", startedAt: "2026-09-20T17:00:00.000Z",
                                  steps: [StepResult(stepId: "s1", exerciseKey: "db_incline_press", target: 40, incline: 3, reps: nil, success: true)])
        let seeded = Settings.withLastUsed(Self.sprints(), results: Self.history() + [other])
        #expect(seeded.exerciseSteps.first?.target == 12)
        #expect(seeded.exerciseSteps.first?.incline == 1)
        #expect(Settings.lastUsed([other], workout: Self.sprints())["step:s1"] == nil)
    }

    @Test("an edited copy starts on the numbers logged against the original")
    func copyInherits() {
        var copy = Self.sprints()
        copy.id = "u-copy"
        copy.copyOf = "sp"
        let elsewhere = SessionResult(runsheetId: "other", title: "Other", startedAt: "2026-09-20T17:00:00.000Z",
                                      steps: [StepResult(stepId: "z", exerciseKey: "sprint", target: 9, incline: nil, reps: nil, success: true)])
        let seeded = Settings.withLastUsed(copy, results: Self.history() + [elsewhere])
        #expect(seeded.exerciseSteps.first?.target == 12)
        #expect(seeded.exerciseSteps.first?.incline == 1)
    }

    @Test("a step whose id now holds another exercise is not this one's history")
    func stepHoldsAnotherExercise() {
        let mine = SessionResult(runsheetId: "sp", title: "Sprints", startedAt: "2026-09-20T17:00:00.000Z",
                                 steps: [StepResult(stepId: "s1", exerciseKey: "bb_bench_press", target: 80, incline: nil, reps: nil, success: true)])
        let seeded = Settings.withLastUsed(Self.sprints(), results: Self.history() + [mine])
        #expect(seeded.exerciseSteps.first?.target == 12)
    }

    @Test("the runner leaves every target and incline exactly as passed")
    @MainActor
    func verbatim() {
        let sheet = Edit.updateStep(Self.sprints(), id: "s1") { $0.target = 14; $0.incline = 3 }
        let runner = SessionRunner(runsheet: sheet)
        #expect(runner.runsheet == sheet)
        #expect(runner.state.slots.compactMap { $0.exercise?.target } == [14, 14])
        #expect(runner.state.slots.compactMap { $0.exercise?.incline } == [3, 3])
    }

    @Test("the timer's incline line reads the incline and follows a change from the sheet")
    @MainActor
    func inclineLine() throws {
        let sheet = Edit.updateStep(Self.sprints(), id: "s1") { $0.incline = 5 }
        let runner = SessionRunner(runsheet: sheet)
        let step = try #require(runner.slot?.exercise)
        #expect(TimerView.inclineLabel(runner.incline, for: step) == "5% incline")
        runner.setStepIncline("s1", 6)
        #expect(runner.incline == 6)
        #expect(TimerView.inclineLabel(runner.incline, for: step) == "6% incline")
        SessionRunner.clearSaved() // the change wrote a crash-safety copy; leave none behind
    }

    @Test("the result carries the list the workout was started from", arguments: SessionOrigin.allCases)
    @MainActor
    func startedFrom(_ origin: SessionOrigin) {
        let runner = SessionRunner(runsheet: Fixtures.interval(), startedFrom: origin)
        #expect(runner.result().startedFrom == origin.rawValue)
    }

    @Test("a session started without a known origin writes none")
    @MainActor
    func noOrigin() {
        #expect(SessionRunner(runsheet: Fixtures.interval()).result().startedFrom == nil)
    }

    @Test("a step with no incline that is not on a treadmill has no incline line")
    @MainActor
    func noInclineLine() throws {
        let runner = SessionRunner(runsheet: Fixtures.interval())
        let step = try #require(runner.slot?.exercise)
        #expect(TimerView.inclineLabel(runner.incline, for: step) == nil)
    }
}

/// Ported from the 'session safety' block of `runner.test.ts`.
@Suite("session safety")
struct SessionSafetyTests {
    static func warmThenCindy() -> Runsheet {
        Runsheet(id: "wc", title: "Warm-up then Cindy", items: [.step(Fixtures.work("wu", Fixtures.squat))] + Fixtures.cindy().items)
    }

    @Test("a pause before a capped block does not stretch its cap")
    func pauseBeforeBlock() {
        var s = Runner.tick(Runner.start(Self.warmThenCindy(), now: 0), now: 5_000)
        s = Runner.pause(s, now: 10_000)
        s = Runner.resume(s, now: 110_000)
        s = Runner.tick(s, now: 135_000)
        #expect(s.phase == .ready)
        s = Runner.tick(Runner.startBlock(s, now: 140_000), now: 145_000) // Get ready, then the block
        #expect(Runner.blockElapsed(s, now: 155_000) == 10)
        s = Runner.tick(s, now: 145_000 + 61_000)
        #expect(s.phase == .done)
    }

    @Test("a pause inside a capped block still extends that block")
    func pauseInsideBlock() {
        var s = Runner.tick(Runner.start(Fixtures.cindy(), now: 0), now: 5_000)
        s = Runner.pause(s, now: 15_000)
        s = Runner.resume(s, now: 45_000)
        #expect(Runner.blockElapsed(s, now: 45_000) == 10)
        s = Runner.tick(s, now: 5_000 + 61_000)
        #expect(s.phase == .running)
        s = Runner.tick(s, now: 5_000 + 30_000 + 61_000)
        #expect(s.phase == .done)
    }

    @Test("an amrap runs to its cap however many rounds are done")
    func amrapOpenEnded() {
        var s = Runner.tick(Runner.start(Fixtures.cindy(), now: 0), now: 5_000)
        var t: Double = 5_000
        for _ in 0..<20 {
            t += 2_000
            s = Runner.advance(s, now: t)
        }
        #expect(s.phase == .running)
        #expect(s.blockDone["b"] == 20)
        #expect(Runner.current(s)?.roundLabel == "Round 11")
        s = Runner.tick(s, now: 5_000 + 61_000)
        #expect(s.phase == .done)
        #expect(Runner.toResult(s, Fixtures.cindy(), now: 70_000).score == 10)
    }

    @Test("a swap keeps the exercise and load of the rounds already done")
    func swapKeepsDone() {
        var s = Runner.tick(Runner.start(Fixtures.interval(), now: 0), now: 5_000)
        s = Runner.adjust(s, now: 6_000, target: 32)
        for t in [20_000.0, 21_000, 22_000, 23_000] { s = Runner.advance(s, now: t) }
        s = Runner.swap(s, now: 24_000, stepId: "sw", to: Fixtures.squat, target: 10)
        var t: Double = 25_000
        while s.phase != .done {
            s = Runner.advance(s, now: t)
            t += 1_000
        }
        let sw = Runner.toResult(s, Fixtures.interval(), now: 40_000).steps.filter { $0.stepId == "sw" }
        #expect(sw.map(\.exerciseKey) == ["kb_swing", "bw_squat"])
        #expect(sw.map(\.target) == [32, 10])
    }

    @Test("the workout is handed to the store when it finishes, once, and the copy on disk stays")
    @MainActor
    func deliversAtFinish() throws {
        try SessionRunner.$savedName.withValue("test-\(UUID().uuidString).json") { try deliversAtFinishBody() }
    }

    @MainActor
    private func deliversAtFinishBody() throws {
        let runner = SessionRunner(runsheet: Fixtures.interval())
        var delivered: [SessionResult] = []
        runner.onFinished = { delivered.append($0) }
        runner.done()
        runner.done()
        runner.finish()
        runner.done()
        #expect(delivered.count == 1)
        #expect(delivered.first?.id == SessionRunner.rowId(runner.state))
        #expect(runner.finalResult == delivered.first)
        let saved = try #require(SessionRunner.readSaved())
        #expect(saved.state.phase == .done)
        SessionRunner.clearSaved(startedAt: saved.state.startedAt + 1)
        #expect(SessionRunner.readSaved() != nil)
        SessionRunner.clearSaved(startedAt: saved.state.startedAt)
        #expect(SessionRunner.readSaved() == nil)
    }
}

/// Ported from 'honest logging' in `runner.test.ts` and 'last time, on the row' in `last-used.test.ts`.
@Suite("honest logging")
struct HonestLoggingTests {
    static func press() -> Runsheet {
        Runsheet(id: "p", title: "Press", items: [.block(Block(
            id: "b", name: "B", repeatCount: 3,
            steps: [Fixtures.work("pr", Fixtures.press, target: 20, forMode: .reps, forValue: 8)]
        ))])
    }

    @Test("logs each set with the reps counted and the load in hand")
    func perSet() {
        var s = Runner.tick(Runner.start(Self.press(), now: 0), now: 5_000)
        s = Runner.setReps(s, reps: 10)
        s = Runner.advance(s, now: 20_000)
        s = Runner.adjust(s, now: 21_000, target: 22.5)
        s = Runner.advance(s, now: 40_000)
        s = Runner.setReps(s, reps: 6)
        s = Runner.advance(s, now: 60_000)
        let pr = Runner.toResult(s, Self.press(), now: 60_000).steps[0]
        #expect(pr.sets == [SetResult(reps: 10, load: 20, at: 20), SetResult(reps: 8, load: 22.5, at: 40), SetResult(reps: 6, load: 22.5, at: 60)])
        #expect(pr.reps == [10, 8, 6])
    }

    @Test("the stepper counts from the plan and logs what it shows")
    @MainActor
    func stepper() {
        SessionRunner.$savedName.withValue("test-\(UUID().uuidString).json") { stepperBody() }
    }

    @MainActor
    private func stepperBody() {
        let runner = SessionRunner(runsheet: Self.press())
        runner.done() // lead-in → first set
        #expect(runner.reps == 8)
        runner.nudgeReps(1)
        runner.nudgeReps(1)
        #expect(runner.reps == 10)
        runner.done()
        runner.finish()
        #expect(runner.result().steps[0].sets?.first?.reps == 10)
        SessionRunner.clearSaved()
    }

    private let bench = ExerciseStep(id: "e2", exercise: Fixtures.press, target: 15, forMode: .reps, forValue: 8)

    private func session(_ at: String, _ steps: [StepResult], runsheet: String = "u-1") -> SessionResult {
        SessionResult(runsheetId: runsheet, title: nil, startedAt: at, steps: steps, id: "s-\(at)")
    }

    @Test("shows the heaviest set of the newest session")
    func newestTopSet() {
        let label = LastTime.label([
            session("2026-09-01T10:00:00Z", [StepResult(stepId: "e2", exerciseKey: "db_incline_press", sets: [SetResult(reps: 8, load: 60)])]),
            session("2026-09-10T10:00:00Z", [StepResult(stepId: "e2", exerciseKey: "db_incline_press", sets: [SetResult(reps: 8, load: 55), SetResult(reps: 8, load: 57.5), SetResult(reps: 6, load: 57.5)])]),
        ], for: bench)
        #expect(label == "last time 57.5 × 8")
    }

    @Test("falls back to the same exercise elsewhere, and to results logged before sets")
    func fallback() {
        let label = LastTime.label([session("2026-09-02T10:00:00Z", [StepResult(stepId: "zz", exerciseKey: "db_incline_press", target: 20, reps: [8, 10])], runsheet: "other")], for: bench)
        #expect(label == "last time 20 × 10")
        #expect(LastTime.label([], for: bench) == nil)
    }

    @Test("reads the step of this workout first, not the same step id of another")
    func stepOfThisWorkout() {
        let u1 = Runsheet(id: "u-1", title: "Push", items: [])
        let results = [
            session("2026-09-01T10:00:00Z", [StepResult(stepId: "zz", exerciseKey: "db_incline_press", sets: [SetResult(reps: 8, load: 50)])]),
            session("2026-09-03T10:00:00Z", [StepResult(stepId: "e2", exerciseKey: "db_incline_press", sets: [SetResult(reps: 8, load: 60)])]),
            session("2026-09-05T10:00:00Z", [StepResult(stepId: "e2", exerciseKey: "db_incline_press", sets: [SetResult(reps: 12, load: 30)])], runsheet: "u-other"),
        ]
        #expect(LastTime.set(results, for: bench, in: u1) == SetResult(reps: 8, load: 60))
        #expect(LastTime.sets(results, for: bench, in: u1) == [SetResult(reps: 8, load: 60)])
        // Another workout has no step history of its own here, so it gets the exercise's newest.
        #expect(LastTime.set(results, for: bench, in: Runsheet(id: "u-third", title: "Third", items: [])) == SetResult(reps: 12, load: 30))
        // An edited copy reads the original's step.
        var copy = Runsheet(id: "u-copy", title: "Copy", items: [])
        copy.copyOf = "u-1"
        #expect(LastTime.set(results, for: bench, in: copy) == SetResult(reps: 8, load: 60))
    }
}

/// The progress bar's blocks (Nick, 25 Dec 2026). The same cases as `segments` in runner.test.ts.
@Suite("segments")
struct SegmentsTests {
    private func sheet() -> Runsheet {
        Runsheet(id: "s", title: "S", items: [
            .block(Block(id: "b1", name: "One", repeatCount: 1, steps: [Fixtures.work("a", Fixtures.swing, forValue: 30)])),
            .step(Fixtures.rest("r", 30)),
            .block(Block(id: "b2", name: "Two", repeatCount: 1, steps: [Fixtures.work("b", Fixtures.press, forValue: 60)])),
        ])
    }

    @Test("one share per block by its length, a loose rest joining the block before it")
    func shares() {
        let s = Runner.start(sheet(), now: 0)
        let segments = Runner.segments(s)
        #expect(segments.count == 2)
        #expect(abs(segments.reduce(0, +) - 1) < 1e-9)
        let total = s.slots.reduce(0.0) { $0 + Runner.slotEstimate($1) }
        let first = s.slots.filter { $0.blockId == "b1" || $0.blockId == nil }.reduce(0.0) { $0 + Runner.slotEstimate($1) }
        #expect(abs(segments[0] - first / total) < 1e-9)
        #expect(Runner.segments(Runner.start(Fixtures.interval(), now: 0)) == [1])
    }

    @Test("the fill crosses a cut as its block ends")
    func fills() {
        #expect(Runner.fills([0.5, 0.25, 0.25], overall: 0) == [0, 0, 0])
        #expect(Runner.fills([0.5, 0.25, 0.25], overall: 0.25) == [0.5, 0, 0])
        #expect(Runner.fills([0.5, 0.25, 0.25], overall: 0.5) == [1, 0, 0])
        #expect(Runner.fills([0.5, 0.25, 0.25], overall: 0.625) == [1, 0.5, 0])
        #expect(Runner.fills([0.5, 0.25, 0.25], overall: 1) == [1, 1, 1])
    }
}
