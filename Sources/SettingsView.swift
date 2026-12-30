import SwiftUI
import AppKit

// MARK: - §2 The settings page
//
// Stardew/Mole themed, one column, no tabs: the whole page fits without
// scrolling because the app only has a handful of preferences. Same window
// treatment as the Start Growing picker — a real titled window with a
// transparent title bar, because a borderless window reports
// `canBecomeKey == false` and its text fields could never take a first click.

struct SettingsView: View {
    @EnvironmentObject var store: SessionStore
    // A default so `SettingsView()` is constructible from a plain init and the
    // environmentObject below is a convenience, not a requirement.
    @ObservedObject var settings: SettingsStore = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            idleSection
            Divider().overlay(Theme.stroke.opacity(0.5))
            notificationSection
            Divider().overlay(Theme.stroke.opacity(0.5))
            dataSection
            Divider().overlay(Theme.stroke.opacity(0.5))
            archiveSection
            Divider().overlay(Theme.stroke.opacity(0.5))
            appSection
            Divider().overlay(Theme.stroke.opacity(0.5))
            aboutSection
        }
        .padding(14)
        .frame(width: 340)
        .background(
            LinearGradient(
                colors: [Theme.bgTop, Theme.bgMid, Theme.bgBottom],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "gearshape.2")
                .font(Theme.symbol(15, .bold))
                .foregroundStyle(Theme.amber)
            VStack(alignment: .leading, spacing: 1) {
                Text("Settings")
                    .font(Theme.display(15, .bold))
                    .foregroundStyle(Theme.cream)
                Text("Timber keeps growing while you are away")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }
            Spacer()
        }
    }

    // MARK: Idle watch — the headline feature

    private var idleSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $settings.idleWatchEnabled) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Rewind when idle")
                        .font(Theme.body(12, .semibold))
                        .foregroundStyle(Theme.cream)
                    Text("Offer to trim a running session back to the moment you stopped using the laptop")
                        .font(Theme.body(9))
                        .foregroundStyle(Theme.creamFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .tint(Theme.leaf)

            if settings.idleWatchEnabled {
                HStack(spacing: 8) {
                    Text("After")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.creamDim)
                    Slider(value: $settings.idleMinutes, in: 1...60, step: 1)
                        .tint(Theme.leaf)
                        .frame(width: 150)
                    // The pixel face, regular weight: bold digits at this size
                    // clog their own counters and 2 reads back as 8.
                    Text("\(Int(settings.idleMinutes)) min")
                        .font(Theme.pixelNum(11))
                        .foregroundStyle(Theme.amber)
                        .frame(width: 46, alignment: .trailing)
                }
                .padding(.leading, 2)

                Text("No keyboard or mouse for that long, and a running timer gets a notice with **Rewind timer** and **Ignore**.")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Notifications

    private var notificationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notifications")
                .font(Theme.display(12, .bold))
                .foregroundStyle(Theme.cream)

            Toggle(isOn: $settings.notificationsEnabled) {
                Text("App notifications")
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.cream)
            }
            .toggleStyle(.switch)
            .tint(Theme.leaf)

            Toggle(isOn: $settings.pauseNudge) {
                Text("Nudge when a session is paused")
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.cream)
            }
            .toggleStyle(.switch)
            .tint(Theme.amber)
            .disabled(!settings.notificationsEnabled)

            Text("Off silences everything, the idle offer included.")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
        }
    }

    // MARK: Data

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your data")
                .font(Theme.display(12, .bold))
                .foregroundStyle(Theme.cream)

            // A plain-text path, selectable, so it can be copied or pasted into
            // Finder rather than merely read.
            Text(settings.dataDirURL.path)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.creamFaint)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                smallButton("Show in Finder", symbol: "folder") {
                    NSWorkspace.shared.open(settings.dataDirURL)
                }
                smallButton("Export CSV", symbol: "square.and.arrow.up") {
                    SettingsExport.export(store: store)
                }
                Spacer()
                Text("\(store.sessions.count) sessions")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }
        }
    }

    private func smallButton(_ title: String, symbol: String,
                             _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(Theme.symbol(9))
                Text(title).font(Theme.body(10, .semibold))
            }
            .foregroundStyle(Theme.cream)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.surface.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(Theme.stroke.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Archive (§2)
    //
    // Archived things are hidden, not gone. This view lists them with what was
    // recorded under each, and offers the two ways back: restore it, or forget
    // it for good. Neither touches a recorded session.

    @State private var archiveExpanded: UUID?
    @State private var archiveSectionExpanded: String?

    private var archiveSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "archivebox")
                    .font(Theme.symbol(11))
                    .foregroundStyle(Theme.sky)
                Text("Archive")
                    .font(Theme.display(12, .bold))
                    .foregroundStyle(Theme.cream)
                Spacer()
                Text(archiveCountLabel)
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }

            if store.archivedFolders.isEmpty && store.archivedSectionNames.isEmpty {
                Text("Nothing archived. Right-click a folder or section and choose Archive to hide it from the picker without losing its history.")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(store.archivedFolders) { f in
                        archiveRow(
                            id: f.id,
                            title: f.name,
                            symbol: "folder",
                            expanded: archiveExpanded == f.id,
                            onToggle: {
                                archiveExpanded = archiveExpanded == f.id ? nil : f.id
                            },
                            onRestore: { store.setFolderArchived(f.id, false) },
                            onDelete: { store.permanentlyDeleteFolder(f.id) },
                            sessions: store.sessions(inFolder: f.id)
                        )
                    }
                    ForEach(store.archivedSectionNames, id: \.self) { label in
                        archiveRow(
                            id: label,
                            title: label,
                            symbol: "leaf",
                            expanded: archiveSectionExpanded == label,
                            onToggle: {
                                archiveSectionExpanded = archiveSectionExpanded == label ? nil : label
                            },
                            onRestore: { store.setSectionArchived(label, false) },
                            onDelete: { store.permanentlyDeleteSection(label) },
                            sessions: store.sessions(forSection: label)
                        )
                    }
                }
            }
        }
    }

    private var archiveCountLabel: String {
        let f = store.archivedFolders.count
        let s = store.archivedSectionNames.count
        if f == 0 && s == 0 { return "empty" }
        var parts: [String] = []
        if f > 0 { parts.append("\(f) folder\(f == 1 ? "" : "s")") }
        if s > 0 { parts.append("\(s) section\(s == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }

    private func archiveRow<ID: Hashable>(id: ID, title: String, symbol: String,
                            expanded: Bool, onToggle: @escaping () -> Void,
                            onRestore: @escaping () -> Void,
                            onDelete: @escaping () -> Void,
                            sessions: [FocusSession]) -> some View {
        let total = sessions.reduce(0) { $0 + $1.durationSec }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Button(action: onToggle) {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(Theme.symbol(8))
                            .foregroundStyle(Theme.creamFaint)
                        Image(systemName: symbol)
                            .font(Theme.symbol(9))
                            .foregroundStyle(Theme.sky)
                        Text(title)
                            .font(Theme.body(10))
                            .foregroundStyle(Theme.cream)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(SettingsExport.hms(total))
                            .font(Theme.pixelNum(9))
                            .foregroundStyle(Theme.creamFaint)
                        Text("· \(sessions.count)")
                            .font(Theme.body(9))
                            .foregroundStyle(Theme.creamFaint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onRestore) {
                    Text("Restore").font(Theme.body(9, .bold)).foregroundStyle(Theme.leaf)
                }
                .buttonStyle(.plain)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(Theme.symbol(9))
                        .foregroundStyle(Theme.berry)
                }
                .buttonStyle(.plain)
                .help("Delete for good — recorded sessions stay in history")
            }

            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    if sessions.isEmpty {
                        Text("Nothing recorded under this yet.")
                            .font(Theme.body(9))
                            .foregroundStyle(Theme.creamFaint)
                    } else {
                        ForEach(sessions.prefix(6)) { s in
                            HStack(spacing: 5) {
                                Text(s.label)
                                    .font(Theme.body(9))
                                    .foregroundStyle(Theme.creamDim)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(SettingsView.stamp(s.start))
                                    .font(Theme.pixelNum(9))
                                    .foregroundStyle(Theme.creamFaint)
                                Text(SettingsExport.hms(s.durationSec))
                                    .font(Theme.pixelNum(9))
                                    .foregroundStyle(Theme.creamFaint)
                            }
                        }
                        if sessions.count > 6 {
                            Text("+\(sessions.count - 6) more in History")
                                .font(Theme.body(8))
                                .foregroundStyle(Theme.creamFaint)
                        }
                    }
                }
                .padding(.leading, 14)
                .padding(.top, 1)
            }
        }
        .padding(.vertical, 2)
    }

    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: d)
    }

    // MARK: Quit and uninstall (§3)

    @State private var quitNote: String?

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App")
                .font(Theme.display(12, .bold))
                .foregroundStyle(Theme.cream)

            HStack(spacing: 6) {
                smallButton("Quit", symbol: "power") { requestQuit() }
                smallButton("Uninstall…", symbol: "trash") {
                    AppControl.confirmAndUninstall(store: store)
                }
                Spacer()
            }

            if let quitNote {
                Text(quitNote)
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Quit unloads the launch agent for this session, so Timber stays closed instead of being restarted by launchd. Uninstall removes the .app, the login entry and its preferences — the source tree stays.")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A running timer is warned about rather than silently stopped. Both
    /// answers are offered; "Stop and quit" records the time first, because the
    /// time was spent and throwing it away would be the worst kind of
    /// surprising.
    private func requestQuit() {
        guard AppControl.timerRunning else {
            quitNote = AppControl.quit(stopRunningTimer: true) ?? "Timber quit."
            return
        }
        let started = SessionStore.shared.activeStart ?? Date()
        let alert = NSAlert()
        alert.messageText = "A timer is running"
        alert.informativeText =
            "\(store.activeLabel) has been growing since \(SettingsView.stamp(started)). "
            + "Quitting stops it and records the time, so the session and the day's tree growth are kept."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Stop and quit")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            quitNote = AppControl.quit(stopRunningTimer: true)
        }
    }

    // MARK: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Growth milestones")
                .font(Theme.display(12, .bold))
                .foregroundStyle(Theme.cream)
            Text(TreeLadder.milestoneLine)
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
                .fixedSize(horizontal: false, vertical: true)
            Text("Recorded time lives in \(settings.dataDirURL.lastPathComponent)/ beside your other app data. Nothing leaves this machine.")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - CSV export, shared with the settings page

enum SettingsExport {
    /// "2h 05m" — the same shape the rest of the app uses for a duration.
    static func hms(_ sec: Int) -> String {
        let h = sec / 3600, m = (sec % 3600) / 60
        return h > 0 ? "\(h)h \(String(format: "%2d", m))m" : "\(m)m"
    }

    /// Same columns as the Reports lens, so a file exported from either place
    /// looks the same.
    static func export(store: SessionStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "timber-sessions.csv"
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            var rows = ["start,end,label,folder,minutes,billable,stage,notes"]
            let f = ISO8601DateFormatter()
            for s in store.sessions.sorted(by: { $0.start < $1.start }) {
                let folder = store.folderName(for: s.label) ?? ""
                let mins = String(format: "%.2f", Double(s.durationSec) / 60)
                let note = s.notes.replacingOccurrences(of: "\"", with: "\"\"")
                rows.append("\"\(f.string(from: s.start))\",\"\(f.string(from: s.end))\",\"\(s.label.replacingOccurrences(of: "\"", with: "\"\""))\",\"\(folder.replacingOccurrences(of: "\"", with: "\"\""))\",\(mins),\(s.billable),\(s.stage),\"\(note)\"")
            }
            try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - The window

enum SettingsWindow {
    /// Held so the window outlives `present`; `isReleasedWhenClosed = false`
    /// plus this static is the whole lifetime.
    private static var window: NSWindow?

    @MainActor static func present(store: SessionStore) {
        if let w = window, w.isVisible {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = SettingsView()
            .environmentObject(store)
            .environmentObject(SettingsStore.shared)
        let hosting = NSHostingView(rootView: view)

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Timber settings"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(red: 0.106, green: 0.094, blue: 0.086, alpha: 1)
        w.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        w.setContentSize(hosting.fittingSize)
        w.center()
        w.level = .floating
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}