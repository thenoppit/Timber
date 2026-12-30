//
//  AppControl.swift
//  Timber
//
//  Quitting and uninstalling — the two exits, and the only ways Timber ever
//  goes away.
//
//  Both have to work around the same fact: the LaunchAgent has KeepAlive, so a
//  plain NSApp.terminate() is undone within ThrottleInterval (10s). launchd
//  sees the process exit and starts it again. So "quit" here means bootout
//  first, then terminate — the agent is unloaded for this session, the app
//  goes away, and nothing resurrects it.
//
//  That is also what makes Uninstall possible: once the agent is out, removing
//  the bundle leaves nothing behind to relaunch it.
//

import AppKit

enum AppControl {

    // MARK: Paths

    static var agentLabel: String { "com.theolocke.timber" }

    static var agentPlist: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    /// The bundle this process is running from. Timber runs IN PLACE from its
    /// source folder, so this is the only .app to remove — never a copy in
    /// ~/Applications.
    static var appBundle: URL { Bundle.main.bundleURL }

    // MARK: Quit

    /// True when a timer is running and would be lost by quitting.
    @MainActor static var timerRunning: Bool { SessionStore.shared.isRunning }

    /// Quit cleanly. Returns what happened to a running timer, so the caller
    /// can tell the user — a quit that silently ate twenty minutes of tracked
    /// time would be the worst kind of surprising.
    @MainActor @discardableResult
    static func quit(stopRunningTimer: Bool) -> String? {
        let store = SessionStore.shared
        var note: String?
        if store.isRunning {
            let label = store.activeLabel
            let mins = Int(store.elapsed / 60)
            if stopRunningTimer {
                // Record it rather than throw it away: the time was spent, and
                // stop() writes the session and its tree growth.
                store.stop()
                note = "Stopped \"\(label)\" and recorded \(mins) min before quitting."
            } else {
                note = "Left \"\(label)\" running — \(mins) min will be recorded when you restart."
            }
        }
        unloadAgent()
        NSApp.terminate(nil)
        return note
    }

    // MARK: Uninstall

    enum DataChoice { case keep, delete }

    struct RemovalReport {
        var removed: [String] = []
        var kept: [String] = []
        var failed: [String] = []
    }

    /// Ask, then remove. Three buttons because the destructive choice and the
    /// data choice are one decision, not two dialogs.
    @MainActor
    static func confirmAndUninstall(store: SessionStore) {
        let alert = NSAlert()
        alert.messageText = "Uninstall Timber?"
        alert.informativeText = """
        This removes the app bundle and its launch-at-login entry, and quits \
        Timber. Your recorded sessions live in \(store.dataDir.path) — choose \
        whether they stay.

        The source tree in ~/Developer/Timber is not touched; only the built \
        .app, the LaunchAgent and (optionally) the data folder are removed.
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Uninstall — keep my data")
        alert.addButton(withTitle: "Uninstall — delete my data")
        alert.addButton(withTitle: "Cancel")

        let answer = alert.runModal()
        guard answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn else { return }
        let choice: DataChoice = answer == .alertFirstButtonReturn ? .keep : .delete

        let report = uninstall(data: choice, store: store)
        summarise(report)
    }

    /// The removal itself, in the one order that cannot strand anything:
    /// unload the agent (so launchd stops restarting us), delete the plist,
    /// optionally delete the data, then delete the bundle.
    @MainActor static func uninstall(data: DataChoice, store: SessionStore) -> RemovalReport {
        var r = RemovalReport()
        let fm = FileManager.default

        unloadAgent()
        r.removed.append(agentPlist.path)
        try? fm.removeItem(at: agentPlist)

        switch data {
        case .keep:
            r.kept.append(store.dataDir.path)
        case .delete:
            if (try? fm.attributesOfItem(atPath: store.dataDir.path)) != nil {
                try? fm.removeItem(at: store.dataDir)
                r.removed.append(store.dataDir.path)
            }
        }

        // The running bundle. Unlinking a mapped executable is fine on macOS:
        // the process keeps its pages until it exits.
        let bundle = appBundle
        if (try? fm.attributesOfItem(atPath: bundle.path)) != nil {
            try? fm.removeItem(at: bundle)
            r.removed.append(bundle.path)
        }

        // Preferences are ours and nothing else reads them.
        for key in preferenceKeys { UserDefaults.standard.removeObject(forKey: key) }
        removePreferencePlist()

        // Anything still present that we meant to remove is a failure, not a
        // silence — the report says so rather than claiming success.
        for path in r.removed where fm.fileExists(atPath: path) {
            r.failed.append(path)
            r.removed.removeAll { $0 == path }
        }
        return r
    }

    /// Tell the user what went away. Shown before the app exits, because after
    /// it exits there is nobody to show it.
    @MainActor
    static func summarise(_ r: RemovalReport) {
        let alert = NSAlert()
        alert.messageText = r.failed.isEmpty ? "Timber uninstalled" : "Timber uninstalled (with warnings)"
        var body = ""
        if !r.removed.isEmpty {
            body += "Removed:\n" + r.removed.map { "  • \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !r.kept.isEmpty {
            body += "Kept:\n" + r.kept.map { "  • \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !r.failed.isEmpty {
            body += "Could not remove:\n" + r.failed.map { "  • \($0)" }.joined(separator: "\n") + "\n\n"
        }
        body += "To reinstall: cd ~/Developer/Timber && ./build.sh && ./install.sh"
        alert.informativeText = body
        alert.alertStyle = r.failed.isEmpty ? .informational : .warning
        alert.addButton(withTitle: "Done")
        alert.runModal()
        NSApp.terminate(nil)
    }

    // MARK: launchd

    /// Unload this session's copy of the agent. Only the label we created —
    /// that directory also holds the user's own agents.
    static func unloadAgent() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["bootout", "gui/\(getuid())", agentPlist.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        // A missing agent is not an error: bootout reports it and we carry on.
        try? task.run()
        task.waitUntilExit()
    }
    // MARK: Preferences

    /// Every UserDefaults key Timber writes. UserDefaults has no enumeration
    /// API, so the list is explicit — and it is closed, because every key in
    /// the app is written from one place.
    static let preferenceKeys = [
        "timber.idleWatch.enabled",
        "timber.idleWatch.minutes",
        "timber.notifications.enabled",
        "timber.notifications.pauseNudge",
    ]

    /// The domain plist behind those keys, removed outright so a key added
    /// later cannot survive an uninstall.
    static func removePreferencePlist() {
        let id = Bundle.main.bundleIdentifier ?? agentLabel
        let home = FileManager.default.homeDirectoryForCurrentUser
        let plist = home.appendingPathComponent("Library/Preferences/\(id).plist")
        try? FileManager.default.removeItem(at: plist)
    }
}
