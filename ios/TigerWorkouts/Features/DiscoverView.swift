import SwiftUI

/// Home, as Nick picked it after Priyanka found it too busy (17 Oct 2026): a plain list. Two pill
/// tabs under the search field. Mine: what your coach sent, then your own and saved workouts, each
/// row one tap to its page and a coral play to start it. Discover: the For you picks and the whole
/// catalogue, filtered by kind. Searching lists matches from everything.
struct DiscoverView: View {
    @Environment(Store.self) private var store
    var onStart: (Runsheet, SessionOrigin?) -> Void

    @State private var tab: Tab = .mine
    @State private var query = ""
    @State private var filter: Kind?
    @State private var writing: Runsheet?
    /// Workouts pushed on this stack; a tigerworkouts://w/<id> link from the website lands here.
    @State private var path: [Opened] = []
    /// A link that arrived before the catalogue was in — a cold launch from the Up next widget —
    /// opened once it is.
    @State private var pendingLink: String?
    /// Why a linked workout did not open: private, or no answer from the server.
    @State private var linkProblem: String?

    /// A workout on the stack, with the list it was tapped in: the session it starts records that.
    struct Opened: Hashable {
        var key: String
        var from: SessionOrigin?
    }

    enum Tab: String, CaseIterable, Identifiable {
        case mine = "Mine", discover = "Discover"
        var id: String { rawValue }
    }

    /// The catalogue's own source kinds, in the web app's filter order.
    enum Kind: String, CaseIterable, Identifiable {
        case coach, benchmark, program, protocolKind = "protocol", article, video
        var id: String { rawValue }
        var label: String {
            switch self {
            case .coach: "Coaches"
            case .benchmark: "Benchmarks"
            case .program: "Programs"
            case .protocolKind: "Protocols"
            case .article: "NHS"
            case .video: "Follow-alongs"
            }
        }
    }

    private func kind(of r: Runsheet) -> Kind? { r.source.flatMap { Kind(rawValue: $0.kind) } }

    private var listId: String { searching ? "search" : tab.rawValue }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var results: [Runsheet] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.allWorkouts.filter { sheet in
            (filter == nil || kind(of: sheet) == filter)
                && (q.isEmpty
                    || sheet.title.lowercased().contains(q)
                    || (sheet.creator?.lowercased().contains(q) ?? false)
                    || (sheet.tags ?? []).contains { $0.lowercased().contains(q) }
                    || sheet.exerciseSteps.contains { $0.exercise.name.lowercased().contains(q) })
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if searching {
                            browse
                        } else {
                            tabs
                            if tab == .mine { mine } else { discover }
                        }
                    }
                    // Search, Mine and Discover key their rows by workout, and a lazy stack keeps a built
                    // row by its key: without a fresh stack per list, Mine drew a saved workout with the
                    // search row's chevron instead of its play button.
                    .padding(.vertical, 8)
                    // Room under the last row so it clears the floating tab bar.
                    .padding(.bottom, 40)
                    // Outside the padding, so scrolling to it shows the top of the list.
                    .id(listId)
                }
                .background(Brand.canvas)
                .refreshable {
                    await store.sync()
                    // A sync that redraws the long list while the spinner shows left it pulled down,
                    // the spinner's height short of the top (#155): once the spinner has gone, back up.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation(.snappy) { proxy.scrollTo(listId, anchor: .top) }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .navigationTitle("Workouts")
            // The title sits in the bar, level with +, not on a row of its own above the search
            // field (Nick, 16 Nov 2026). History and Me do the same.
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: Opened.self) { opened in
                if let sheet = store.workout(id: opened.key) {
                    WorkoutDetailView(runsheet: sheet, startedFrom: opened.from, onStart: onStart)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        writing = Edit.newRunsheet(creator: store.profileName)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Brand.coralInk)
                            .frame(width: 36, height: 36)
                            .background(Brand.coralSoft, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New workout")
                }
            }
            .onOpenURL { url in
                // A workout link: https://tigerworkouts.com/#/w/<id> (a universal link) or
                // tigerworkouts://w/<id> ("Open in the app" on the website). The Up next widget's
                // tigerworkouts://do/<id> starts the session (RootView).
                guard case .workout(let id) = AppLink.parse(url) else { return }
                if store.loaded { openLink(id) } else { pendingLink = id }
            }
            .onChange(of: store.loaded) { _, loaded in
                guard loaded, let id = pendingLink else { return }
                pendingLink = nil
                openLink(id)
            }
            .alert(linkProblem ?? "", isPresented: Binding(get: { linkProblem != nil }, set: { if !$0 { linkProblem = nil } })) {
                Button("OK", role: .cancel) {}
            }
            // New workout opens an empty one on the workout screen: the one editor.
            .navigationDestination(item: $writing) { sheet in
                WorkoutDetailView(runsheet: sheet, isNew: true, onStart: onStart)
            }
        }
    }

    private func openLink(_ id: String) {
        guard store.workout(id: id) == nil else { return show(id) }
        // Someone else's workout, shared by link or public: asked for once.
        Task {
            switch await store.fetchLinked(id: id) {
            case .found: show(id)
            case .hidden: linkProblem = "This workout is private. Only its owner can open it."
            case .offline: linkProblem = "Could not load this workout. Check your connection."
            }
        }
    }

    private func show(_ id: String) {
        query = ""
        path = [Opened(key: id, from: .link)]
    }

    // MARK: - Tabs

    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { t in
                pill(t.rawValue, on: tab == t) { tab = t }
                    .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    // MARK: - Mine

    @ViewBuilder
    private var mine: some View {
        // What your coach sent comes first: it is the reason you opened the app today.
        let assigned = store.coachAssignments.compactMap { a in store.workout(id: a.workoutId).map { (a, $0) } }
        let sheets = Home.mine(own: store.myWorkouts, all: store.allWorkouts, saved: store.saved, results: store.results, skip: Set(assigned.map(\.1.key)))
        let last = Home.lastDone(store.results)
        let own = Set(store.myWorkouts.map(\.key))
        if assigned.isEmpty && sheets.isEmpty {
            ContentUnavailableView {
                Label("No workouts yet", systemImage: "bookmark")
            } description: {
                Text("Write your own with +, or save one from Discover.")
            } actions: {
                Button("Discover workouts") { tab = .discover }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 40)
        } else {
            // A workout and the copies made from it are one card, its newest version on it.
            let groups = Family.groups(sheets, own: own)
            // One card to do next: what a coach sent, until it is done or another workout was
            // started instead, else Mine's own pick.
            let coachNext = assigned.first { Coaching.holdsUpNext($0.0, results: store.results) }?.0.id
            let pick = coachNext == nil ? NextUp.pick(groups.map(\.lead), own: own, results: store.results, family: Dictionary(uniqueKeysWithValues: groups.map { ($0.lead.key, $0.ids) })) : nil
            let next = pick?.id
            // Up next leads: Mine's above what a coach sent (done or passed over then), a coach's atop theirs.
            let ordered = Home.upNextFirst(groups) { $0.lead.key == next }
            let lead = ordered.first.map { $0.lead.key == next } == true ? 1 : 0
            ForEach(Array(ordered.prefix(lead))) { mineRow($0, own: own, last: last, pick: pick) }
            ForEach(Home.upNextFirst(assigned) { $0.0.id == coachNext }, id: \.0.id) { pair in
                let (a, sheet) = pair
                let coach = Coaching.name(for: a, in: store.coaching)
                let done = Coaching.isDone(a, results: store.results)
                let note = a.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                row(sheet, meta: "\(sheet.minutes) min · from \(coach)\(done ? " · done" : "")", tint: Brand.coralInk, from: a.id == coachNext ? .upNext : .coach, play: true,
                    card: Card(badge: done ? nil : "New · made for you", why: done ? nil : (note?.isEmpty == false ? note : Home.why(sheet)), contents: Home.contents(sheet), upNext: a.id == coachNext))
            }
            ForEach(Array(ordered.dropFirst(lead))) { mineRow($0, own: own, last: last, pick: pick) }
        }
    }

    /// A Mine card: its play and its page both record `Home.origin`, so Up next reads apart. A
    /// coach's card that is Up next records `up_next` too (review D2).
    /// A card that stands for several versions shows the newest, says how many, and counts when
    /// any of them was last done; New is still the newest one's own.
    private func mineRow(_ group: Family.Group, own: Set<String>, last: [String: Date], pick: NextUp.Pick?) -> some View {
        let sheet = group.lead
        let done = group.members.compactMap { Home.lastDone(of: $0, in: last) }.max()
        let fresh = own.contains(sheet.key) && Home.lastDone(of: sheet, in: last) == nil
        let next = sheet.key == pick?.id
        let meta = [Home.line(minutes: sheet.minutes, level: sheet.level, lastDone: done), next ? NextUp.usualLine(pick) : nil].compactMap { $0 }.joined(separator: " · ")
        return row(sheet, meta: meta, from: Home.origin(of: sheet, own: own, next: pick?.id),
                   play: true, card: Card(badge: fresh ? Home.badge(sheet) : nil, why: fresh ? Home.why(sheet) : nil, contents: Home.contents(sheet), upNext: next, upNextLabel: NextUp.badge(pick), versions: Family.chip(group.members.count)))
    }

    // MARK: - Discover

    /// The kind chips, then the For you picks under their reasons while no chip is on, then the
    /// catalogue.
    @ViewBuilder
    private var discover: some View {
        chips
        if filter == nil {
            let recs = Recommend.recommend(store.allWorkouts, results: store.results, saved: Array(store.saved))
            if !recs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(Recommend.grouped(recs).enumerated()), id: \.offset) { _, group in
                        header(group.reason, tint: Brand.coralInk)
                        ForEach(group.picks, id: \.runsheet.key) { pick in
                            row(pick.runsheet, meta: about(pick.runsheet), from: .recommended)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("for-you")
            }
        }
        catalogue
    }

    // MARK: - Browse

    @ViewBuilder
    private var browse: some View {
        chips
        catalogue
    }

    @ViewBuilder
    private var catalogue: some View {
        let found = results
        header(found.isEmpty ? "Nothing matches — try a creator, a program or an exercise." : "\(found.count) workout\(found.count == 1 ? "" : "s")")
        ForEach(found, id: \.key) { sheet in
            row(sheet, meta: about(sheet), from: .search)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                pill("All", on: filter == nil) { filter = nil }
                ForEach(Kind.allCases) { kind in
                    pill(kind.label, on: filter == kind) { filter = filter == kind ? nil : kind }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Pieces

    /// "20 min · CrossFit · Beginner".
    private func about(_ r: Runsheet) -> String {
        (["\(r.minutes) min"] + [r.creator, r.level].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }

    private func header(_ text: String, tint: Color = Brand.muted) -> some View {
        Text(text)
            .font(.footnote.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 20)
            .padding(.top, 6)
    }

    /// What a Mine card says beyond its name and meta (Nick, 18 Oct 2026), a line each: a New badge
    /// until it is first done, the description's first sentence, what is in it; `upNext` gives the
    /// one card to do next a light coral edge and an "Up next" label.
    struct Card {
        var badge: String?
        var why: String?
        var contents: String?
        var upNext = false
        /// "Up next · your usual" on the one started most.
        var upNextLabel = "Up next"
        /// "3 versions" on a card that stands for a workout and its copies.
        var versions: String?
    }

    /// One workout as a card: its name and one meta line open its page; with `play`, a coral play
    /// button on the right starts it straight away, last time's numbers carried over.
    private func row(_ sheet: Runsheet, meta: String, tint: Color = Brand.muted, from: SessionOrigin, play: Bool = false, card: Card = Card()) -> some View {
        // Nothing to run yet (named, no exercise): the card opens its page, it does not start.
        let play = play && !sheet.exerciseSteps.isEmpty
        return HStack(spacing: 12) {
            NavigationLink(value: Opened(key: sheet.key, from: from)) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        if card.badge != nil || card.upNext || card.versions != nil {
                            // Drawn above the title, read after it: the card is named by its title.
                            HStack(spacing: 6) {
                                if card.upNext { Text(card.upNextLabel).foregroundStyle(Brand.coralInk) }
                                if let badge = card.badge {
                                    Text(badge)
                                        .padding(.horizontal, 8).padding(.vertical, 1)
                                        .background(Brand.coralSoft, in: Capsule())
                                        .foregroundStyle(Brand.coralInk)
                                }
                                if let versions = card.versions {
                                    Text(versions)
                                        .padding(.horizontal, 8).padding(.vertical, 1)
                                        .background(Brand.canvas, in: Capsule())
                                        .foregroundStyle(Brand.ink)
                                }
                            }
                            .font(.caption.weight(.bold))
                            .padding(.bottom, 1)
                        }
                        Text(sheet.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Brand.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .accessibilitySortPriority(1)
                        if let credit = sheet.source?.credit {
                            Text(credit).font(.footnote).foregroundStyle(Brand.muted).lineLimit(1)
                        }
                        if let why = card.why {
                            Text(why).font(.footnote).foregroundStyle(Brand.body).lineLimit(1)
                        }
                        if let contents = card.contents, !contents.isEmpty {
                            Text(contents).font(.footnote).foregroundStyle(Brand.body).lineLimit(1)
                        }
                        Text(meta)
                            .font(.footnote)
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !play {
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Brand.faint)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            if play {
                Button {
                    onStart(store.seeded(sheet), from)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Brand.coral, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Start \(sheet.title)")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, play ? 10 : 14)
        .padding(.vertical, 10)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(card.upNext ? Brand.coral.opacity(0.45) : Brand.line, lineWidth: card.upNext ? 1.5 : 1))
        .padding(.horizontal, 16)
    }

    private func pill(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(on ? Brand.ink : Brand.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? .clear : Brand.line))
                .foregroundStyle(on ? Brand.canvas : Brand.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
