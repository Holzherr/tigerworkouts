import Foundation
import Testing
@testable import TigerWorkouts

/// A finished session is in History and on disk before Health answers for the heart rate.
@Suite("saving a session")
@MainActor
struct StoreSaveTests {
    /// Holds the heart-rate summary back until the test lets it go.
    private final class Gate {
        var waiting: CheckedContinuation<DeviceSummary?, Never>?
        var asked = false
    }

    @Test("the result is listed and stored before the heart-rate summary resolves, which is added after")
    func listedBeforeSummary() async throws {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = false
        let gate = Gate()
        store.deviceSummary = { _, _ in
            gate.asked = true
            return await withCheckedContinuation { gate.waiting = $0 }
        }
        let result = SessionResult(runsheetId: "w", title: "W", startedAt: "2026-09-27T10:00:00.000Z",
                                   endedAt: "2026-09-27T10:20:00.000Z", durationSec: 1200, id: "s-save")
        var storedCalled = false
        let saving = Task { await store.save(result) { storedCalled = true } }

        for _ in 0..<200 where !gate.asked { try await Task.sleep(for: .milliseconds(10)) }
        #expect(gate.asked)
        #expect(storedCalled, "the crash-safe copy can go once the result is on disk")
        #expect(store.results.contains { $0.rowId == "s-save" }, "History has it while Health is still being asked")
        #expect(store.results.first?.device == nil)

        gate.waiting?.resume(returning: DeviceSummary(avgHr: 140, maxHr: 171, calories: 210, source: "Apple Health"))
        await saving.value
        #expect(store.results.first { $0.rowId == "s-save" }?.device?.avgHr == 140)
    }

    @Test("a new session saves the phone's zone; saved again it keeps the zone it had (review A10)")
    func savesZone() async {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = false
        store.deviceSummary = { _, _ in nil }
        let at = "2026-09-27T10:00:00.000Z"
        await store.save(SessionResult(runsheetId: "w", title: "W", startedAt: at, id: "s-zone"))
        let here = Double(TimeZone.current.secondsFromGMT(for: ISO8601.date(at)!) / 60)
        #expect(store.results.first { $0.rowId == "s-zone" }?.tzOffsetMin == here)
        var elsewhere = SessionResult(runsheetId: "w", title: "W", startedAt: at, id: "s-ny")
        elsewhere.tzOffsetMin = -300
        await store.save(elsewhere)
        var again = SessionResult(runsheetId: "w", title: "W", startedAt: at, notes: "edited", id: "s-ny")
        again.tzOffsetMin = nil
        await store.save(again)
        #expect(store.results.first { $0.rowId == "s-ny" }?.tzOffsetMin == -300)
    }

    @Test("an edit made while the summary was out is kept when it lands")
    func editDuringSummary() async throws {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = false
        let gate = Gate()
        store.deviceSummary = { _, _ in
            gate.asked = true
            return await withCheckedContinuation { gate.waiting = $0 }
        }
        let result = SessionResult(runsheetId: "w", title: "W", startedAt: "2026-09-27T11:00:00.000Z", durationSec: 600, id: "s-edit")
        let saving = Task { await store.save(result) }
        for _ in 0..<200 where !gate.asked { try await Task.sleep(for: .milliseconds(10)) }
        await store.amend("s-edit") { $0.rpe = 7 }?.value

        gate.waiting?.resume(returning: DeviceSummary(avgHr: 120))
        await saving.value
        let saved = store.results.first { $0.rowId == "s-edit" }
        #expect(saved?.rpe == 7)
        #expect(saved?.device?.avgHr == 120)
    }

    @Test("heart rate missing at the finish is asked for again, for the last two days only")
    func backfill() async {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = false
        let now = ISO8601.date("2026-09-28T12:00:00.000Z")!
        let recent = SessionResult(runsheetId: "w", title: "W", startedAt: "2026-09-28T10:00:00.000Z", durationSec: 1200, id: "s-recent")
        let old = SessionResult(runsheetId: "w", title: "W", startedAt: "2026-09-20T10:00:00.000Z", durationSec: 1200, id: "s-old")
        var had = recent
        had.id = "s-had"
        had.device = DeviceSummary(avgHr: 100)
        #expect(Store.needsHeartRate([recent, old, had], now: now).map(\.rowId) == ["s-recent"])
        store.results = [recent, old, had]
        var asked: [Date] = []
        store.deviceSummary = { start, _ in
            asked.append(start)
            return DeviceSummary(avgHr: 131, maxHr: 160, source: "Apple Health")
        }
        await store.backfillHeartRate(now: now)
        #expect(asked.count == 1)
        #expect(store.results.first { $0.rowId == "s-recent" }?.device?.avgHr == 131)
        #expect(store.results.first { $0.rowId == "s-old" }?.device == nil)
    }

    @Test("a delete takes the Health workout out; a date edit writes it again only when Health had one")
    func healthFollowsHistory() async {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = true
        var deleted: [String] = []
        store.healthDelete = { id in deleted.append(id); return false }
        let r = SessionResult(runsheetId: "w", title: "W", startedAt: "2026-09-28T10:00:00.000Z", durationSec: 1200, id: "s-h")
        store.results = [r]
        var noted = r
        noted.notes = "Felt strong"
        await store.update(noted)?.value
        #expect(deleted.isEmpty)
        var moved = noted
        moved.startedAt = "2026-09-27T10:00:00.000Z"
        await store.update(moved)?.value
        #expect(deleted == ["s-h"])
        await store.delete(moved)
        #expect(deleted == ["s-h", "s-h"])
    }
}

/// Your own workouts and prefs going up while other changes are made on the phone.
@Suite("own workouts sync")
@MainActor
struct WorkoutQueueTests {
    private func store() -> Store {
        let store = Store()
        store.cacheName = "test-cache-\(UUID().uuidString).json"
        store.healthOverride = false
        store.cloudSignedIn = { true }
        return store
    }

    /// Holds the first call back until the test lets it go.
    private final class Gate {
        var waiting: CheckedContinuation<Void, Never>?
        var calls = 0
    }
    private struct Offline: Error {}

    @Test("an edit made while the workout uploads stays queued when its own upload fails")
    func editDuringUpload() async throws {
        let store = store()
        let gate = Gate()
        store.uploadWorkout = { r, _ in
            gate.calls += 1
            if gate.calls == 1 { return await withCheckedContinuation { gate.waiting = $0 } }
            throw Offline()
        }
        let first = Runsheet(id: "u-1", title: "Legs")
        let uploading = Task { await store.saveWorkout(first) }
        for _ in 0..<200 where gate.waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        var renamed = first
        renamed.title = "Legs day"
        await store.saveWorkout(renamed)
        gate.waiting?.resume()
        await uploading.value
        #expect(store.pendingWorkouts.map(\.title) == ["Legs day"], "the rename still has to go up")
    }

    @Test("a delete made while another goes up stays queued when its own call fails")
    func deleteDuringUpload() async throws {
        let store = store()
        store.myWorkouts = [Runsheet(id: "u-1", title: "A"), Runsheet(id: "u-2", title: "B")]
        let gate = Gate()
        store.uploadWorkout = { _, _ in }
        store.removeWorkout = { _ in
            gate.calls += 1
            if gate.calls == 1 { return await withCheckedContinuation { gate.waiting = $0 } }
            throw Offline()
        }
        let first = Task { await store.deleteWorkout(Runsheet(id: "u-1", title: "A")) }
        for _ in 0..<200 where gate.waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        await store.deleteWorkout(Runsheet(id: "u-2", title: "B"))
        gate.waiting?.resume()
        await first.value
        #expect(store.pendingWorkoutDeletes == ["u-2"])
    }

    @Test("a workout deleted while its upload was out is deleted again after it lands")
    func deleteDuringItsUpload() async throws {
        let store = store()
        let gate = Gate()
        var removed: [String] = []
        store.uploadWorkout = { _, _ in
            gate.calls += 1
            if gate.calls == 1 { await withCheckedContinuation { gate.waiting = $0 } }
        }
        store.removeWorkout = { removed.append($0) }
        let sheet = Runsheet(id: "u-1", title: "Legs")
        let uploading = Task { await store.saveWorkout(sheet) }
        for _ in 0..<200 where gate.waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        await store.deleteWorkout(sheet)
        #expect(removed == ["u-1"])
        gate.waiting?.resume()
        await uploading.value
        #expect(store.pendingWorkoutDeletes == ["u-1"], "the upload may have landed after the delete")
    }

    @Test("only Make public / Make private sends the column; other edits keep what the store knows")
    func visibility() async {
        let store = store()
        var sent: [(String, Bool?, Bool)] = []
        store.uploadWorkout = { r, sendPublic in sent.append((r.title, r.isPublic, sendPublic)) }
        var mine = Runsheet(id: "u-1", title: "Legs")
        mine.isPublic = true
        store.myWorkouts = [mine]
        // The screen's copy is from before the web published it.
        var stale = mine
        stale.isPublic = false
        stale.title = "Legs day"
        await store.saveWorkout(stale)
        #expect(sent.last?.2 == false)
        #expect(store.myWorkouts.first?.isPublic == true)
        var off = stale
        off.isPublic = false
        await store.saveWorkout(off, visibility: true)
        #expect(sent.last?.1 == false && sent.last?.2 == true)
        await store.saveWorkout(off)
        #expect(sent.last?.2 == false, "sent once, the column is left alone again")
    }

    @Test("a private workout's link is given out only once the server has it as shared")
    func shareLink() async throws {
        let store = store()
        var sent: [Runsheet] = []
        var online = false
        store.uploadWorkout = { r, _ in
            guard online else { throw URLError(.notConnectedToInternet) }
            sent.append(r)
        }
        var mine = Runsheet(id: "u-1", title: "Legs")
        store.myWorkouts = [mine]
        #expect(store.canShare(mine))
        #expect(await store.shareLink(id: "u-1") == nil, "still private")
        mine.unlisted = true
        store.stage(mine)
        #expect(await store.shareLink(id: "u-1") == nil, "offline: the link would read as private")
        online = true
        #expect(await store.shareLink(id: "u-1")?.absoluteString == "https://tigerworkouts.com/#/w/u-1")
        let last = try #require(sent.last)
        let row = try Supabase.workoutRow(last, owner: "u", sendPublic: false)
        #expect((row["data"] as? [String: Any])?["unlisted"] as? Bool == true)
        store.cloudSignedIn = { false }
        #expect(await store.shareLink(id: "u-1") == nil, "signed out")
    }

    @Test("a shared workout you save stays in Mine after a relaunch; one only opened does not")
    func savedLink() async {
        let store = store()
        store.fetchShared = { id in
            var r = Runsheet(id: id, title: "From a friend", items: [self.lift("b", 20)])
            r.unlisted = true
            return r
        }
        _ = await store.fetchLinked(id: "f-1")
        _ = await store.fetchLinked(id: "f-2")
        #expect(!store.allWorkouts.contains { $0.key == "f-1" }, "opened, not kept")
        await store.toggleSaved("f-1")
        func mine(_ s: Store) -> [String] { Home.mine(own: s.myWorkouts, all: s.allWorkouts, saved: s.saved, results: s.results).map(\.key) }
        #expect(mine(store) == ["f-1"])

        let again = Store()
        again.cacheName = store.cacheName
        again.healthOverride = false
        await again.load()
        #expect(mine(again) == ["f-1"])
        #expect(again.workout(id: "f-2") == nil)
        #expect(again.canShare(Runsheet(id: "f-1", title: "")))

        // Saved on another phone: the id syncs, the workout is fetched.
        let other = self.store()
        other.fetchShared = store.fetchShared
        other.saved = ["f-1"]
        await other.fetchSavedLinks()
        #expect(mine(other) == ["f-1"])
        other.clearPhone()
        #expect(other.allWorkouts.isEmpty && other.workout(id: "f-1") == nil, "signed out: gone with the account")
    }

    @Test("someone else's private workout is not offered for sharing")
    func shareOthers() {
        #expect(!store().canShare(Runsheet(id: "coach-1", title: "From my coach")))
    }

    // MARK: - Review D14: a phone that has not synced against a newer edit

    private func lift(_ id: String, _ load: Double) -> Item {
        .block(Block(id: id, name: id, repeatCount: 3, steps: [Fixtures.work("\(id)-s", Fixtures.swing, target: load, forMode: .reps, forValue: 10)]))
    }

    /// A server that holds one row and writes only when the caller has seen its latest stamp.
    @MainActor private final class Server {
        var row: Supabase.WorkoutRow
        var writes: [Runsheet] = []
        var unconditional = 0
        init(_ row: Supabase.WorkoutRow) { self.row = row }
        func change(_ sheet: Runsheet, at stamp: String) { row = Supabase.WorkoutRow(sheet: sheet, raw: row.raw, updatedAt: stamp) }
        func attach(to store: Store) {
            store.uploadWorkout = { [self] _, _ in unconditional += 1 }
            store.uploadWorkoutIfUnchanged = { [self] r, _, seen in
                guard seen.updatedAt == row.updatedAt else { return nil }
                writes.append(r)
                row = Supabase.WorkoutRow(sheet: r, raw: row.raw, updatedAt: (row.updatedAt ?? "") + "+")
                return row.updatedAt
            }
            store.fetchWorkout = { [self] _ in row }
        }
    }

    @Test("a phone that has not synced does not put its old copy over a newer edit: it pulls and merges")
    func staleCopyMerges() async throws {
        let store = store()
        let base = Runsheet(id: "u-d14", title: "Legs", items: [lift("a", 16), lift("b", 20)])
        let server = Server(Supabase.WorkoutRow(sheet: base, raw: nil, updatedAt: "2026-11-14T08:00:00+00:00"))
        server.attach(to: store)
        store.takeWorkouts([server.row])
        // Claude raises block b; this phone has not pulled since.
        var coach = base
        coach.items = [lift("a", 16), lift("b", 24)]
        server.change(coach, at: "2026-11-15T08:00:00+00:00")
        // An edit here, on the old copy.
        var mine = base
        mine.title = "Legs day"
        await store.saveWorkout(mine)
        #expect(server.unconditional == 0, "never written without the check")
        #expect(server.writes.count == 1)
        #expect(server.row.sheet.title == "Legs day" && server.row.sheet.items == coach.items, "both edits are there")
        #expect(store.myWorkouts.first?.items == coach.items && store.myWorkouts.first?.title == "Legs day")
        #expect(store.pendingWorkouts.isEmpty && store.syncError == nil)
        // The load Claude wrote is a written load on this phone.
        #expect(Written.current()["u-d14"]?["b-s"] != nil)
        // The next edit goes straight up: the phone has the latest row now.
        mine = try #require(store.myWorkouts.first)
        mine.title = "Legs day 2"
        await store.saveWorkout(mine)
        #expect(server.writes.count == 2 && server.row.sheet.title == "Legs day 2")
        var cleared = Written.current()
        cleared["u-d14"] = nil
        Written.store(cleared)
    }

    @Test("the same thing changed on both sides: the newer edit wins")
    func staleCopyNewerWins() async {
        let store = store()
        let base = Runsheet(id: "u-d14b", title: "Legs", items: [lift("a", 16)])
        let server = Server(Supabase.WorkoutRow(sheet: base, raw: nil, updatedAt: "2026-11-14T08:00:00+00:00"))
        server.attach(to: store)
        store.takeWorkouts([server.row])
        // Renamed on the web tomorrow (by the server's clock), after the edit about to be made here.
        var web = base
        web.title = "Legs (web)"
        server.change(web, at: ISO8601.string(Date().addingTimeInterval(86_400)))
        var mine = base
        mine.title = "Legs (phone)"
        await store.saveWorkout(mine)
        #expect(server.writes.isEmpty && server.row.sheet.title == "Legs (web)")
        #expect(store.myWorkouts.first?.title == "Legs (web)" && store.pendingWorkouts.isEmpty)
        // Renamed on the web an hour ago, then here now: the phone's is the newer edit.
        var web2 = web
        web2.title = "Legs (web 2)"
        server.change(web2, at: ISO8601.string(Date().addingTimeInterval(-3_600)))
        var again = web
        again.title = "Legs (phone)"
        // The phone still holds the row from before that rename.
        await store.saveWorkout(again)
        #expect(server.row.sheet.title == "Legs (phone)" && store.pendingWorkouts.isEmpty)
    }

    @Test("a workout made here goes up as it is; one deleted elsewhere and edited here is kept")
    func neverSeenAndGone() async {
        let store = store()
        var plain: [String] = []
        store.uploadWorkout = { r, _ in plain.append(r.title) }
        store.uploadWorkoutIfUnchanged = { _, _, _ in nil }
        store.fetchWorkout = { _ in nil }
        await store.saveWorkout(Runsheet(id: "u-new", title: "New"))
        #expect(plain == ["New"])
        let had = Runsheet(id: "u-gone", title: "Old")
        store.takeWorkouts([Supabase.WorkoutRow(sheet: had, raw: nil, updatedAt: "2026-11-14T08:00:00+00:00")])
        var edited = had
        edited.title = "Old, edited"
        await store.saveWorkout(edited)
        #expect(plain == ["New", "Old, edited"] && store.pendingWorkouts.isEmpty)
    }

    @Test("a pull does not move the copy a queued edit was made on")
    func queuedEditKeepsItsBase() async {
        let store = store()
        let base = Runsheet(id: "u-d14c", title: "Legs", items: [lift("a", 16)])
        let server = Server(Supabase.WorkoutRow(sheet: base, raw: nil, updatedAt: "2026-11-14T08:00:00+00:00"))
        store.takeWorkouts([server.row])
        // Offline: the edit queues.
        struct Offline: Error {}
        store.uploadWorkoutIfUnchanged = { _, _, _ in throw Offline() }
        var mine = base
        mine.title = "Legs day"
        await store.saveWorkout(mine)
        #expect(store.pendingWorkouts.count == 1)
        // Meanwhile the load changes on the web, and a pull brings the new row in.
        var web = base
        web.items = [lift("a", 20)]
        server.change(web, at: "2026-11-15T08:00:00+00:00")
        store.takeWorkouts([server.row])
        #expect(store.myWorkouts.first?.title == "Legs day", "the queued edit still shows")
        #expect(store.syncedWorkouts["u-d14c"]?.updatedAt == "2026-11-14T08:00:00+00:00")
        // Back online: the upload meets the newer row and merges instead of writing over it.
        server.attach(to: store)
        await store.pushWorkouts()
        #expect(server.row.sheet.title == "Legs day" && server.row.sheet.items == web.items)
        #expect(store.pendingWorkouts.isEmpty)
    }

    @Test("deleting a saved workout stamps the saved list, so the server's older copy cannot bring it back")
    func deleteStampsSaved() async {
        let store = store()
        store.uploadWorkout = { _, _ in }
        store.removeWorkout = { _ in }
        let sheet = Runsheet(id: "u-1", title: "Legs")
        store.myWorkouts = [sheet]
        store.saved = ["u-1", "cf-girls-fran"]
        await store.deleteWorkout(sheet)
        #expect(store.prefsUpdatedAt["saved"] != nil)
        let older = PrefsMerge.stamp(Date(timeIntervalSinceNow: -3600))
        store.applyPrefs(PrefsMerge.merge(local: store.localPrefs, remote: PrefsMerge.remote(["saved": ["u-1", "cf-girls-fran"], "updatedAt": ["saved": older]])))
        #expect(store.saved == ["cf-girls-fran"])
    }

    @Test("a name typed in Settings wins over the web's older one; one never changed here leaves the web's alone (U6)")
    func nameFromSettings() async {
        let store = store()
        let older = PrefsMerge.stamp(Date(timeIntervalSinceNow: -3600))
        store.applyPrefs(PrefsMerge.merge(local: store.localPrefs, remote: PrefsMerge.remote(["name": "Sam", "updatedAt": ["name": older]])))
        #expect(store.profileName == "Sam")
        #expect(await store.setName("  Sam   Fixture ") == true)
        #expect(store.profileName == "Sam Fixture")
        #expect(await store.setName("   ") == false)
        let m = PrefsMerge.merge(local: store.localPrefs, remote: PrefsMerge.remote(["name": "Sam", "updatedAt": ["name": older]]))
        #expect(m.values["name"] as? String == "Sam Fixture" && m.push)
        // Unchanged here: the web's newer name comes in.
        let fresh = Store()
        fresh.cacheName = "test-cache-\(UUID().uuidString).json"
        fresh.applyPrefs(PrefsMerge.merge(local: fresh.localPrefs, remote: PrefsMerge.remote(["name": "Web name"])))
        fresh.applyPrefs(PrefsMerge.merge(local: fresh.localPrefs, remote: PrefsMerge.remote(["name": "Newer", "updatedAt": ["name": older]])))
        #expect(fresh.profileName == "Newer")
    }

    @Test("a Health weighing older than one typed on the web does not win the sync, nor come back")
    func healthBodyweight() {
        let store = store()
        let weighed = Date(timeIntervalSinceNow: -86_400)
        store.takeHealthBodyweight(80, measuredAt: weighed)
        #expect(store.bodyweightKg == 80)
        let typed = PrefsMerge.stamp(Date(timeIntervalSinceNow: -3600))
        store.applyPrefs(PrefsMerge.merge(local: store.localPrefs, remote: PrefsMerge.remote(["bodyweightKg": 78, "updatedAt": ["bodyweightKg": typed]])))
        #expect(store.bodyweightKg == 78)
        // The next launch reads the same sample again.
        store.takeHealthBodyweight(80, measuredAt: weighed)
        #expect(store.bodyweightKg == 78)
        // A newer weighing does win.
        store.takeHealthBodyweight(79, measuredAt: Date())
        #expect(store.bodyweightKg == 79)
    }
}
