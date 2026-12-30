// §3c: achievements — milestones derived from the session log, never
// stored state. The log IS the save file: nothing to sync, nothing to
// corrupt, and a fresh install simply has not earned anything yet.
import Foundation

struct AchievementStats {
    var sessions = 0
    var seconds = 0
    var weekTrees = 0
    var longestSessionSec = 0
    var streakDays = 0
}

struct Achievement: Identifiable {
    let id: String
    let name: String
    let hint: String
    let check: (AchievementStats) -> Bool
}

enum AchievementBook {
    /// Eight milestones, Stardew-shaped: a sprout, a thumb, roots, a full
    /// forest, a long day, a grove, old growth, a century. Thresholds are
    /// round on purpose — a milestone you can halve in your head is one you
    /// can plan toward.
    static let all: [Achievement] = [
        Achievement(id: "first-sprout", name: "First Sprout",
                    hint: "Log your first focus session",
                    check: { $0.sessions >= 1 }),
        Achievement(id: "green-thumb", name: "Green Thumb",
                    hint: "Log 10 sessions",
                    check: { $0.sessions >= 10 }),
        Achievement(id: "deep-roots", name: "Deep Roots",
                    hint: "Focus for 10 hours",
                    check: { $0.seconds >= 10 * 3600 }),
        Achievement(id: "full-forest", name: "Full Forest",
                    hint: "Grow a tree on 7 days in one week",
                    check: { $0.weekTrees >= 7 }),
        Achievement(id: "long-day", name: "Long Day",
                    hint: "One session over 3 hours",
                    check: { $0.longestSessionSec >= 3 * 3600 }),
        Achievement(id: "grove-keeper", name: "Grove Keeper",
                    hint: "Log 50 sessions",
                    check: { $0.sessions >= 50 }),
        Achievement(id: "old-growth", name: "Old Growth",
                    hint: "Focus for 50 hours",
                    check: { $0.seconds >= 50 * 3600 }),
        Achievement(id: "century", name: "Century",
                    hint: "Log 100 sessions",
                    check: { $0.sessions >= 100 }),
    ]

    static func unlockedIDs(_ stats: AchievementStats) -> Set<String> {
        Set(all.filter { $0.check(stats) }.map(\.id))
    }

    /// Derive the stats from the log — pure reads, no writes.
    @MainActor
    static func stats(from store: SessionStore) -> AchievementStats {
        var s = AchievementStats()
        s.sessions = store.sessions.count
        for f in store.sessions {
            s.seconds += f.durationSec
            s.longestSessionSec = max(s.longestSessionSec, f.durationSec)
        }
        for i in 0..<7 {
            if store.dayTree(i) != nil { s.weekTrees += 1 }
        }
        s.streakDays = streakDays(from: store.sessions)
        return s
    }

    /// Consecutive days ending today — or yesterday, when today is still
    /// empty — with at least one session. The farmer's streak, not a
    /// calendar one: an empty today neither breaks nor extends it.
    static func streakDays(from sessions: [FocusSession]) -> Int {
        let cal = Calendar.current
        let days = Set(sessions.map { cal.startOfDay(for: $0.start) })
        guard !days.isEmpty else { return 0 }
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) {
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        }
        var streak = 0
        while days.contains(day) {
            streak += 1
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return streak
    }
}
