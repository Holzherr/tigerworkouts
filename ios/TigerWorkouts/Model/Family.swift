import Foundation

/// A workout and the copies made from it with Duplicate, shown as one card (Nick, 25 Dec 2026:
/// approved "Weeks and versions of one workout share a card"; "Don't change the naming structure
/// to create version names - just make them workout names"). Display only: every version stays a
/// workout of its own, with its own name, sessions and week-by-week table. The link is
/// `duplicatedFrom`, the one `WeekTable.family` follows.
enum Family {
    /// One card on Mine: `lead` is the newest version, `members` all of them, newest first.
    struct Group: Hashable, Identifiable {
        var lead: Runsheet
        var members: [Runsheet]
        var id: String { lead.key }
        /// Every id whose sessions count for the card.
        var ids: Set<String> { Set(members.flatMap(\.lineage)) }
    }

    /// When a workout was made; one without a date counts as the oldest.
    static func made(_ r: Runsheet) -> Date { r.createdAt.flatMap(ISO8601.date) ?? .distantPast }

    /// This workout's versions among your own, newest made first; between equals, list order.
    /// Just the workout when it has none, or is not yours.
    static func members(of r: Runsheet, in own: [Runsheet]) -> [Runsheet] {
        guard own.contains(where: { $0.key == r.key }) else { return [r] }
        let ids = WeekTable.family(r, in: own)
        return own.enumerated().filter { ids.contains($0.element.key) }
            .sorted { a, b in
                let (x, y) = (made(a.element), made(b.element))
                return x != y ? x > y : a.offset < b.offset
            }
            .map(\.element)
    }

    /// The Mine list with each family folded into one card, where its first member stood.
    static func groups(_ list: [Runsheet], own: Set<String>) -> [Group] {
        let mine = list.filter { own.contains($0.key) }
        var seen = Set<String>()
        var out: [Group] = []
        for r in list where !seen.contains(r.key) {
            let members = own.contains(r.key) ? members(of: r, in: mine) : [r]
            seen.formUnion(members.map(\.key))
            out.append(Group(lead: members.first ?? r, members: members))
        }
        return out
    }

    /// "3 versions" on a card that holds more than one.
    static func chip(_ count: Int) -> String? { count > 1 ? "\(count) versions" : nil }

    /// The chip that opens Week by week: "done 7×" once this workout has been done; a copy not
    /// done yet whose earlier versions have history still gets a way in. Nil with neither.
    static func doneChip(done: Int, table: Bool) -> String? {
        done > 0 ? "done \(done)×" : table ? "week by week" : nil
    }

    /// Where this one sits among its versions: "newest", "2nd of 3".
    static func place(of r: Runsheet, in members: [Runsheet]) -> String {
        guard let i = members.firstIndex(where: { $0.key == r.key }), i > 0 else { return "newest" }
        let n = i + 1
        let suffix = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(suffix) of \(members.count)"
    }

    /// One line of the versions menu.
    struct Row: Identifiable, Hashable {
        var key: String
        var title: String
        /// "34 min · done 2× · last Tue 22 Dec"
        var meta: String
        /// What it does differently from the one made before it; nil for the first.
        var changes: String?
        var id: String { key }
    }

    /// The menu's rows, in the members' order.
    static func rows(_ members: [Runsheet], results: [SessionResult], calendar: Calendar = .current, locale: Locale = .current) -> [Row] {
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = locale
        day.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return members.enumerated().map { i, r in
            let at = results.filter(r.owns).map(\.startedDate)
            let meta = (["\(r.minutes) min", at.isEmpty ? "not done yet" : "done \(at.count)×", at.max().map { "last \(day.string(from: $0))" }] as [String?])
                .compactMap { $0 }.joined(separator: " · ")
            let before = members.indices.contains(i + 1) ? members[i + 1] : nil
            return Row(key: r.key, title: r.title, meta: meta, changes: before.map { Versions.changes(from: $0.items, to: r.items) })
        }
    }

    /// Your workouts that could join this card: not in it, and not yet a copy of another.
    static func candidates(for r: Runsheet, in own: [Runsheet]) -> [Runsheet] {
        let ids = WeekTable.family(r, in: own)
        return own.filter { !ids.contains($0.key) && $0.duplicatedFrom == nil }
    }

    /// An existing workout pulled into this card: it now counts as made from `r`.
    static func adopt(_ w: Runsheet, into r: Runsheet) -> Runsheet {
        var out = w
        out.duplicatedFrom = r.key
        return out
    }

    /// Taken out of its card: the workouts to save. It stands alone again, and the copies made
    /// from it hang off what it was made from, so the rest of the card stays together.
    static func detach(_ w: Runsheet, in own: [Runsheet]) -> [Runsheet] {
        var out = w
        out.duplicatedFrom = nil
        let children = own.filter { $0.duplicatedFrom == w.key }
        // The first one of a card has nothing above it: its copies gather under the oldest of them.
        let parent = w.duplicatedFrom ?? children.min { made($0) < made($1) }?.key
        return [out] + children.map { c in
            var c = c
            c.duplicatedFrom = c.key == parent ? nil : parent
            return c
        }
    }
}
