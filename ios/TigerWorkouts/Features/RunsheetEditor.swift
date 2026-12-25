import SwiftUI

/// The one way to edit a workout (specs/unified-editing.md). The workout screen uses it before a
/// session and the timer's Session sheet during one. One flat list: hold and drag a step within a
/// block, into another block or out on its own; hold a block's header (or tap its grip) to reorder
/// the blocks, each as one card. Tap a header for its rounds and rest, a step for its sheet; swipe a
/// step to remove it. With `editing` off it reads: headers, exercise and rest rows, a tap on an
/// exercise for its sheet, a hold on one for Duplicate, and a tap on a block's header opens that block alone for editing until
/// its Done (the workout screen, Nick 1 Nov 2026). The grip shows either way.
struct RunsheetEditor<Header: View>: View {
    var runsheet: Runsheet
    /// Off, the list reads except for the one block opened by a tap on its header.
    var editing = true
    /// A block to open for editing when the screen appears: a new workout's Block 1, so Add
    /// exercise is the first thing offered and Add block is not the only button (Nick, 15 Nov 2026).
    var openFirst: String? = nil
    /// Items done or running in a live session: shown, never moved or changed.
    var locked: Set<String> = []
    /// The step running now, marked on its row.
    var current: String?
    /// Grey line under one set of a straight-set block: last time's set of that number.
    var setHint: (ExerciseStep, Int) -> String? = { _, _ in nil }
    /// A straight-set block's incline, set from its grid; nil leaves the grid without one.
    var incline: (ExerciseStep) -> Binding<Double?>? = { _ in nil }
    /// Last time's incline for a step, shown under the grid's Incline row.
    var lastIncline: (ExerciseStep) -> Double? = { _ in nil }
    /// The grey line under an exercise's name.
    var summary: (ExerciseStep) -> String
    var onExercise: (ExerciseStep) -> Void
    var apply: (Runsheet) -> Void
    /// Told after a step, rest or block is removed, with a label and the workout as it was, so the
    /// screen can offer Undo.
    var onRemoved: ((String, Runsheet) -> Void)? = nil
    /// Hold an exercise → Duplicate.
    var onDuplicate: (ExerciseStep) -> Void
    @ViewBuilder var header: () -> Header

    /// Settings → Default rest: what an added rest starts at.
    @AppStorage(Switches.defaultRest) private var defaultRest = 30.0
    @State private var editingRest: RestStep?
    @State private var editingBlock: Block?
    @State private var picking: PickTarget?
    /// The reorder view, opened by holding a block's header or tapping its grip.
    @State private var reordering = false
    /// With `editing` off, the block a tap on its header opened for editing.
    @State private var focused: String?
    /// A short line after a drop that did not land where it was dropped.
    @State private var note: String?

    private struct PickTarget: Identifiable {
        var id: String { blockId ?? "loose" }
        var blockId: String?
    }

    /// "Removed Bench press", "Removed rest", "Removed 2 steps".
    static func removedLabel(_ sheet: Runsheet, _ ids: [String]) -> String {
        guard ids.count == 1 else { return "Removed \(ids.count) steps" }
        return sheet.exerciseSteps.first { $0.id == ids[0] }.map { "Removed \($0.exercise.name)" } ?? "Removed rest"
    }

    private var lockedSteps: Set<String> {
        Set(runsheet.items.filter { locked.contains($0.id) }.flatMap { item -> [String] in
            switch item {
            case .block(let b): b.steps.map(\.id)
            case .step(let s): [s.id]
            case .ref: []
            }
        })
    }

    var body: some View {
        // Reading, the add rows (and the set grid on them) show only under the block being edited.
        let rows = Edit.rows(runsheet).filter { !isAdd($0) || live(blockOf($0)) }
        let frozen = lockedSteps
        List {
            header()

            Section {
                // Headers are not drag sources: a header lifted alone left its steps behind, so
                // holding one opens the reorder view instead, and a step dropped on a header's slot
                // snaps back as on an add row's. Done and running step rows stay movable: SwiftUI
                // refuses every drop above a row that cannot move, so the move lands here and Edit
                // clamps it below them or keeps them in place.
                ForEach(rows) { row in
                    rowView(row, frozen: frozen)
                        .moveDisabled(!live(blockOf(row)) || isAdd(row) || isHeader(row))
                        .deleteDisabled(!live(blockOf(row)) || !isStep(row) || isFrozen(row, frozen))
                }
                .onMove { from, to in
                    guard let from = from.first else { return }
                    let moved = Edit.moveRowClamped(runsheet, from: from, to: to, locked: locked)
                    apply(moved.sheet)
                    if moved.clamped { show(Edit.clampNote) }
                    else if moved.sheet == runsheet, isFrozen(rows[from], frozen) { show(Edit.lockedNote) }
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { i -> String? in
                        if case .step(let id, _) = rows[i], !frozen.contains(id) { return id }
                        return nil
                    }
                    let before = runsheet
                    apply(ids.reduce(runsheet) { Edit.removeStep($0, stepId: $1) })
                    onRemoved?(Self.removedLabel(before, ids), before)
                }
            }

            // Adding is always there: reading, a new block opens for editing straight away.
            Section {
                Button {
                    let added = Edit.addBlock(runsheet)
                    apply(added)
                    if !editing { withAnimation { focused = added.items.last?.id } }
                } label: {
                    Label("Add block", systemImage: "square.stack.3d.up")
                }
                Button { picking = PickTarget(blockId: nil) } label: {
                    Label("Add a one-off exercise", systemImage: "figure.run")
                }
            }
            .foregroundStyle(Brand.coralInk)
            .listRowBackground(Brand.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Brand.canvas)
        .overlay(alignment: .bottom) {
            if let note {
                Text(note)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Brand.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("move-note")
            }
        }
        .task(id: openFirst) {
            if !editing, focused == nil, let openFirst { focused = openFirst }
        }
        .sheet(isPresented: $reordering) {
            BlockReorderView(draft: runsheet, locked: locked) { apply($0) }
        }
        .sheet(item: $editingRest) { rest in
            RestEditorView(seconds: rest.seconds) { seconds in
                apply(Edit.updateRest(runsheet, id: rest.id, seconds: seconds))
            } onRemove: {
                let before = runsheet
                apply(Edit.removeStep(runsheet, stepId: rest.id))
                onRemoved?("Removed rest", before)
            }
        }
        .sheet(item: $editingBlock) { block in
            BlockSheet(block: block) { changed in
                apply(Edit.updateBlock(runsheet, id: block.id) { $0 = changed })
            } onRemove: {
                let before = runsheet
                apply(Edit.remove(runsheet, itemId: block.id))
                onRemoved?("Removed \(block.name.isEmpty ? "block" : block.name)", before)
            }
        }
        .sheet(item: $picking) { target in
            ExercisePickerView { exercise in
                apply(Edit.addExercise(runsheet, to: target.blockId, exercise: exercise))
            }
        }
    }

    private func show(_ message: String) {
        withAnimation { note = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if note == message { withAnimation { note = nil } }
        }
    }

    private func isAdd(_ row: Edit.Row) -> Bool {
        if case .add = row { return true }
        return false
    }

    /// Whether a row's block takes edits: everything in edit mode, else the block opened by a tap.
    private func live(_ blockId: String?) -> Bool {
        editing || (blockId != nil && blockId == focused)
    }

    private func blockOf(_ row: Edit.Row) -> String? {
        switch row {
        case .block(let b), .add(let b): b
        case .step(_, let b): b
        }
    }

    private func isHeader(_ row: Edit.Row) -> Bool {
        if case .block = row { return true }
        return false
    }

    private func isStep(_ row: Edit.Row) -> Bool {
        if case .step = row { return true }
        return false
    }

    private func isFrozen(_ row: Edit.Row, _ frozen: Set<String>) -> Bool {
        switch row {
        case .block(let b): locked.contains(b)
        case .step(let s, _): frozen.contains(s)
        case .add: true
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func rowView(_ row: Edit.Row, frozen: Set<String>) -> some View {
        switch row {
        case .block(let id):
            if let b = runsheet.items.compactMap(\.asBlock).first(where: { $0.id == id }) {
                blockHeader(b, done: locked.contains(id))
            }
        case .step(let id, let blockId):
            if let step = Edit.findStep(runsheet, id) {
                stepRow(step, done: frozen.contains(id), fixed: !live(blockId))
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Brand.surface)
            }
        case .add(let blockId):
            // One exercise done for sets: the sets are the rows that matter, so they get a grid,
            // on the block's last row so a drag still counts rows the way it always has.
            if let b = runsheet.items.compactMap(\.asBlock).first(where: { $0.id == blockId }), let step = b.straightSetStep {
                VStack(alignment: .leading, spacing: 12) {
                    SetPlanGrid(block: b, step: step, locked: locked.contains(blockId), hint: { setHint(step, $0) },
                                incline: incline(step), lastIncline: lastIncline(step)) { change in
                        apply(change(runsheet))
                    }
                    if !locked.contains(blockId) { addButtons(blockId) }
                }
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.coralInk)
                .listRowBackground(Brand.surface)
            } else if !locked.contains(blockId) {
                addButtons(blockId)
                    .buttonStyle(.borderless)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.coralInk)
                    .listRowBackground(Brand.surface)
            }
        }
    }

    /// Two chips on one line: "Add exercise" and "Add rest" wrapped onto two lines each beside the
    /// set grid's controls (Nick, 1 Nov 2026). VoiceOver still hears the full names.
    private func addButtons(_ blockId: String) -> some View {
        HStack(spacing: 8) {
            Button { picking = PickTarget(blockId: blockId) } label: {
                Label("Exercise", systemImage: "plus").addChip()
            }
            .accessibilityLabel("Add exercise")
            Button { apply(Edit.addRest(runsheet, to: blockId, seconds: defaultRest)) } label: {
                Label("Rest", systemImage: "plus").addChip()
            }
            .accessibilityLabel("Add rest")
            Spacer()
        }
    }


    /// The header is a row of its own that never drags: holding it, or tapping its grip, opens the
    /// reorder view, every block as one card (TW-026, TW-042). Reading, a tap opens the block for
    /// editing and Done closes it; editing, a tap opens its rounds and rest.
    private func blockHeader(_ b: Block, done: Bool) -> some View {
        let open = live(b.id)
        return HStack(spacing: 0) {
            // A hold has already opened the reorder view by the time the finger lifts.
            Button {
                guard !done, !reordering else { return }
                if open { editingBlock = b } else { withAnimation { focused = b.id } }
            } label: {
                HStack(spacing: 8) {
                    Text(b.name.isEmpty ? "Block" : b.name).font(.headline).foregroundStyle(done ? Brand.muted : Brand.ink)
                    Text(Format.duration(b.estimatedSeconds)).font(.footnote).foregroundStyle(Brand.muted)
                    Spacer()
                    Text(b.modeLabel)
                        .font(.footnote.weight(.bold))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Brand.coralSoft, in: Capsule())
                        .foregroundStyle(Brand.coralInk)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in if !done { reordering = true } })
            .accessibilityLabel("\(b.name), \(b.modeLabel)")
            .accessibilityHint(done ? "" : open ? "Tap for rounds and rest. Hold to reorder blocks." : "Tap to edit this block. Hold to reorder blocks.")
            .accessibilityIdentifier(open && !editing ? "block-header-open" : "block-header")
            if !editing, focused == b.id {
                Button { withAnimation { focused = nil } } label: {
                    Text("Done")
                        .font(.footnote.weight(.bold))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Brand.ink, in: Capsule())
                        .foregroundStyle(Brand.surface)
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
                .accessibilityIdentifier("block-done")
            }
            if !done {
                Button { reordering = true } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Brand.faint)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reorder blocks")
                .accessibilityIdentifier("block-grip")
            }
        }
        .padding(.top, 4)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 6, trailing: 4))
    }

    @ViewBuilder
    private func stepRow(_ step: Step, done: Bool, fixed: Bool = false) -> some View {
        switch step {
        case .rest(let r):
            Button { if !done, !fixed { editingRest = r } } label: {
                HStack(spacing: 14) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 48, height: 48)
                        .background(Brand.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Brand.rest.opacity(0.7))
                    Text("Rest").foregroundStyle(Brand.body)
                    Spacer()
                    Text(Format.clock(r.seconds)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Brand.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(done ? 0.5 : 1)
        case .exercise(let e):
            Button { onExercise(e) } label: {
                HStack(spacing: 14) {
                    ExerciseThumb(ref: e.exercise, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.exercise.name).font(.body.weight(.medium)).foregroundStyle(Brand.ink)
                        if !summary(e).isEmpty {
                            Text(summary(e)).font(.footnote).foregroundStyle(Brand.muted)
                        }
                    }
                    Spacer(minLength: 8)
                    if e.id == current {
                        Text("now").font(.caption.weight(.bold)).foregroundStyle(Brand.coral)
                    }
                    Text(e.forLabel).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Brand.ink)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Brand.faint)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(done && e.id != current ? 0.5 : 1)
            .contextMenu {
                // Done and running exercises stay as they are.
                if !done {
                    Button { onDuplicate(e) } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    .accessibilityIdentifier("duplicate-step")
                }
            }
        }
    }
}

/// Every block as one line card — name, exercises, sets or rounds, time — to drag into a new order
/// (TW-026, specs/blocks-compact-and-drag.md part 3). A plain List in edit mode, because a SwiftUI
/// press-then-drag inside a List never took the drag (LEARNINGS 2026-09-30). Done applies the order;
/// each item moves whole, so a block keeps all its steps. Mid-session the done and running blocks
/// sit fixed at the top, and a card dropped above them lands right after the running one.
struct BlockReorderView: View {
    @State var draft: Runsheet
    var locked: Set<String> = []
    var onDone: (Runsheet) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note: String?
    @State private var drops = 0

    var body: some View {
        NavigationStack {
            List {
                if let note {
                    Text(note)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.coralInk)
                        .listRowBackground(Brand.coralSoft)
                        .accessibilityIdentifier("move-note")
                }
                let cards = Edit.cards(draft)
                let fixed = cards.prefix { locked.contains($0.id) }.count
                Section {
                    ForEach(Array(cards.dropFirst(fixed))) { item in
                        card(item, fixed: false)
                    }
                    .onMove { from, to in
                        let moved = Edit.moveCard(draft, from: IndexSet(from.map { $0 + fixed }), to: to + fixed, locked: locked)
                        draft = moved.sheet
                        // Nothing goes above the done and running blocks: the top here is next.
                        note = moved.clamped || (fixed > 0 && to == 0 && from.first != 0) ? Edit.clampNote : nil
                        drops += 1
                    }
                } header: {
                    // Done and running blocks sit above the list, not in it: a row that cannot
                    // move also refuses every drop above it, so SwiftUI would snap the card back.
                    if fixed > 0 {
                        VStack(spacing: 8) {
                            ForEach(Array(cards.prefix(fixed))) { item in
                                card(item, fixed: true)
                                    .padding(.horizontal, 16)
                                    .background(Brand.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .textCase(nil)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("fixed-cards")
                    }
                } footer: {
                    Text("Drag a card to move the block, steps and all.")
                }
            }
            .accessibilityIdentifier("reorder-list")
            .environment(\.editMode, .constant(.active))
            .sensoryFeedback(.impact(weight: .medium), trigger: drops)
            .navigationTitle("Reorder blocks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(draft)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func card(_ item: Item, fixed: Bool) -> some View {
        HStack(spacing: 12) {
            if fixed {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(Brand.faint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(item)).font(.body.weight(.semibold)).foregroundStyle(fixed ? Brand.muted : Brand.ink).lineLimit(1)
                Text(Self.detail(item)).font(.footnote).foregroundStyle(Brand.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Format.duration(item.estimatedSeconds)).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Brand.muted)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    static func title(_ item: Item) -> String {
        switch item {
        case .block(let b): b.name.isEmpty ? "Block" : b.name
        case .step(.exercise(let e)): e.exercise.name
        case .step(.rest): "Rest"
        case .ref: "Included workout"
        }
    }

    /// "2 exercises · 8 rounds", "1 exercise · 5 sets", "3 exercises · AMRAP 10:00".
    static func detail(_ item: Item) -> String {
        switch item {
        case .block(let b):
            let n = b.steps.compactMap(\.asExercise).count
            let exercises = "\(n) exercise\(n == 1 ? "" : "s")"
            let runs = b.straightSetStep != nil ? "\(b.repeatCount) set\(b.repeatCount == 1 ? "" : "s")"
                : b.runMode == .rounds ? "\(b.repeatCount) round\(b.repeatCount == 1 ? "" : "s")" : b.modeLabel
            return "\(exercises) · \(runs)"
        case .step(.exercise(let e)): return e.forLabel
        case .step(.rest(let r)): return Format.clock(r.seconds)
        case .ref: return ""
        }
    }
}

/// A block's settings: what the form used to show inline, now behind a tap on the block's header.
struct BlockSheet: View {
    @State var block: Block
    var onChange: (Block) -> Void
    var onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Block name", text: $block.name).font(.headline)
                    Picker("Runs as", selection: Binding(get: { block.mode ?? .rounds }, set: { block.mode = $0 })) {
                        Text("Rounds").tag(BlockMode.rounds)
                        Text("For time").tag(BlockMode.fortime)
                        Text("AMRAP").tag(BlockMode.amrap)
                        Text("EMOM").tag(BlockMode.emom)
                    }
                    if block.runMode == .amrap {
                        Stepper(value: seconds(\.timeCapSec, 600), in: 60...3_600, step: 60) {
                            LabeledContent("Cap", value: Format.clock(block.timeCapSec ?? 600))
                        }
                    } else if block.runMode == .emom {
                        Stepper(value: seconds(\.everySec, 60), in: 20...300, step: 10) {
                            LabeledContent("Every", value: Format.clock(block.everySec ?? 60))
                        }
                        Stepper(value: $block.repeatCount, in: 1...60) {
                            LabeledContent((block.everySec ?? 60) == 60 ? "Minutes" : "Intervals", value: "\(block.repeatCount)")
                        }
                    } else {
                        Stepper(value: $block.repeatCount, in: 1...60) {
                            LabeledContent("Rounds", value: "\(block.repeatCount)")
                        }
                    }
                    Stepper(value: seconds(\.restBetweenSec, 0), in: 0...600, step: 15) {
                        LabeledContent("Rest between rounds", value: (block.restBetweenSec ?? 0) == 0 ? "none" : Format.clock(block.restBetweenSec ?? 0))
                    }
                }
                Section {
                    Button("Remove block", role: .destructive) {
                        onRemove()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: block) { _, changed in onChange(changed) }
        }
        .presentationDetents([.medium, .large])
    }

    /// 0 means "not set" for the optional block timings, as the form had it.
    private func seconds(_ path: WritableKeyPath<Block, Double?>, _ fallback: Double) -> Binding<Double> {
        Binding(
            get: { block[keyPath: path] ?? fallback },
            set: { block[keyPath: path] = $0 == 0 ? nil : $0 }
        )
    }
}

/// The workout's own name and who wrote it.
struct NameSheet: View {
    @State var title: String
    @State var creator: String
    var onDone: (String, String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $title).font(.headline)
                TextField("Who wrote it", text: $creator)
            }
            .navigationTitle("Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(title.trimmingCharacters(in: .whitespaces), creator.isEmpty ? nil : creator)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private extension View {
    func addChip() -> some View {
        lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Brand.coralSoft, in: Capsule())
    }
}
