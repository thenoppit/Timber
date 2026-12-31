import SwiftUI
import AppKit
import UserNotifications

// MARK: - §2 Settings
//
// A real window, Stardew/Mole themed, holding the idle watch, the notification
// toggles and the data shortcuts. It is a window rather than a sheet for the
// same reason the Start Growing picker is: the panel is 340pt wide and a sheet
// would inherit its clipping.
//
// The idle watcher is deliberately cheap — one CGEventSource call every 20
// seconds, no run loop observer, no per-event hook. The app runs all day.

/// Persisted preferences. UserDefaults, because these are per-machine chrome
/// and not trackable data: `sessions.json` stays the only record of time.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private enum K {
        static let idleOn      = "timber.idleWatch.enabled"
        static let idleMins   = "timber.idleWatch.minutes"
        static let notifs     = "timber.notifications.enabled"
        static let pauseNudge = "timber.notifications.pauseNudge"
    }

    private let d = UserDefaults.standard

    /// Watch for idle time and offer to rewind a running session.
    @Published var idleWatchEnabled: Bool {
        didSet { d.set(idleWatchEnabled, forKey: K.idleOn) }
    }
    /// How long without keyboard or mouse before the offer appears.
    @Published var idleMinutes: Double {
        didSet { d.set(idleMinutes, forKey: K.idleMins) }
    }
    /// Master switch for every notification the app posts.
    @Published var notificationsEnabled: Bool {
        didSet { d.set(notificationsEnabled, forKey: K.notifs) }
    }
    /// A separate, quieter nudge when a session has been paused a long time.
    @Published var pauseNudge: Bool {
        didSet { d.set(pauseNudge, forKey: K.pauseNudge) }
    }

    private init() {
        idleWatchEnabled = d.object(forKey: K.idleOn) as? Bool ?? true
        let m = d.object(forKey: K.idleMins) as? Double
        idleMinutes = m ?? 10
        notificationsEnabled = d.object(forKey: K.notifs) as? Bool ?? true
        pauseNudge = d.object(forKey: K.pauseNudge) as? Bool ?? false
    }

    /// Where recorded time lives, shown in the page so the user can find it.
    var dataDirURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Timber", isDirectory: true)
    }
}

// MARK: - The idle watcher

/// Watches system idle time and offers to trim a running session back to the
/// moment the user walked away.
///
/// `CGEventSourceSecondsSinceLastEventType` is the system idle API: it answers
/// "how long since any keyboard or mouse event", costs nothing to call, and
/// needs no permissions. Polling it on a 20-second timer is the cheap option —
/// a per-event tap or an NSEvent global monitor would wake the app on every
/// mouse jiggle, which is the opposite of low resource usage.
@MainActor
final class IdleWatcher {
    static let shared = IdleWatcher()

    private var timer: Timer?
    /// The running session this offer belongs to, so one run only asks once.
    private var offeredFor: Date?
    private var lastIdle: Double = 0

    private let centre = UNUserNotificationCenter.current()

    private init() {}

    /// Starts the poll. Called once at launch; safe to call twice.
    func start() {
        guard timer == nil else { return }
        centre.delegate = NotifDelegate.shared
        // §1: register the ask-with-two-buttons category once, at start —
        // without it the request carries no buttons and the ask is a banner
        // with nowhere to answer.
        centre.setNotificationCategories([RewindActions.category])
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        requestPermission()
        let s = SettingsStore.shared
        NSLog("Timber: idle watcher started — enabled=%d, threshold=%.0f min, notifications=%d",
              s.idleWatchEnabled ? 1 : 0, s.idleMinutes, s.notificationsEnabled ? 1 : 0)
    }

    func requestPermission() {
        centre.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            // The failure that hid this bug for two specs: an unsigned app
            // gets didGrant:0 hasError:1 here and every notification after
            // it fails silently. Log it so the next break is visible.
            NSLog("Timber: notification authorization granted=%d error=%@",
                  granted ? 1 : 0, error?.localizedDescription ?? "none")
        }
    }

    /// Seconds since the last keyboard or mouse event.
    ///
    /// Each CGEventSource answers "how long since THIS device type was last
    /// used", so the most recent input is the LATER of the two events and the
    /// idle time is the MINIMUM of the two readings. Summing them (the first
    /// attempt here) double-counts every second both devices were idle, so
    /// the offer fired at half the configured threshold.
    static func idleSeconds(mouse: Double, key: Double) -> Double {
        min(mouse, key)
    }

    static func idleSeconds() -> Double {
        let mouse = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                            eventType: .mouseMoved)
        let key = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                          eventType: .keyDown)
        return idleSeconds(mouse: mouse, key: key)
    }

    private func tick() {
        let s = SettingsStore.shared
        guard s.idleWatchEnabled, s.notificationsEnabled else { return }

        let idle = Self.idleSeconds()
        lastIdle = idle

        guard let store = store else { return }
        // Nothing running: nothing to rewind, and the offer is cleared so the
        // next run asks again from a clean slate.
        guard store.activeStart != nil else { offeredFor = nil; return }

        let threshold = s.idleMinutes * 60
        guard idle >= threshold else {
            // Came back before the threshold: let this run be offered again.
            if idle < threshold / 2 { offeredFor = nil }
            return
        }
        // Already asked about this run — do not nag.
        if let o = offeredFor, o == store.activeStart { return }

        let since = Date().addingTimeInterval(-idle)
        offeredFor = store.activeStart
        NSLog("Timber: idle crossed — %.0fs idle >= %.0fs threshold; posting the offer",
              idle, threshold)
        postOffer(store: store, since: since, idleSeconds: idle)
    }

    /// Set by AppDelegate so the watcher can read the live session without
    /// owning the store.
    weak var store: SessionStore?

    private func postOffer(store: SessionStore, since: Date, idleSeconds idle: Double) {
        let label = store.activeLabel
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let when = f.string(from: since)
        let mins = Int((idle / 60).rounded())

        let body = UNMutableNotificationContent()
        // §1: an ask, not an order. The title says when inactivity started;
        // the body offers the choice; the two buttons carry it out.
        body.title = Self.offerTitle(when)
        body.body = Self.offerBody(since: when, label: label, minutes: mins)
        // §1: the buttons only render when the request names the category.
        body.categoryIdentifier = NotifDelegate.rewindCategory
        body.sound = nil
        var ui = [String: String]()
        // Strings only: a Codable payload would need a decoding type here for
        // no benefit, and the delegate only ever reads two keys.
        ui["kind"] = NotifDelegate.rewindKind
        ui["since"] = ISO8601DateFormatter().string(from: since)
        ui["label"] = label
        body.userInfo = ui

        let req = UNNotificationRequest(identifier: "timber.idle.\(Int(since.timeIntervalSince1970))",
                                        content: body, trigger: nil)
        centre.add(req) { _ in }
    }

    // MARK: §1 The ask's wording — pure so the selftest can pin it.

    /// "Inactive since 14:32"
    static func offerTitle(_ when: String) -> String { "Inactive since \(when)" }

    /// The body of the ask: the choice first, then what has been running.
    static func offerBody(since _: String, label: String, minutes: Int) -> String {
        "Stop the timer there, or keep it running? — \(label) has been running "
            + "\(minutes) min with no input."
    }
}

/// Handles the two actions on the idle notification.
@MainActor
final class NotifDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotifDelegate()
    /// Not actor-isolated: `RewindActions.category` reads it from a nonisolated
    /// static, which Swift 6 would reject.
    nonisolated static let rewindCategory = "TIMBER_REWIND"
    /// The marker in the payload. `UNNotificationContent` has no `category`
    /// property to read back, so the kind travels in `userInfo`.
    static let rewindKind = "rewind"

    private override init() { super.init() }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        guard response.notification.request.content.userInfo["kind"] as? String == Self.rewindKind else {
            completionHandler(); return
        }
        let sinceRaw = response.notification.request.content.userInfo["since"] as? String
        let when = sinceRaw.flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()

        if response.actionIdentifier == RewindActions.rewind, let store = IdleWatcher.shared.store {
            store.rewind(to: when)
        }
        // "Ignore" needs no work: the session stays exactly as recorded.
        completionHandler()
    }

    /// Show the banner even while the panel is closed — the whole point is that
    /// the user is away from the keyboard.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}

/// The two action buttons. Defined here so the identifiers and titles live in
/// one place.
enum RewindActions {
    static let rewind = "TIMBER_REWIND_TIMER"
    static let ignore = "TIMBER_IGNORE"
    /// §1: the two buttons of the ask, named for what they do.
    static let rewindTitle = "Stop at last seen"
    static let ignoreTitle = "Ignore"

    static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: NotifDelegate.rewindCategory,
            actions: [
                UNNotificationAction(identifier: rewind,
                                     title: rewindTitle,
                                     options: [.foreground]),
                UNNotificationAction(identifier: ignore,
                                     title: ignoreTitle,
                                     options: []),
            ],
            intentIdentifiers: [],
            options: []
        )
    }
}