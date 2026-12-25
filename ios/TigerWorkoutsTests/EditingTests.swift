import Foundation
import Testing
@testable import TigerWorkouts

@Suite("editing")
struct EditingTests {
    private let swing = LibraryExerciseFixture.make(key: "kb_swing", name: "Kettlebell swings", unit: "kg", step: 4, group: .kettlebell)
    private let walk = LibraryExerciseFixture.make(key: "incline_walk", name: "Incline walk", unit: "kph", step: 0.5, group: .walk)

    private func sheetWithOneBlock() -> (Runsheet, String) {
        var r = Edit.newRunsheet(creator: "Nick")
        r.title = "Mine"
        let blockId = r.items.compactMap(\.asBlock)[0].id
        r = Edit.addExercise(r, to: blockId, exercise: swing)
        return (r, blockId)
    }

    @Test("a new workout starts with one empty block and says what is missing")
    func newWorkout() {
        let r = Edit.newRunsheet(creator: "Nick")
        #expect(r.items.count == 1)
        #expect(r.items.compactMap(\.asBlock).first?.steps.isEmpty == true)
        #expect(Edit.problem(with: r) == "Give it a name.")

        var named = r
        named.title = "Mine"
        #expect(Edit.problem(with: named) == "Add at least one exercise.")
    }

    @Test("a new workout's id is a whole UUID: ids are one key across every account")
    func workoutIdIsUnique() {
        let id = Edit.newRunsheet(creator: nil).id ?? ""
        #expect(id.hasPrefix("w-") && UUID(uuidString: String(id.dropFirst(2))) != nil)
    }

    @Test("an empty block blocks saving even when there are exercises elsewhere")
    func emptyBlock() {
        var (r, _) = sheetWithOneBlock()
        #expect(Edit.problem(with: r) == nil)
        r = Edit.addBlock(r)
        #expect(Edit.problem(with: r) == "Every block needs a step in it.")
    }

    @Test("duplicating an exercise puts the same one straight after it, under its own id")
    func duplicateStep() throws {
        let row = ExerciseStep(id: "a", exercise: swing.ref, target: 24, forMode: .reps, forValue: 12)
        let other = ExerciseStep(id: "c", exercise: walk.ref, target: 5, forMode: .seconds, forValue: 30)
        var r = Runsheet(id: "w", title: "Mine")
        r.items = [.block(Block(id: "b", name: "Circuit", repeatCount: 3, mode: .rounds, steps: [.exercise(row), .exercise(other)])), .step(.exercise(ExerciseStep(id: "l", exercise: walk.ref, target: 6, forMode: .seconds, forValue: 60)))]

        let inBlock = Edit.duplicateStep(r, stepId: "a")
        let steps = try #require(inBlock.items.first?.asBlock).steps.compactMap(\.asExercise)
        #expect(steps.map(\.exercise.key) == ["kb_swing", "kb_swing", "incline_walk"])
        #expect(steps[1].target == 24 && steps[1].forValue == 12)
        #expect(Set(steps.map(\.id)).count == 3 && steps[0].id == "a")

        let loose = Edit.duplicateStep(r, stepId: "l")
        #expect(loose.items.count == 3 && loose.items[2].asStep?.asExercise?.target == 6)
        #expect(loose.items[2].id != "l")
        #expect(Edit.duplicateStep(r, stepId: "gone") == r)
    }

    @Test("one exercise done for sets is duplicated as its own block, so both keep their set grid")
    func duplicateStraightSets() throws {
        let press = ExerciseStep(id: "a", exercise: swing.ref, target: 24, forMode: .reps, forValue: 8)
        var r = Runsheet(id: "w", title: "Mine")
        r.items = [.block(Block(id: "b", name: "Swings", repeatCount: 4, mode: .rounds, steps: [.exercise(press)], restBetweenSec: 90)), .block(Block(id: "z", name: "Last"))]
        let blocks = Edit.duplicateStep(r, stepId: "a").items.compactMap(\.asBlock)
        #expect(blocks.map(\.name) == ["Swings", "Swings", "Last"])
        #expect(blocks[1].straightSetStep?.target == 24 && blocks[1].repeatCount == 4 && blocks[1].restBetweenSec == 90)
        #expect(blocks[1].id != "b" && blocks[1].straightSetStep?.id != "a")
    }

    @Test("adding lands in the right place, with a sensible default")
    func adding() {
        let (r, blockId) = sheetWithOneBlock()
        let block = r.items.compactMap(\.asBlock).first { $0.id == blockId }
        #expect(block?.steps.count == 1)
        // Four notches of the exercise's own step: 16 kg on a bell that moves in fours.
        #expect(block?.steps.first?.asExercise?.target == 16)

        let withWalk = Edit.addExercise(r, to: nil, exercise: walk)
        #expect(withWalk.items.count == 2)
        // A treadmill starts at a walking pace, not at four times its increment.
        #expect(withWalk.items.last?.asStep?.asExercise?.target == 10)

        let withRest = Edit.addRest(withWalk, to: blockId, seconds: 45)
        #expect(withRest.items.compactMap(\.asBlock).first?.steps.count == 2)
    }

    @Test("an edited copy keeps the program day and step ids, and points back at the original")
    func duplicate() {
        var (original, _) = sheetWithOneBlock()
        original.program = ProgramRef(name: "StrongLifts 5×5", day: "A", order: 1)
        let copy = Edit.duplicate(original, creator: "Nick")
        #expect(copy.id != original.id)
        #expect(copy.title == "Mine (mine)")
        // Sessions key their loads by step id and are found by runsheet id: the copy keeps both
        // threads, so Up next, last time, pace and stalls carry on from the original's history.
        #expect(copy.exerciseSteps.map(\.id) == original.exerciseSteps.map(\.id))
        #expect(copy.program == original.program)
        #expect(copy.copyOf == original.key)
        #expect(copy.lineage == [copy.key, original.key])
        #expect(Edit.duplicate(copy, creator: "Nick").copyOf == original.key)
    }

    @Test("one copy per original: the original's page finds the copy you already made")
    func copyOfOriginal() {
        let (original, _) = sheetWithOneBlock()
        let copy = Edit.duplicate(original, creator: "Nick")
        let other = Edit.duplicate(Runsheet(id: "w-other", title: "Other"), creator: "Nick")
        #expect(Edit.copy(of: original, in: [other, copy])?.key == copy.key)
        #expect(Edit.copy(of: copy, in: [other, copy]) == nil, "a copy is its own page")
        #expect(Edit.copy(of: original, in: [other]) == nil)
    }

    @Test("removing and reordering")
    func removeAndMove() {
        var (r, blockId) = sheetWithOneBlock()
        r = Edit.addRest(r, to: blockId, seconds: 30)
        r = Edit.addExercise(r, to: blockId, exercise: walk)
        let steps = r.items.compactMap(\.asBlock)[0].steps
        #expect(steps.count == 3)

        let moved = Edit.moveSteps(r, in: blockId, from: [2], to: 0)
        #expect(moved.items.compactMap(\.asBlock)[0].steps.first?.id == steps[2].id)

        let removed = Edit.removeStep(r, stepId: steps[1].id)
        #expect(removed.items.compactMap(\.asBlock)[0].steps.count == 2)

        let gone = Edit.remove(r, itemId: blockId)
        #expect(gone.items.isEmpty)
    }

    @Test("blocks reorder without losing their steps")
    func moveBlocks() {
        var (r, first) = sheetWithOneBlock()
        r = Edit.addBlock(r)
        let second = r.items.compactMap(\.asBlock)[1].id
        r = Edit.addExercise(r, to: second, exercise: walk)

        let moved = Edit.moveItems(r, from: [1], to: 0)
        #expect(moved.items.map(\.id) == [second, first])
        #expect(moved.items.compactMap(\.asBlock)[0].steps.first?.asExercise?.exercise.key == "incline_walk")
    }

    @Test("an update touches one step and leaves its neighbours alone")
    func updating() {
        var (r, blockId) = sheetWithOneBlock()
        r = Edit.addExercise(r, to: blockId, exercise: walk)
        let target = r.exerciseSteps[0]
        let neighbour = r.exerciseSteps[1]

        let changed = Edit.updateStep(r, id: target.id) { $0.target = 32; $0.forMode = .reps; $0.forValue = 15 }
        #expect(changed.exerciseSteps.first { $0.id == target.id }?.target == 32)
        #expect(changed.exerciseSteps.first { $0.id == target.id }?.forValue == 15)
        #expect(changed.exerciseSteps.first { $0.id == neighbour.id }?.target == neighbour.target)

        let blocked = Edit.updateBlock(r, id: blockId) { $0.repeatCount = 5; $0.mode = .amrap; $0.timeCapSec = 600 }
        #expect(blocked.items.compactMap(\.asBlock)[0].runMode == .amrap)
        #expect(blocked.items.compactMap(\.asBlock)[0].modeLabel == "AMRAP 10:00")
    }

    @Test("an edited workout survives the round trip to the server and back")
    func roundTrip() {
        var (r, blockId) = sheetWithOneBlock()
        r = Edit.addRest(r, to: blockId, seconds: 30)
        r = Edit.updateBlock(r, id: blockId) { $0.repeatCount = 8; $0.restBetweenSec = 60 }

        let data = try! JSONEncoder().encode(r)
        let back = try! JSONDecoder().decode(Runsheet.self, from: data)
        #expect(back.title == r.title)
        #expect(back.items.compactMap(\.asBlock)[0].repeatCount == 8)
        #expect(back.items.compactMap(\.asBlock)[0].restBetweenSec == 60)
        #expect(back.exerciseSteps.map(\.id) == r.exerciseSteps.map(\.id))
        // And it still runs: the engine has to be able to expand what the editor wrote.
        #expect(Runner.expand(back).count == 8 + 7)
    }

    // MARK: - One drag moves a step anywhere, and a block by its header

    /// Block A [swing], Block B [walk, rest]. Rows: hA swing addA hB walk rest addB.
    private func twoBlocks() -> (Runsheet, a: String, b: String) {
        var (r, a) = sheetWithOneBlock()
        r = Edit.addBlock(r)
        let b = r.items.compactMap(\.asBlock)[1].id
        r = Edit.addExercise(r, to: b, exercise: walk)
        r = Edit.addRest(r, to: b)
        return (r, a, b)
    }

    private func names(_ r: Runsheet) -> [[String]] {
        r.items.map { item in
            switch item {
            case .block(let b): [b.id] + b.steps.map { $0.asExercise?.exercise.name ?? "rest" }
            case .step(let s): [s.asExercise?.exercise.name ?? "rest"]
            case .ref: []
            }
        }
    }

    @Test("dragging a block header to the top moves the whole block, steps and all")
    func moveBlockUp() {
        let (r, a, b) = twoBlocks()
        let moved = Edit.moveRow(r, from: 3, to: 0)
        #expect(names(moved) == [[b, "Incline walk", "rest"], [a, "Kettlebell swings"]])
    }

    @Test("dragging a block header below the last row moves it to the end")
    func moveBlockDown() {
        let (r, a, b) = twoBlocks()
        let moved = Edit.moveRow(r, from: 0, to: Edit.rows(r).count)
        #expect(names(moved) == [[b, "Incline walk", "rest"], [a, "Kettlebell swings"]])
    }

    @Test("a step dragged under another block's header joins that block")
    func moveStepBetweenBlocks() {
        let (r, a, b) = twoBlocks()
        let moved = Edit.moveRow(r, from: 1, to: 5) // swing lands after walk
        #expect(names(moved) == [[a], [b, "Incline walk", "Kettlebell swings", "rest"]])
    }

    @Test("a step dragged above every block stands on its own at the top")
    func moveStepToTop() {
        let (r, a, b) = twoBlocks()
        let moved = Edit.moveRow(r, from: 4, to: 0)
        #expect(names(moved) == [["Incline walk"], [a, "Kettlebell swings"], [b, "rest"]])
    }

    @Test("mid-session, nothing moves above what is done or running")
    func lockedStaysPut() {
        let (r, a, _) = twoBlocks()
        #expect(Edit.moveRow(r, from: 3, to: 0, locked: [a]) == r)
        #expect(Edit.moveRow(r, from: 4, to: 1, locked: [a]) == r)
        #expect(Edit.moveRow(r, from: 5, to: 4, locked: [a]) != r)
    }

    /// A done, B running, then C [swing] and D [walk]. Rows: hA swing addA hB walk rest addB hC swing addC hD walk addD.
    private func fourBlocks() -> (Runsheet, ids: [String]) {
        var (r, _, _) = twoBlocks()
        r = Edit.addBlock(r)
        r = Edit.addBlock(r)
        let ids = r.items.map(\.id)
        r = Edit.addExercise(r, to: ids[2], exercise: swing)
        r = Edit.addExercise(r, to: ids[3], exercise: walk)
        return (r, ids)
    }

    @Test("mid-session, a block dropped above what is done or running lands right after the running block")
    func clampAboveLocked() {
        let (r, ids) = fourBlocks()
        let locked: Set<String> = [ids[0], ids[1]]
        let header = Edit.rows(r).firstIndex(of: .block(ids[3]))!
        let moved = Edit.moveRowClamped(r, from: header, to: 0, locked: locked)
        #expect(moved.clamped)
        #expect(moved.sheet.items.map(\.id) == [ids[0], ids[1], ids[3], ids[2]])
        #expect(names(moved.sheet).last == [ids[2], "Kettlebell swings"], "every block keeps its steps")
        // Dropped right under the running block: where it was asked to go, no message.
        let below = Edit.rows(r).firstIndex(of: .block(ids[2]))!
        let plain = Edit.moveRowClamped(r, from: header, to: below, locked: locked)
        #expect(!plain.clamped)
        #expect(plain.sheet.items.map(\.id) == [ids[0], ids[1], ids[3], ids[2]])
        // A running block never moves, and a step still cannot go above it.
        #expect(Edit.moveRowClamped(r, from: Edit.rows(r).firstIndex(of: .block(ids[1]))!, to: 0, locked: locked).sheet == r)
    }

    @Test("the reorder view moves whole blocks and clamps above the locked ones")
    func reorderCards() {
        let (r, ids) = fourBlocks()
        let swapped = Edit.moveCard(r, from: [3], to: 2)
        #expect(swapped.sheet.items.map(\.id) == [ids[0], ids[1], ids[3], ids[2]])
        #expect(names(swapped.sheet)[2] == [ids[3], "Incline walk"])
        let top = Edit.moveCard(r, from: [2], to: 0)
        #expect(top.sheet.items.map(\.id) == [ids[2], ids[0], ids[1], ids[3]])
        #expect(!top.clamped)
        let clamped = Edit.moveCard(r, from: [3], to: 0, locked: [ids[0], ids[1]])
        #expect(clamped.clamped)
        #expect(clamped.sheet.items.map(\.id) == [ids[0], ids[1], ids[3], ids[2]])
        #expect(Edit.moveCard(r, from: [0], to: 4, locked: [ids[0]]).sheet == r, "a locked card never moves")
    }

    @Test("the add row never moves")
    func addRowStays() {
        let (r, _, _) = twoBlocks()
        #expect(Edit.moveRow(r, from: 2, to: 0) == r)
    }

    @Test("a workout of yours started without a name is kept as My workout; a named one as it is")
    func namedForStart() {
        var r = Edit.newRunsheet(creator: nil)
        #expect(Edit.namedForStart(r).title == "My workout")
        #expect(Edit.namedForStart(r).id == r.id)
        r.title = "Legs"
        #expect(Edit.namedForStart(r).title == "Legs")
    }
}

/// `LibraryExercise` decodes from the export rather than being built by hand, so the tests make
/// one through the same door.
enum LibraryExerciseFixture {
    static func make(key: String, name: String, unit: String, step: Double, group: ExerciseGroup) -> LibraryExercise {
        let json = """
        {"key":"\(key)","name":"\(name)","unit":"\(unit)","step":\(step),"group":"\(group.rawValue)","cue":""}
        """
        return try! JSONDecoder().decode(LibraryExercise.self, from: Data(json.utf8))
    }
}

/// The same cases as src/features/runsheet/set-runs.test.ts.
@Suite("set runs")
struct SetRunTests {
    static func sets(_ n: Int) -> Runsheet {
        Runsheet(id: "g", title: "Runs", items: [.block(Block(
            id: "b", name: "Press", repeatCount: n,
            steps: [Fixtures.work("pr", Fixtures.press, target: 20, forMode: .seconds, forValue: 30), Fixtures.rest("r", 60)]
        ))])
    }
    static func runs(_ r: Runsheet) -> [Edit.SetRun] { Edit.setRuns(r.items[0].asBlock!) }

    @Test("8 identical sets fold into one run, and a stepper on it changes all 8")
    func eight() {
        #expect(Self.runs(Self.sets(8)) == [Edit.SetRun(from: 0, count: 8, type: .normal, reps: 30, load: 20)])
        let r = Edit.editRun(Self.sets(8), block: "b", run: Self.runs(Self.sets(8))[0], load: 22.5)
        let step = r.items[0].asBlock!.straightSetStep!
        #expect((0..<8).map { step.plannedSet($0).load } == Array(repeating: 22.5, count: 8))
        #expect(Self.runs(r).count == 1)
    }

    @Test("a warm-up and 4 working sets are two runs")
    func warmUp() {
        let r = Edit.editSet(Self.sets(5), block: "b", round: 0, reps: 12, load: 40, type: .warmup)
        #expect(Self.runs(r) == [
            Edit.SetRun(from: 0, count: 1, type: .warmup, reps: 12, load: 40),
            Edit.SetRun(from: 1, count: 4, type: .normal, reps: 30, load: 20),
        ])
        let c = Edit.editRun(r, block: "b", run: Self.runs(r)[1], reps: 8)
        #expect(Self.runs(c).map(\.count) == [1, 4])
        #expect(Self.runs(c).map(\.reps) == [12, 8])
    }
}
