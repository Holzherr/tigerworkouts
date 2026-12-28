import Foundation
import Testing
@testable import TigerWorkouts

/// A workout and the copies made from it as one card (Nick, 25 Dec 2026).
@Suite("family")
struct FamilyTests {
    private func w(_ id: String, from: String? = nil, made day: Int? = nil, steps: [Step] = []) -> Runsheet {
        var r = Runsheet(id: id, title: id, items: steps.isEmpty ? [] : [.block(Block(id: "b-\(id)", name: "B", repeatCount: 1, steps: steps))])
        r.duplicatedFrom = from
        r.createdAt = day.map { String(format: "2026-12-%02dT09:00:00Z", $0) }
        return r
    }

    private func did(_ id: String, day: Int) -> SessionResult {
        SessionResult(runsheetId: id, title: id, startedAt: String(format: "2026-12-%02dT10:00:00Z", day))
    }

    private var own: [Runsheet] {
        [w("wk1", made: 1), w("wk2", from: "wk1", made: 8), w("wk3", from: "wk2", made: 15), w("solo", made: 3)]
    }

    @Test("a workout and its copies fold into one card, the newest made standing for it")
    func groups() {
        let list = [own[3], own[0], own[1], own[2]]
        let groups = Family.groups(list + [w("saved")], own: Set(own.map(\.key)))
        #expect(groups.map(\.lead.key) == ["solo", "wk3", "saved"])
        #expect(groups[1].members.map(\.key) == ["wk3", "wk2", "wk1"])
        #expect(groups[1].ids == ["wk1", "wk2", "wk3"])
        #expect(Family.chip(groups[1].members.count) == "3 versions")
        #expect(Family.chip(1) == nil)
    }

    @Test("a workout of someone else is never grouped")
    func notMine() {
        let theirs = w("cat", from: "wk1")
        #expect(Family.members(of: theirs, in: own).map(\.key) == ["cat"])
    }

    @Test("the chip into Week by week: done N×, or a way in for a copy not done yet")
    func doneChip() {
        #expect(Family.doneChip(done: 7, table: true) == "done 7×")
        #expect(Family.doneChip(done: 2, table: false) == "done 2×")
        #expect(Family.doneChip(done: 0, table: true) == "week by week")
        #expect(Family.doneChip(done: 0, table: false) == nil)
    }

    @Test("says where a version sits")
    func place() {
        let m = Family.members(of: own[0], in: own)
        #expect(Family.place(of: own[2], in: m) == "newest")
        #expect(Family.place(of: own[1], in: m) == "2nd of 3")
        #expect(Family.place(of: own[0], in: m) == "3rd of 3")
    }

    @Test("the menu gives each version its name, length, sessions and what changed")
    func rows() {
        let a = w("wk1", made: 1, steps: [Fixtures.work("s1", Fixtures.swing)])
        let b = w("wk2", from: "wk1", made: 8, steps: [Fixtures.work("s2", Fixtures.swing), Fixtures.work("p2", Fixtures.press)])
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let rows = Family.rows([b, a], results: [did("wk1", day: 2), did("wk1", day: 5)], calendar: utc, locale: Locale(identifier: "en_GB"))
        #expect(rows.map(\.title) == ["wk2", "wk1"])
        #expect(rows[0].meta == "\(b.minutes) min · not done yet")
        #expect(rows[0].changes == "+ Incline chest press")
        #expect(rows[1].meta == "\(a.minutes) min · done 2× · last Sat 5 Dec")
        #expect(rows[1].changes == nil)
    }

    @Test("an existing workout joins a card, and one taken out leaves the rest together")
    func adoptAndDetach() {
        #expect(Family.candidates(for: own[0], in: own).map(\.key) == ["solo"])
        let joined = own.dropLast() + [Family.adopt(own[3], into: own[2])]
        #expect(Set(Family.members(of: own[0], in: Array(joined)).map(\.key)) == ["wk1", "wk2", "wk3", "solo"])
        // The middle one out: week 3 now hangs off week 1.
        let changed = Family.detach(own[1], in: own)
        #expect(changed.map(\.key) == ["wk2", "wk3"])
        #expect(changed[0].duplicatedFrom == nil && changed[1].duplicatedFrom == "wk1")
        // The first one out: its copies stay together under the oldest of them.
        let fork = [w("a", made: 1), w("b", from: "a", made: 2), w("c", from: "a", made: 3)]
        let out = Family.detach(fork[0], in: fork)
        #expect(out.map(\.duplicatedFrom) == [nil, nil, "b"])
    }
}
