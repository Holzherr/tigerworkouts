import SwiftUI

/// A workout before you start it, and the one place it is edited (specs/unified-editing.md). It
/// reads plain — block headers, exercise and rest rows — and a tap on a block's header opens that
/// block alone for editing (set steppers, add rows, drags and swipes) until its Done; the grip that
/// reorders blocks always shows (Nick, 1 Nov 2026, replacing the Edit button of 18 Oct).
struct WorkoutDetailView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var runsheet: Runsheet
    /// A workout being written from ＋: it saves itself once it has a name and an exercise.
    var isNew = false
    /// The list this screen was reached from, handed to the session it starts.
    var startedFrom: SessionOrigin? = nil
    var onStart: (Runsheet, SessionOrigin?) -> Void

    @State private var editing: ExerciseStep?
    @State private var changingAmount: ExerciseStep?
    @State private var naming = false
    /// ⋯ → Log without the timer (review U9).
    @State private var logging = false
    @State private var confirmDelete = false
    @State private var seeded = false
    @State private var pendingSave: Task<Void, Never>?
    @AppStorage(Intent.storageKey) private var intent = Intent.maintain.rawValue
    @State private var dismissedStalls = StallDismissals.all()
    /// The last removal, for five seconds: Undo puts the workout back as it was.
    @State private var undo: (label: String, before: Runsheet)?
    /// Asked once per visit, at the first change on a workout that has been done: this session
    /// only, or the workout itself (Versions.swift).
    @State private var scope: EditScope?
    /// What waits for that answer: a change already made. With no page-wide Edit (Nick, 1 Nov
    /// 2026) the question comes at the first change.
    @State private var asking: Asking?
    /// The page before its "Just this time" change: Undo goes back to it.
    @State private var onceFrom: Runsheet?
    /// A new workout's Save (or bookmark) has been tapped: it is kept, and back no longer asks.
    @State private var kept = false
    /// Back on a new workout not yet kept: Save, Discard or keep editing.
    @State private var confirmLeave = false
    /// Save tapped before the workout had a name: saved once the name sheet closes.
    @State private var saveAfterNaming = false
    /// "Saved to Mine" for a moment after Save or the bookmark.
    @State private var toast: String?
    /// The store's copy of this workout that the page is in step with, and the page as it was
    /// then. When the store's copy moves for another reason (a sync brought in an edit made from
    /// Claude or the web while the page was open), the page takes it and keeps what was changed
    /// here, so its next save is not the old copy over the newer one (review D14).
    @State private var mirrored: Runsheet?
    @State private var pageBase: Runsheet?
    /// ⋯ → Share: the link being readied, then in the share sheet, or why there is none.
    @State private var linking = false
    @State private var sharing: SharedLink?
    @State private var shareProblem: String?

    /// The "3 versions" row's menu is open.
    @State private var choosingVersion = false
    /// "done 7×" was tapped: Week by week is open.
    @State private var showingWeeks = false

    private enum EditScope { case once, base }
    private enum Asking { case change(Runsheet) }

    private var saved: Bool { store.saved.contains(runsheet.key) }
    private var editable: Bool { isNew || store.isMine(runsheet) }
    /// Something to run: a new workout has no Start, length or icon until it has an exercise.
    private var runnable: Bool { !store.prepared(runsheet).exerciseSteps.isEmpty }
    private var mustAsk: Bool { !isNew && scope == nil && store.doneCount(runsheet.key) > 0 }
    /// A new workout with something in it that Save has not kept yet: back asks before leaving.
    private var unsavedNew: Bool { isNew && !kept && Edit.storable(runsheet) != nil }
    /// A workout of yours with nothing in it yet opens with its first block ready to take an exercise.
    private var openFirst: String? {
        editable && runsheet.exerciseSteps.isEmpty ? runsheet.items.compactMap(\.asBlock).first?.id : nil
    }
    /// The versions your sessions ran of the workout as stored.
    private var versions: [Versions.Row] {
        store.workout(id: runsheet.key).map { Versions.rows(store.results, base: $0) } ?? []
    }

    /// This workout and the copies made from it, newest first: one card on Mine (`Family`).
    private var family: [Runsheet] {
        isNew ? [runsheet] : Family.members(of: store.workout(id: runsheet.key) ?? runsheet, in: store.myWorkouts)
    }

    /// Other workouts embedded in this one (a shared warm-up), with what each holds. Resolved into
    /// the session at Start; listed here so they are not a surprise.
    private var refs: [(ref: RefItem, sheet: Runsheet?)] {
        runsheet.items.compactMap { item in
            guard case .ref(let r) = item else { return nil }
            return (r, store.workout(id: r.runsheetId))
        }
    }

    /// Steps whose load is a % of a training max or × bodyweight.
    private var relative: [ExerciseStep] {
        store.prepared(runsheet).exerciseSteps.filter { $0.targetPct != nil || $0.loadFactor != nil }
    }

    var body: some View {
        RunsheetEditor(
            runsheet: runsheet,
            editing: false,
            openFirst: openFirst,
            setHint: { step, round in
                let sets = LastTime.sets(store.results, for: step, in: runsheet) ?? []
                return sets.indices.contains(round) ? LastTime.setLabel(sets[round], unit: step.shortUnit) : nil
            },
            summary: settingSummary,
            onExercise: { editing = $0 },
            apply: apply,
            onRemoved: { label, before in undo = (label, before) },
            onDuplicate: duplicate
        ) {
            Section {
                if runnable {
                    header
                    progress
                    refRows
                    trainingMaxLink
                } else if !runsheet.title.isEmpty {
                    Text(runsheet.title)
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(Brand.ink)
                }
                if let description = runsheet.description, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(Brand.body)
                        .lineSpacing(3)
                }
                if onceFrom != nil { onceBanner }
                if let assignment = store.assignment(forWorkout: runsheet.key) {
                    CoachNotesCard(assignment: assignment)
                }
                if !runnable {
                    Text("Add an exercise to get going. Start shows up once there is something to run.")
                        .font(.footnote)
                        .foregroundStyle(Brand.muted)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
        }
        // Less air between the header and the blocks, so more of the workout shows above Start.
        .listSectionSpacing(.compact)
        .navigationTitle(runsheet.title.isEmpty ? "New workout" : runsheet.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Seed once, before the numbers are seen: the screen shows what the session will start
            // with, and Start runs exactly what the screen shows. Seeding at Start instead put last
            // time's numbers back over what had just been set here.
            guard !seeded else { return }
            seeded = true
            // One copy per original: once you have a copy, the original's page is your copy's.
            if !editable, let copy = Edit.copy(of: runsheet, in: store.myWorkouts) { runsheet = copy }
            runsheet = store.seeded(runsheet)
            // Saved with a name and nothing else, it is stored without its empty block: reopened,
            // it gets one to build in (kept only once it holds an exercise).
            if editable && runsheet.items.isEmpty { runsheet.items = [.block(Edit.newBlock(number: 1))] }
            if isNew && runsheet.title.isEmpty { naming = true }
            inStep()
        }
        .onChange(of: store.workout(id: runsheet.key)) { _, now in follow(now) }
        .navigationBarBackButtonHidden(unsavedNew)
        .toolbar {
            if unsavedNew {
                ToolbarItem(placement: .topBarLeading) {
                    Button { confirmLeave = true } label: {
                        Image(systemName: "chevron.backward").fontWeight(.semibold)
                    }
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("new-back")
                }
            }
            if isNew && !kept {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { keep() }
                        .fontWeight(.bold)
                        // Ink, not the app's coral tint: coral on this page is Start alone.
                        .tint(Brand.ink)
                        .disabled(Edit.storable(runsheet) == nil)
                        .accessibilityIdentifier("save-workout")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if runnable, !isNew || kept, store.canShare(runsheet) {
                        Button { share() } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .disabled(linking)
                        .accessibilityIdentifier("share-workout")
                    }
                    Button { naming = true } label: {
                        Label("Name and creator", systemImage: "character.cursor.ibeam")
                    }
                    Button { duplicate() } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    if runnable && !isNew {
                        Button { logging = true } label: {
                            Label("Log without the timer", systemImage: "square.and.pencil")
                        }
                    }
                    if let url = runsheet.source?.url.flatMap(URL.init(string:)) {
                        Link(destination: url) {
                            Label("Open the original", systemImage: "arrow.up.right.square")
                        }
                    }
                    if store.isMine(runsheet) {
                        Button { setPublic(!isPublic) } label: {
                            isPublic
                                ? Label("Make private", systemImage: "lock")
                                : Label("Make public on my page", systemImage: "globe")
                        }
                        if !isPublic, current.unlisted == true {
                            Button { stopSharing() } label: {
                                Label("Turn off the link", systemImage: "link")
                            }
                        }
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Delete workout", systemImage: "trash")
                        }
                    }
                } label: {
                    if linking { ProgressView() } else { Image(systemName: "ellipsis") }
                }
                .accessibilityLabel("More")
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let toast {
                    SavedToast(text: toast) { self.toast = nil }
                }
                if let u = undo {
                    UndoToast(label: u.label) {
                        // The steps come back; the identity stays, since a catalogue workout's
                        // first edit made it a copy of your own.
                        var restored = runsheet
                        restored.items = u.before.items
                        apply(restored)
                        undo = nil
                    } onExpire: { undo = nil }
                }
                // The progression question, before the workout starts: by Start, once per account,
                // and never while a workout is being built (Nick, 15 Nov 2026, review D1).
                if runnable, !isNew, store.suggestions.shouldAsk(runsheet) {
                    SuggestSetupCard().padding(.horizontal, 16)
                }
                if runnable { bottomBar }
            }
            .animation(.easeOut(duration: 0.2), value: undo?.label)
            .animation(.easeOut(duration: 0.2), value: toast)
        }
        .sheet(item: $editing) { step in
            ExerciseSheet(
                step: step,
                workout: runsheet,
                target: bind(step.id, \.target),
                incline: bind(step.id, \.incline),
                onDrop: { remove(step) },
                onDuplicate: {
                    // Once the sheet has gone, so "Change it for…" asks on the page.
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        duplicate(step)
                    }
                },
                dropLabel: "Remove from this workout",
                onAmount: { changingAmount = find(step.id) ?? step }
            )
            .presentationDetents([.medium, .large])
            .confirmationDialog("Change it for…", isPresented: Binding(get: { asking != nil && editing != nil && changingAmount == nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
                scopeButtons
            }
            .sheet(item: $changingAmount) { step in
                StepEditorView(step: step) { updated in
                    apply(Edit.updateStep(runsheet, id: step.id) { $0 = updated })
                } onRemove: {
                    remove(step)
                }
            }
        }
        .navigationDestination(isPresented: $showingWeeks) { ProgressTableView(runsheet: runsheet) }
        .sheet(isPresented: $choosingVersion) {
            FamilySheet(
                current: runsheet.key,
                members: family,
                rows: Family.rows(family, results: store.results),
                candidates: Family.candidates(for: store.workout(id: runsheet.key) ?? runsheet, in: store.myWorkouts),
                runs: versions,
                own: editable,
                onRun: { v in
                    choosingVersion = false
                    // The timer opens once this sheet has gone.
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        runVersion(v)
                    }
                },
                onMakeBase: { v in
                    choosingVersion = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        makeBase(v)
                    }
                },
                onPick: { key in
                    choosingVersion = false
                    if let sheet = store.workout(id: key) { open(sheet) }
                },
                onNew: {
                    choosingVersion = false
                    // The copy opens its name sheet: once this one has gone.
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        duplicate()
                    }
                },
                onAdopt: { w in
                    guard let here = store.workout(id: runsheet.key) else { return }
                    store.stage(Family.adopt(w, into: here))
                    Task { await store.pushWorkouts() }
                },
                onDetach: { w in
                    for changed in Family.detach(w, in: store.myWorkouts) { store.stage(changed) }
                    Task { await store.pushWorkouts() }
                    if w.key == runsheet.key { choosingVersion = false }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Brand.surface)
        }
        .sheet(item: $sharing) { link in
            ShareSheet(link: link).presentationDetents([.medium, .large]).ignoresSafeArea()
        }
        .alert(shareProblem ?? "", isPresented: Binding(get: { shareProblem != nil }, set: { if !$0 { shareProblem = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $logging) {
            NavigationStack { LogSessionView(runsheet: runsheet, seed: false) }
        }
        .sheet(isPresented: $naming) {
            NameSheet(title: runsheet.title, creator: runsheet.creator ?? "") { title, creator in
                var next = runsheet
                next.title = title
                next.creator = creator
                apply(next)
                if saveAfterNaming {
                    saveAfterNaming = false
                    if !title.isEmpty { keep() }
                }
            }
        }
        // A sheet, not a system dialog: there Save took the coral tint and sat on Discard's red,
        // two reds apart by a shade, and iOS 26 hid Keep editing (Nick, 15 Nov 2026).
        .sheet(isPresented: $confirmLeave) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Save this workout?")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Brand.ink)
                Text("Save keeps it in Mine. Discard deletes it.")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
                    .padding(.bottom, 6)
                Button("Save") {
                    confirmLeave = false
                    keep()
                    dismiss()
                }
                .buttonStyle(BigButtonStyle())
                .accessibilityIdentifier("leave-save")
                Button("Discard") {
                    confirmLeave = false
                    discardNew()
                }
                .buttonStyle(BigButtonStyle(tint: Brand.danger, filled: false))
                .accessibilityIdentifier("leave-discard")
                Button("Keep editing") { confirmLeave = false }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .frame(maxWidth: .infinity, minHeight: Tap.regular)
                    .accessibilityIdentifier("leave-keep-editing")
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(330)])
            .presentationDragIndicator(.visible)
            .presentationBackground(Brand.surface)
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                pendingSave?.cancel()
                let sheet = runsheet
                Task { await store.deleteWorkout(sheet) }
                dismiss()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("Sessions you already logged against it stay in History.")
        }
        .confirmationDialog("Change it for…", isPresented: Binding(get: { asking != nil && editing == nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
            scopeButtons
        } message: {
            Text("Just this time: the next session runs it changed and keeps it as your version. Update workout: changes it for every session from now on.")
        }
        .onDisappear { flushSave() }
    }

    @ViewBuilder
    private var scopeButtons: some View {
        Button("Just this time") { answer(.once) }
            .accessibilityIdentifier("scope-once")
        Button("Update workout") { answer(.base) }
            .accessibilityIdentifier("scope-base")
        Button("Cancel", role: .cancel) { asking = nil }
    }

    private func answer(_ to: EditScope) {
        let held = asking
        asking = nil
        scope = to
        switch held {
        case .change(let next): apply(next)
        case nil: break
        }
    }

    // MARK: - Versions

    /// While the page holds a "Just this time" change: what it means and the two ways out.
    private var onceBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Just this time").font(.subheadline.weight(.bold)).foregroundStyle(Brand.ink)
            Text("Start runs it as changed; it is kept with that session as your version, not on the workout.")
                .font(.caption)
                .foregroundStyle(Brand.body)
            HStack(spacing: 16) {
                Button("Update workout instead") {
                    scope = .base
                    onceFrom = nil
                    commit(runsheet)
                }
                .accessibilityIdentifier("once-keep")
                Button("Undo changes") {
                    if let before = onceFrom { runsheet = before }
                    onceFrom = nil
                    scope = nil
                }
                .foregroundStyle(Brand.muted)
                .accessibilityIdentifier("once-undo")
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.coralSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("once-banner")
    }

    /// The workout with the version's items, seeded as the page seeds: its session keeps it as its version.
    private func runVersion(_ v: Versions.Row) {
        guard var sheet = store.workout(id: runsheet.key) else { return }
        sheet.items = v.items
        store.startPlan = Versions.StartPlan(key: sheet.key, version: SessionVersion(items: v.items))
        onStart(store.seeded(sheet), startedFrom)
    }

    /// The session keeps a "Just this time" change as its version: the page against itself before
    /// the change, so the loads it filled in on opening go back to the workout's own.
    private func planStart() {
        let base = store.workout(id: runsheet.key) ?? runsheet
        store.startPlan = Versions.StartPlan(key: runsheet.key, version: onceFrom.flatMap { Versions.of(run: runsheet, auto: $0, base: base) })
    }

    /// The version becomes the workout, items as the session kept them (not seeded), so it no
    /// longer shows as a version.
    private func makeBase(_ v: Versions.Row) {
        var next = store.workout(id: runsheet.key) ?? runsheet
        next.items = v.items
        scope = .base
        onceFrom = nil
        guard editable else { return commit(store.seeded(next)) }
        pendingSave?.cancel()
        store.stage(next)
        Task { await store.pushWorkouts() }
        runsheet = store.seeded(next)
        inStep()
    }

    /// The page and the store's copy of its workout agree as of now.
    private func inStep() {
        mirrored = store.workout(id: runsheet.key)
        pageBase = runsheet
    }

    /// The store's copy changed and not from this page: the page takes it, with what was changed
    /// here and not yet saved laid over it (`WorkoutMerge`).
    private func follow(_ now: Runsheet?) {
        guard seeded, let now, now != mirrored, let base = pageBase else { return }
        let theirs = store.seeded(now)
        runsheet = WorkoutMerge.merge(base: base, local: runsheet, remote: theirs, localNewer: true)
        mirrored = now
        pageBase = theirs
        if onceFrom != nil { onceFrom = theirs }
        if let id = editing?.id { editing = find(id) }
        // A save waiting to go out holds the page as it was: it goes again, as it is now.
        if let waiting = pendingSave, !waiting.isCancelled, runsheet != theirs { scheduleSave() }
    }

    // MARK: - Editing in place

    private func remove(_ step: ExerciseStep) {
        let before = runsheet
        apply(Edit.removeStep(runsheet, stepId: step.id))
        undo = ("Removed \(step.exercise.name)", before)
    }

    private func duplicate(_ step: ExerciseStep) {
        let before = runsheet
        apply(Edit.duplicateStep(runsheet, stepId: step.id))
        // Still waiting on "Change it for…": nothing to undo yet.
        if asking == nil { undo = ("Duplicated \(step.exercise.name)", before) }
    }

    /// Every change goes through here. On a workout that has been done, the first one asks whether
    /// it is for this session only; a "Just this time" change stays on the page, unsaved, until
    /// Start runs it.
    private func apply(_ next: Runsheet) {
        if mustAsk { return asking = .change(next) }
        guard scope != .once else {
            if onceFrom == nil { onceFrom = runsheet }
            runsheet = next
            if let id = editing?.id { editing = find(id) }
            return
        }
        commit(next)
    }

    /// Saves itself a moment after the last change. A catalogue workout is never written over: its
    /// first edit silently makes it yours, as a copy, and this screen carries on with the copy.
    private func commit(_ next: Runsheet) {
        // A load changed here runs as written, whatever last session's was (review D4).
        let written = Written.changed(from: runsheet, to: next)
        guard !editable else {
            store.markWritten(next.key, steps: written)
            runsheet = next
            if let id = editing?.id { editing = find(id) }
            scheduleSave()
            return
        }
        let copy = Edit.duplicate(next, creator: store.profileName)
        // The copy keeps its step ids; an open sheet follows its step across either way.
        let renamed = Dictionary(zip(Edit.ids(next), Edit.ids(copy)), uniquingKeysWith: { a, _ in a })
        let wasSaved = saved
        store.markWritten(copy.key, steps: written.compactMap { renamed[$0] })
        runsheet = copy
        if let id = editing?.id { editing = renamed[id].flatMap(find) }
        store.stage(copy)
        inStep()
        Task {
            await store.pushWorkouts()
            if wasSaved { await store.toggleSaved(copy.key) }
        }
    }

    /// The page turns to another version of this workout: saved first, then seeded as on opening.
    private func open(_ sheet: Runsheet) {
        guard sheet.key != runsheet.key else { return }
        flushSave()
        runsheet = store.seeded(sheet)
        scope = nil
        onceFrom = nil
        inStep()
    }

    /// A copy of your own to vary, next to the original. The screen carries on with the copy.
    private func duplicate() {
        flushSave()
        // A "Just this time" change is never a workout of its own: the workout is what is copied.
        // A workout of its own beside the original, not the original edited: its own history, fresh
        // step ids, the week counted on ("… week 1" → "… week 2"), and the name sheet open on it.
        let copy = Edit.duplicateForNextWeek(onceFrom ?? runsheet, creator: store.profileName)
        runsheet = copy
        scope = nil
        onceFrom = nil
        store.stage(copy)
        inStep()
        Task { await store.pushWorkouts() }
        toast = "Duplicated · now editing the copy"
        naming = true
    }

    /// Save on a new workout, and the back prompt's Save: in Mine now, under "My workout" until it
    /// has a name of its own — the name sheet opens first if it has none.
    private func keep() {
        if runsheet.title.trimmingCharacters(in: .whitespaces).isEmpty {
            saveAfterNaming = true
            naming = true
            return
        }
        guard let sheet = Edit.storable(runsheet) else { return }
        pendingSave?.cancel()
        store.stage(sheet)
        inStep()
        Task { await store.pushWorkouts() }
        kept = true
        toast = "Saved to Mine"
    }

    /// The back prompt's Discard: the draft autosaved so far goes too.
    private func discardNew() {
        pendingSave?.cancel()
        pendingSave = nil
        kept = true
        if let stored = store.workout(id: runsheet.key), store.isMine(stored) {
            Task { await store.deleteWorkout(stored) }
        }
        dismiss()
    }

    /// The bookmark on a new workout saves it first, so it never bookmarks a workout that is not
    /// kept anywhere (it did, and so seemed to do nothing).
    private func bookmark() {
        if isNew && !kept {
            guard Edit.storable(runsheet) != nil else { return }
            keep()
            guard kept else { return }
        }
        let adding = !saved
        Task { await store.toggleSaved(runsheet.key) }
        toast = adding ? "Saved to Mine" : "Removed from saved"
    }

    /// Who can see it, as the store last heard from the server: this screen's copy can be older.
    private var current: Runsheet { store.workout(id: runsheet.key) ?? runsheet }
    private var isPublic: Bool { current.isPublic ?? false }

    /// The one edit that sends `public`; saved at once with whatever else is waiting. Private is
    /// private: it turns the shared link off too, as on the web.
    private func setPublic(_ on: Bool) {
        setReach(visibility: true) {
            $0.isPublic = on
            if !on { $0.unlisted = nil }
        }
        Task { await store.pushWorkouts() }
    }

    private func stopSharing() {
        setReach { $0.unlisted = nil }
        Task { await store.pushWorkouts() }
        toast = "Only you can open it now"
    }

    private func setReach(visibility: Bool = false, _ change: (inout Runsheet) -> Void) {
        pendingSave?.cancel()
        // A "Just this time" change is not the workout's: the workout as it was goes up.
        var next = onceFrom ?? runsheet
        change(&next)
        if onceFrom != nil { onceFrom = next } else { runsheet = next }
        store.stage(next, visibility: visibility)
        inStep()
    }

    /// Sends the workout's link. A private workout of yours opens for anyone with the link from now
    /// on, without being listed (review round 2, U4); the share sheet waits until the link works.
    private func share() {
        if store.isMine(runsheet) {
            guard store.user != nil else {
                shareProblem = "Sign in from Me to share your own workouts."
                return
            }
            if current.opensByLink { flushSave() } else { setReach { $0.unlisted = true } }
        }
        let (id, title) = (runsheet.key, current.title)
        linking = true
        Task {
            let url = await store.shareLink(id: id)
            linking = false
            if let url {
                sharing = SharedLink(url: url, title: title)
            } else {
                shareProblem = "Could not get a link for this workout. Check your connection and try again."
            }
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        // Autosaved as a draft from its first exercise on: a block left empty, or no name yet, no
        // longer holds the save back (Priyanka, 14 Nov 2026).
        guard let sheet = Edit.storable(runsheet) else { return }
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            store.stage(sheet)
            inStep()
            await store.pushWorkouts()
        }
    }

    /// Start never runs a workout of yours that is not stored: a session of one that is not would
    /// have no workout behind it in History, and a crash could not bring it back. A new one saved a
    /// moment ago, or still without a name, is saved now.
    private func keepBeforeStart() {
        guard editable else { return }
        guard store.workout(id: runsheet.key) == nil else { return flushSave() }
        pendingSave?.cancel()
        runsheet = Edit.storable(runsheet) ?? Edit.namedForStart(runsheet)
        store.stage(runsheet)
        inStep()
        kept = true
        Task { await store.pushWorkouts() }
    }

    /// In the store before it returns, so a session started next reads the edit as the workout,
    /// not as a version of it; the upload follows.
    private func flushSave() {
        guard let task = pendingSave, !task.isCancelled, let sheet = Edit.storable(runsheet) else { return }
        task.cancel()
        store.stage(sheet)
        inStep()
        Task { await store.pushWorkouts() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            WorkoutIcon(runsheet: runsheet, size: 64)
            VStack(alignment: .leading, spacing: 8) {
                Text(runsheet.title)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let credit = runsheet.source?.credit {
                    // The whole line opens the post in Safari: there is no creator page on the phone yet.
                    if let url = runsheet.source?.url.flatMap(URL.init(string:)) {
                        Link(destination: url) {
                            Text("\(credit) · original post \(Image(systemName: "arrow.up.right"))")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Brand.coralInk)
                        .accessibilityLabel("\(credit) · original post")
                    } else {
                        Text(credit).font(.footnote).foregroundStyle(Brand.muted)
                    }
                }
                if !meta.isEmpty {
                    Text(meta).font(.subheadline).foregroundStyle(Brand.muted)
                }
                // One line where it fits (Nick, 28 Dec 2026), tighter before it wraps.
                ViewThatFits(in: .horizontal) {
                    chips(compact: false)
                    chips(compact: true)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            pill("\(runsheet.minutes) min", filled: true)
                            if let level = runsheet.level { pill(level, filled: false) }
                        }
                        HStack(spacing: 6) {
                            if showsDone { doneChip(compact: false) }
                            if versionCount > 1 { versionsChip(compact: false) }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    /// Week by week has something to show: this workout's sessions or its other versions'.
    private var hasWeeks: Bool { !WeekTable.table(runsheet, results: store.results, workouts: store.myWorkouts).isEmpty }
    private var showsDone: Bool { Family.doneChip(done: store.doneCount(runsheet.key), table: hasWeeks) != nil }

    private func chips(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            pill("\(runsheet.minutes) min", filled: true, compact: compact)
            if let level = runsheet.level { pill(level, filled: false, compact: compact) }
            if showsDone { doneChip(compact: compact) }
            if versionCount > 1 { versionsChip(compact: compact) }
        }
    }

    /// The saved workout, the copies made from it and the versions your sessions ran: one count.
    private var versionCount: Int { family.count + versions.count }

    /// "done 7×" opens Week by week once there is a table to show (Nick, 28 Dec 2026: "week by
    /// week should be accessible under done 7x, not a separate panel for this").
    @ViewBuilder
    private func doneChip(compact: Bool) -> some View {
        let text = Family.doneChip(done: store.doneCount(runsheet.key), table: hasWeeks) ?? ""
        if !hasWeeks {
            pill(text, filled: false, brand: true, compact: compact)
        } else {
            // A button, not a link: a link in a list row draws its own chevron and takes the row.
            Button { showingWeeks = true } label: {
                pill(text, filled: false, brand: true, symbol: "chevron.right", compact: compact)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(text.hasPrefix("done") ? "\(text), week by week" : text)
            .accessibilityIdentifier("week-by-week")
        }
    }

    /// "3 versions" beside "done 7×", opening the versions menu (Nick, 28 Dec 2026: "we should put
    /// versions next to \"done 7x\" and in same line").
    private func versionsChip(compact: Bool) -> some View {
        Button { choosingVersion = true } label: {
            pill("\(versionCount) versions", filled: true, symbol: "chevron.down", compact: compact)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(versionCount) versions" + (family.count > 1 ? ", \(Family.place(of: runsheet, in: family))" : ""))
        .accessibilityIdentifier("family-row")
    }

    /// One row per embedded workout: its role, its title and how many exercises it adds.
    @ViewBuilder
    private var refRows: some View {
        ForEach(refs, id: \.ref.id) { item in
            HStack(spacing: 10) {
                Image(systemName: "link").foregroundStyle(Brand.coralInk)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\((item.ref.role ?? .main).label): \(item.sheet?.title ?? "a workout not on this phone")")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.ink)
                    Text(item.sheet.map { "\($0.exerciseSteps.count) exercises · runs where it sits in the list" } ?? "Skipped at Start")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ref-row")
        }
    }

    /// Loads given as a % of a training max: a way to set the maxes, and a note when one is missing.
    @ViewBuilder
    private var trainingMaxLink: some View {
        let pct = relative.filter { $0.targetPct != nil }
        let keys = Array(Set(pct.map(\.exercise.key))).sorted()
        if !relative.isEmpty {
            NavigationLink {
                TrainingMaxesView(
                    exercises: keys.map { k in pct.first { $0.exercise.key == k }!.exercise },
                    needsBodyweight: relative.contains { $0.loadFactor != nil }
                )
            } label: {
                let missing = keys.filter { store.trainingMaxes[$0] == nil }.count + (relative.contains { $0.loadFactor != nil } && store.bodyweightKg == nil ? 1 : 0)
                Label(missing > 0 ? "Set \(missing == 1 ? "a training max" : "\(missing) training maxes") to see these loads in kilos" : "Training maxes", systemImage: "percent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.coralInk)
            }
            .accessibilityIdentifier("training-maxes-link")
        }
    }

    /// Today's target and, when the workout's score has stood still, its stall. Nothing on a first run.
    @ViewBuilder
    private var progress: some View {
        if let today = Targets.today(store.prepared(runsheet), results: store.results, intent: Intent(rawValue: intent) ?? .maintain, kit: store.equipment) {
            TodayLine(today: today, delta: todayDelta(today))
        }
        if let stall = Stall.workout(runsheet, results: store.results), !dismissedStalls.contains(stall.id) {
            StallCard(stall: stall) {
                StallDismissals.dismiss(stall.id)
                dismissedStalls = StallDismissals.all()
            }
        }
    }

    /// "+2.5 kg" on today's first target, against that step's sets last time.
    private func todayDelta(_ today: Targets.Today) -> String? {
        let sheet = store.prepared(runsheet)
        guard let t = today.sets.first, let step = sheet.exerciseSteps.first(where: { $0.id == t.stepId }) else { return nil }
        return TodayLine.delta(t, last: LastTime.sets(store.results, for: step, in: sheet), unit: step.shortUnit)
    }

    /// "Benchmark · CrossFit", "Program · StrongLifts · Day A" — what it is, and whose.
    private var meta: String {
        var parts: [String] = []
        switch runsheet.source?.kind {
        case "benchmark": parts.append("Benchmark")
        case "program": parts.append("Program")
        case "protocol": parts.append("Protocol")
        case "article": parts.append("NHS")
        case "video": parts.append("Follow-along")
        case "user": parts.append("Yours")
        default: break
        }
        if let creator = runsheet.creator { parts.append(creator) }
        if let program = runsheet.program, !program.day.isEmpty { parts.append(program.day) }
        return parts.joined(separator: " · ")
    }

    private func pill(_ text: String, filled: Bool, brand: Bool = false, symbol: String? = nil, compact: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)).opacity(0.7) }
        }
            .fixedSize()
            .font((compact ? Font.footnote : .subheadline).weight(.bold))
            .padding(.horizontal, compact ? 8 : 12)
            .frame(height: 30)
            .background(brand ? Brand.coralSoft : (filled ? Brand.lineSoft : Brand.surface), in: Capsule())
            .overlay(Capsule().strokeBorder(filled || brand ? .clear : Brand.line))
            .foregroundStyle(brand ? Brand.coralInk : Brand.ink)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                keepBeforeStart()
                planStart()
                onStart(runsheet, startedFrom)
            } label: {
                Label("Start workout", systemImage: "play.fill")
            }
            .buttonStyle(BigButtonStyle())

            Button {
                bookmark()
            } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: Tap.big, height: Tap.big)
                    .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Brand.line))
                    .foregroundStyle(saved ? Brand.coral : Brand.ink)
            }
            .accessibilityLabel(saved ? "Remove from saved" : "Save to my list")
            .accessibilityIdentifier("bookmark")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private func settingSummary(_ e: ExerciseStep) -> String {
        var parts: [String] = []
        if !e.loadLabel.isEmpty { parts.append(e.loadLabel) }
        // 65% TM reads as the kilos it comes to, the way the timer will show it.
        if e.targetPct != nil || e.loadFactor != nil,
           let kg = Relative.target(e, maxes: store.trainingMaxes, bodyweightKg: store.bodyweightKg, kit: store.equipment) {
            parts.append(e.loadText(kg))
        }
        if let incline = e.incline { parts.append("\(Format.number(incline))% incline") }
        // Every set last time, in order — not the heaviest one (Priyanka, 14 Nov 2026).
        if let last = LastTime.lastSessionLabel(store.results, for: e, in: runsheet) { parts.append(last) }
        return parts.joined(separator: " · ")
    }

    /// Stepper changes take the same path as every other edit.
    private func bind(_ stepId: String, _ path: WritableKeyPath<ExerciseStep, Double?>) -> Binding<Double?> {
        Binding(
            get: { find(stepId)?[keyPath: path] },
            set: { value in apply(Edit.updateStep(runsheet, id: stepId) { $0[keyPath: path] = value }) }
        )
    }

    private func find(_ stepId: String) -> ExerciseStep? {
        runsheet.exerciseSteps.first { $0.id == stepId }
    }
}

/// "Saved to Mine" above the Start bar for two seconds.
private struct SavedToast: View {
    var text: String
    var onExpire: () -> Void

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(Brand.ink, in: Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("saved-toast")
            .task(id: text) {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { onExpire() }
            }
    }
}

/// The versions menu: this workout and the copies made from it, newest first. A tap switches the
/// page to one; each keeps its own workout name (Nick, 25 Dec 2026).
private struct FamilySheet: View {
    var current: String
    var members: [Runsheet]
    var rows: [Family.Row]
    var candidates: [Runsheet]
    /// The versions your sessions ran of this workout: Run and Make base sit with each.
    var runs: [Versions.Row] = []
    /// A workout of yours: copies can be made and added.
    var own = true
    var onRun: (Versions.Row) -> Void = { _ in }
    var onMakeBase: (Versions.Row) -> Void = { _ in }
    var onPick: (String) -> Void
    var onNew: () -> Void
    var onAdopt: (Runsheet) -> Void
    var onDetach: (Runsheet) -> Void
    @State private var adding = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(adding ? "Add an existing workout" : "\(rows.count + runs.count) versions")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Brand.muted)
                        .textCase(.uppercase)
                    Spacer()
                    if adding {
                        Button("Done") { adding = false }.font(.subheadline.weight(.semibold))
                    } else if own {
                        Button { onNew() } label: { Label("New version", systemImage: "plus") }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("family-new")
                    }
                }
                .tint(Brand.coralInk)
                .frame(minHeight: 44)
                if adding {
                    if candidates.isEmpty {
                        Text("No other workouts of yours to add.").font(.subheadline).foregroundStyle(Brand.muted)
                    }
                    ForEach(candidates, id: \.key) { w in
                        Button { onAdopt(w) } label: {
                            line(title: w.title, meta: "\(w.minutes) min", changes: nil, on: false, symbol: "plus.circle")
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ForEach(rows) { row in
                        Button { onPick(row.key) } label: {
                            line(title: row.title, meta: row.meta, changes: row.changes ?? (rows.count == 1 ? "the workout as saved" : "the first one"), on: row.key == current, symbol: row.key == current ? "checkmark.circle.fill" : "circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("family-version")
                        .contextMenu {
                            if rows.count > 1, let w = members.first(where: { $0.key == row.key }) {
                                Button { onDetach(w) } label: { Label("Take out of this card", systemImage: "rectangle.stack.badge.minus") }
                            }
                        }
                    }
                    if !runs.isEmpty { ran }
                    if own {
                        Button { adding = true } label: {
                            Label("Add an existing workout", systemImage: "rectangle.stack.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Brand.ink)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("family-add-existing")
                    }
                    if rows.count > 1 { Text("Hold one to take it out of this card.").font(.caption).foregroundStyle(Brand.muted) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }

    /// One row per version a session ran: what is different, how often and when last, with Run
    /// and Make base. Private: only the person who ran them sees it.
    private var ran: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Ways you have run it").font(.footnote.weight(.bold)).foregroundStyle(Brand.muted).textCase(.uppercase)
                Spacer()
                Text("only you see these").font(.caption).foregroundStyle(Brand.muted)
            }
            .padding(.top, 6)
            ForEach(runs) { v in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.changes).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink).lineLimit(2)
                        Text("\(v.sessions)× · last \(ISO8601.date(v.lastDone)?.formatted(date: .abbreviated, time: .omitted) ?? "")")
                            .font(.caption)
                            .foregroundStyle(Brand.muted)
                    }
                    Spacer(minLength: 4)
                    Button("Make base") { onMakeBase(v) }
                        .font(.subheadline)
                        .accessibilityIdentifier("version-make-base")
                    Button { onRun(v) } label: { Label("Run", systemImage: "play.fill") }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityLabel("Run this version: \(v.changes)")
                        .accessibilityIdentifier("version-run")
                }
                .buttonStyle(.borderless)
                .tint(Brand.coralInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Brand.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Brand.line))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("versions-card")
    }

    private func line(title: String, meta: String, changes: String?, on: Bool, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(on ? Brand.ink : Brand.faint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(meta).font(.caption).foregroundStyle(Brand.muted)
                if let changes { Text(changes).font(.caption.weight(.semibold)).foregroundStyle(Brand.coralInk).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(on ? Brand.surface : Brand.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Brand.ink : Brand.line, lineWidth: on ? 1.5 : 1))
        .contentShape(Rectangle())
    }
}
