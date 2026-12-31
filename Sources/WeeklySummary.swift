// §3c: the weekly summary — a notification the forest sends itself. One
// calendar trigger, re-armed after every start and stop, so Sunday evening
// the numbers are never more than a session stale. The content builder is
// pure and lives at the top of the file so the selftest can pin the
// strings; the scheduler is the only thing that touches the notification
// centre.
import Foundation
import UserNotifications

enum WeeklySummary {
    static let identifier = "timber.weekly"

    /// Sunday 18:00. The forest's week runs Monday 00:00 to Sunday midnight
    /// (SessionStore.weekStart), so the evening of the seventh day is the
    /// last quiet moment of it — early enough to still be this week.
    static let weekday = 1, hour = 18, minute = 0

    /// "2h 30m" / "48m" / "1h" — how the rundown itself says a duration.
    static func hoursText(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        if h == 0 { return "\(m)m" }
        if m == 0 { return "\(h)h" }
        return "\(h)h \(m)m"
    }

    static func bodyText(seconds: Int, sessions: Int, trees: Int) -> String {
        var parts = ["\(hoursText(seconds)) focused"]
        parts.append(sessions == 1 ? "1 session" : "\(sessions) sessions")
        if trees > 0 {
            parts.append(trees == 1 ? "1 tree grew" : "\(trees) trees grew")
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
enum WeeklySummaryScheduler {
    /// Re-arm the Sunday-evening summary from the store's live numbers:
    /// recorded seconds plus the running session, days that grew a tree,
    /// and the week's session tally. Removing first keeps exactly one
    /// pending request; the trigger repeats, so the system fires it whether
    /// or not the app is running.
    static func rearm(from store: SessionStore) {
        let centre = UNUserNotificationCenter.current()
        centre.removePendingNotificationRequests(withIdentifiers: [WeeklySummary.identifier])

        var seconds = 0, sessions = 0, trees = 0
        for i in 0..<7 {
            seconds += store.daySec(store.dayStart(i))
            sessions += store.dayBucket(i).count
            if store.dayTree(i) != nil { trees += 1 }
        }

        let content = UNMutableNotificationContent()
        content.title = "Your week in the forest"
        content.body = WeeklySummary.bodyText(seconds: seconds,
                                              sessions: sessions, trees: trees)
        var comps = DateComponents()
        comps.weekday = WeeklySummary.weekday
        comps.hour = WeeklySummary.hour
        comps.minute = WeeklySummary.minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        let request = UNNotificationRequest(identifier: WeeklySummary.identifier,
                                            content: content, trigger: trigger)
        centre.add(request) { error in
            if let error {
                NSLog("Timber: weekly summary FAILED to add — %@", error.localizedDescription)
            }
        }
    }
}
