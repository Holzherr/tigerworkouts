import Foundation

/// What the finish screen leads with: which workout this was in the count, the streak, the records
/// set today and how it compares with the last time the same workout was done. Ported one for one
/// from `src/features/results/celebrate.ts`.
enum Celebrate {
    struct Deltas: Hashable, Sendable {
        var score: Double?
        var durationSec: Double?
        var volume: Double?
    }

    /// One exercise's heaviest (or fastest) working set against the last time of the same workout.
    struct LiftDelta: Hashable, Sendable {
        var exerciseKey: String
        /// Today's top load, in the exercise's stored unit.
        var top: Double
        /// Today's top minus last time's.
        var delta: Double
    }

    /// Session RPE (Foster): the 1–10 rating, and rating × minutes as the session's load.
    struct Effort: Hashable, Sendable {
        var rpe: Double
        var load: Double?
        var lastLoad: Double?
    }

    struct Celebration: Hashable, Sendable {
        /// 42 for the 42nd session ever logged, this one included.
        var ordinal: Int
        var streak: Streak
        var prs: [Logbook.SessionPR]
        /// A round faster than any before it in this workout, per block.
        var rounds: [Rounds.PR] = []
        /// Load × reps over the whole session. Nil when nothing was both loaded and counted.
        var volume: Double?
        /// The previous session of the same workout, if there is one.
        var last: SessionResult?
        /// This session minus the last one, per number both have.
        var deltas = Deltas()
        /// The top load per exercise against last time, changed ones first, three at most
        /// (Nick, 28 Dec 2026: "what matters more is weights I did / effort I put in").
        var lifts: [LiftDelta] = []
        /// The session's effort rating, once it has one.
        var effort: Effort?
    }

    struct DeltaLine: Hashable, Sendable {
        var label: String
        var text: String
        /// True when this is the better direction, false when worse, nil when neither.
        var better: Bool?
    }

    static func same(_ a: SessionResult, _ b: SessionResult) -> Bool {
        if let x = a.id, let y = b.id { return x == y }
        return a.runsheetId == b.runsheetId && a.startedAt == b.startedAt
    }

    /// Load × reps across every exercise in the session.
    static func totalVolume(_ r: SessionResult) -> Double? {
        let vs = r.steps.compactMap { Logbook.volume(Logbook.sets(of: $0)) }
        return vs.isEmpty ? nil : vs.reduce(0, +)
    }

    /// The heaviest working load per exercise, in the order first done. A measure logged as a load
    /// (metres, seconds, calories) is not one.
    static func topLoads(_ r: SessionResult) -> [(key: String, top: Double)] {
        var out: [(key: String, top: Double)] = []
        for s in r.steps {
            guard let top = Logbook.sets(of: s).filter({ $0.isWorking }).compactMap(\.load).filter({ $0 > 0 }).max() else { continue }
            if let i = out.firstIndex(where: { $0.key == s.exerciseKey }) { out[i].top = max(out[i].top, top) }
            else { out.append((s.exerciseKey, top)) }
        }
        return out
    }

    /// Rating × minutes, whole: Foster's session load.
    static func sessionLoad(_ r: SessionResult) -> Double? {
        guard let rpe = r.rpe, let d = r.durationSec, d > 0 else { return nil }
        return (rpe * d / 60).rounded()
    }

    /// `all` is every session logged, with or without this one in it.
    /// `lineage` (`Runsheet.lineage`) lets an edited copy's rounds race the original's. `runsheet`,
    /// the workout it ran, keeps the blocks whose round time the timer fixed out of the round records.
    static func celebrate(_ result: SessionResult, all: [SessionResult], today: Date? = nil, lineage: [String]? = nil, runsheet: Runsheet? = nil) -> Celebration {
        let others = all.filter { !same($0, result) }
        let before = others.filter { $0.startedAt < result.startedAt }
        let last = result.activity != nil ? nil : before
            .filter { $0.runsheetId == result.runsheetId && $0.activity == nil }
            .max { $0.startedAt < $1.startedAt }
        let volume = totalVolume(result)
        let lastVolume = last.flatMap(totalVolume)
        func diff(_ a: Double?, _ b: Double?) -> Double? { a.flatMap { a in b.map { a - $0 } } }
        let was = Dictionary(last.map(topLoads)?.map { ($0.key, $0.top) } ?? [], uniquingKeysWith: { a, _ in a })
        let both = topLoads(result).compactMap { now in was[now.key].map { LiftDelta(exerciseKey: now.key, top: now.top, delta: now.top - $0) } }
        let lifts = Array((both.filter { $0.delta != 0 } + both.filter { $0.delta == 0 }).prefix(3))
        let effort = result.rpe.map { Effort(rpe: $0, load: sessionLoad(result), lastLoad: last.flatMap(sessionLoad)) }
        return Celebration(
            ordinal: before.count + 1,
            streak: EffortModel.streak(others.filter { $0.startedAt <= result.startedAt } + [result], today: today ?? result.wallDate),
            prs: Logbook.sessionPRs(result, all: all),
            rounds: Rounds.prs(result, all: all, lineage: lineage, runsheet: runsheet),
            volume: volume,
            last: last,
            // A capped for-time scored the cap, not a finish time: nothing to set against a finish.
            deltas: Deltas(score: result.capped == true || last?.capped == true ? nil : diff(result.score, last?.score), durationSec: diff(result.durationSec, last?.durationSec), volume: diff(volume, lastVolume)),
            lifts: lifts,
            effort: effort
        )
    }

    /// `fmtScore` in progression.ts: a score in its type's words.
    /// A load in lb when `lb`; the text kept on a result is always written in kg.
    static func formatScore(_ type: ScoreType, _ score: Double, lb: Bool = Units.lb) -> String {
        switch type {
        case .time: return Format.clock(score)
        case .rounds:
            let extra = Int(((score.truncatingRemainder(dividingBy: 1)) * 1000).rounded())
            let rounds = Int(score)
            return "\(rounds) round\(rounds == 1 ? "" : "s")" + (extra > 0 ? " + \(extra) rep\(extra == 1 ? "" : "s")" : "")
        case .reps: return "\(Format.number(score)) reps"
        case .load: return Units.weight(score, lb: lb)
        case .distance: return "\(Format.number(score)) m"
        case .none: return Format.number(score)
        }
    }

    /// Volume: "850 kg", "1.2 t", or "1,874 lb" when weights show in lb (U11).
    static func kg(_ n: Double) -> String { Units.tonnage(n) }

    /// The lines under "vs last time". Time scores are better when lower; every other score,
    /// volume and a lift's top load when higher. Duration only says longer or shorter, and only
    /// when nothing else has anything to say. `name` and `unit` are an exercise's, by key.
    static func deltaLines(_ c: Celebration, type: ScoreType,
                           name: (String) -> String = { Library.shared.name($0) },
                           unit: (String) -> String = { (Library.shared.exercise($0)?.unit ?? "").replacingOccurrences(of: " per arm", with: "") }) -> [DeltaLine] {
        var out: [DeltaLine] = []
        if let score = c.deltas.score, type != .none {
            if score == 0 {
                out.append(DeltaLine(label: "Score", text: "Same as last time"))
            } else if type == .time {
                out.append(DeltaLine(label: "Score", text: "\(Format.clock(abs(score))) \(score < 0 ? "faster" : "slower")", better: score < 0))
            } else if type == .rounds, let was = c.last?.score {
                out.append(roundsDelta(was + score, was))
            } else {
                out.append(DeltaLine(label: "Score", text: "\(score > 0 ? "+" : "−")\(formatScore(type, (abs(score) * 1000).rounded() / 1000))", better: score > 0))
            }
        }
        if let v = c.deltas.volume {
            out.append(v == 0
                ? DeltaLine(label: "Volume", text: "Same as last time")
                : DeltaLine(label: "Volume", text: "\(v > 0 ? "+" : "−")\(kg(v))", better: v > 0))
        }
        for l in c.lifts {
            let u = unit(l.exerciseKey)
            func load(_ v: Double) -> String { [Units.number(v, unit: Units.loadUnit(u)), Units.unit(u)].filter { !$0.isEmpty }.joined(separator: " ") }
            out.append(l.delta == 0
                ? DeltaLine(label: name(l.exerciseKey), text: "\(load(l.top)) · same")
                : DeltaLine(label: name(l.exerciseKey), text: "\(load(l.top)) · \(l.delta > 0 ? "+" : "−")\(load(abs(l.delta)))", better: l.delta > 0))
        }
        if let e = c.effort {
            let load = e.load.flatMap { now in e.lastLoad.map { " · load \(Format.number(now)) · was \(Format.number($0))" } } ?? ""
            out.append(DeltaLine(label: "Effort", text: "\(Format.number(e.rpe)) / 10\(load)"))
        }
        if out.isEmpty, let d = c.deltas.durationSec, abs(d) >= 30 {
            let a = abs(d)
            let amount = a < 60 ? "\(Int(a.rounded()))s" : "\(Int((a / 60).rounded())) min"
            out.append(DeltaLine(label: "Time", text: "\(amount) \(d > 0 ? "longer" : "shorter")"))
        }
        return out
    }

    /// An AMRAP score is rounds + reps / 1000, so the two are set against each other apart: 7 + 3
    /// on 6 + 15 is "+1 round − 12 reps", never a subtraction of the encoded numbers. A partial round
    /// is always fewer reps than a round, so more rounds is better whatever the reps.
    static func roundsDelta(_ now: Double, _ was: Double) -> DeltaLine {
        func split(_ x: Double) -> (Int, Int) {
            let whole = (x + 1e-9).rounded(.down)
            return (Int(whole), Int(((x - whole) * 1000).rounded()))
        }
        let (r1, p1) = split(now)
        let (r0, p0) = split(was)
        let dr = r1 - r0, dp = p1 - p0
        func part(_ n: Int, _ one: String, _ many: String) -> String { "\(abs(n)) \(abs(n) == 1 ? one : many)" }
        var parts: [String] = []
        if dr != 0 { parts.append("\(dr > 0 ? "+" : "−")\(part(dr, "round", "rounds"))") }
        if dp != 0 { parts.append("\(dr != 0 ? (dp > 0 ? "+ " : "− ") : (dp > 0 ? "+" : "−"))\(part(dp, "rep", "reps"))") }
        if parts.isEmpty { return DeltaLine(label: "Score", text: "Same as last time") }
        return DeltaLine(label: "Score", text: parts.joined(separator: " "), better: dr > 0 || (dr == 0 && dp > 0))
    }

    /// "Workout 42".
    static func ordinalLabel(_ n: Int) -> String { "Workout \(n)" }

    /// "3 weeks running · 2 this week", or just "2 this week" before a streak exists.
    static func streakLabel(_ s: Streak) -> String {
        [s.weeks > 1 ? "\(s.weeks) weeks running" : "", "\(s.thisWeek) this week"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Apple Health's words for the 1–10 workout effort scale.
    static func effortWord(_ rpe: Int) -> String {
        rpe <= 3 ? "Easy" : rpe <= 6 ? "Moderate" : rpe <= 8 ? "Hard" : "All out"
    }
}
