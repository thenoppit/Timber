import SwiftUI
import AppKit

// MARK: - Start Growing
//
// §4. "Start growing" used to be greyed out until you typed a NEW category
// name, so the button did nothing in the common case — starting one of the
// sections you already track. It is now always live, and it opens this window:
// every section you can track, grouped by the folder it lives in, and picking
// one starts the timer and closes the window.
//
// It is a real NSWindow rather than a sheet on the menu-bar panel because the
// panel is 340pt wide and anchored under the status item; a picker that lists
// every folder needs room, and a sheet would inherit the panel's clipping.
//
// The window is `.titled` with the title bar made transparent and hidden
// rather than borderless. That is deliberate: a borderless NSWindow reports
// `canBecomeKey == false`, so it could never take the search field's first
// click. Full-size content plus a hidden title bar keeps the themed look and
// still lets the window become key.

/// The picker's content. Pure SwiftUI so it can be rendered headlessly by the
/// selftest harness the same way every other view in this app is.
struct StartPickerView: View {
    let store: SessionStore
    /// Called with the section's name. The window closes itself around this.
    let onPick: (String) -> Void

    @State private var query: String = ""
    @State private var collapsed: Set<UUID> = []

    /// This week's recorded minutes per section, read off the same day
    /// grouping the history uses, so the picker and the history can never
    /// disagree about what a section has done this week.
    private var weekMinutes: [String: Double] {
        var out: [String: Double] = [:]
        for day in store.dayLogs(inWeek: 0) {
            for sess in day.sessions {
                out[sess.label, default: 0] += Double(sess.durationSec) / 60
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            field
            list
            footer
        }
        .padding(14)
        .frame(width: 330)
        .background(Theme.panelGradient)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 8) {
            SpriteView(image: TreeSpecies.oak.image(stage: 1, scale: 2))
                .frame(width: 20, height: 24, alignment: .bottom)
            VStack(alignment: .leading, spacing: 1) {
                Text("What are we growing?")
                    .font(Theme.display(13, .semibold))
                    .foregroundStyle(Theme.cream)
                Text("Pick a section to start tracking")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }
            Spacer()
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(Theme.symbol(10, .semibold))
                .foregroundStyle(Theme.creamFaint)
            TextField("Filter sections…", text: $query)
                .textFieldStyle(.plain)
                .font(Theme.body(11))
                .foregroundStyle(Theme.cream)
            if !query.isEmpty {
                Button(action: { query = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.symbol(10, .semibold))
                        .foregroundStyle(Theme.creamFaint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.surface.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    @ViewBuilder
    private var list: some View {
        let groups = Self.rows(store: store, query: query)

        if groups.isEmpty {
            emptyNote
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(groups, id: \.name) { g in
                        if let fid = g.id,
                           let folder = store.orderedFolders.first(where: { $0.id == fid }) {
                            folderBlock(folder, g.labels)
                        } else {
                            unfiledBlock(g.labels)
                        }
                    }
                }
            }
            .frame(minHeight: 140, maxHeight: 300)
            .scrollIndicators(.visible)
        }
    }

    /// The rows the picker would draw. The grouping itself lives in
    /// `PickerPlan` so the selftest can assert it without a window.
    static func rows(store: SessionStore, query: String) -> [PickerPlan.Group] {
        PickerPlan.groups(store: store, query: query)
    }

    private func folderBlock(_ folder: Folder, _ labels: [String]) -> some View {
        let isCollapsed = collapsed.contains(folder.id)
        return VStack(alignment: .leading, spacing: 2) {
            SectionHeader(
                title: folder.name,
                count: labels.count,
                expanded: !isCollapsed,
                toggle: { if collapsed.contains(folder.id) { collapsed.remove(folder.id) }
                          else { collapsed.insert(folder.id) } },
                accent: Theme.sky,
                countNoun: "sections"
            )
            if !isCollapsed {
                ForEach(labels, id: \.self) { row($0) }
            }
        }
    }

    private func unfiledBlock(_ labels: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SessionStore.unfiledName)
                .font(Theme.display(11, .semibold))
                .foregroundStyle(Theme.creamDim)
                .padding(.top, 2)
            ForEach(labels, id: \.self) { row($0) }
        }
    }

    /// One trackable section. The whole row is the button — a menu-bar app's
    /// picker should be one click, not a click plus a menu item.
    private func row(_ label: String) -> some View {
        let minutes = weekMinutes[label] ?? 0
        let species = TreeSpecies.autoFor(label: label)
        let stage = Growth.stage(forMinutes: minutes)
        return Button(action: { onPick(label) }) {
            HStack(spacing: 7) {
                SpriteView(image: species.image(stage: stage, scale: 1))
                    .frame(width: 14, height: 17, alignment: .bottom)
                Text(label)
                    .font(Theme.body(11, .medium))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if minutes > 0 {
                    // A duration, not a clock time: "5h 20m" reads as how much
                    // this section has had this week, "5:20:00" reads as 20
                    // past five.
                    Text(HistoryView.duration(Int(minutes * 60)))
                        .font(Theme.pixelNum(10))
                        .foregroundStyle(Theme.creamFaint)
                }
                if let rate = store.rate(for: label), rate > 0 {
                    Text(String(format: "%.0f/h", rate))
                        .font(Theme.body(9, .semibold))
                        .foregroundStyle(Theme.amber)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
    }

    private var emptyNote: some View {
        VStack(spacing: 6) {
            Text(query.isEmpty
                 ? "No sections yet. Type one in the menu to plant it."
                 : "Nothing matches “\(query)”.")
                .font(Theme.body(10))
                .foregroundStyle(Theme.creamDim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 110)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Text("Esc to close")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
            Spacer()
        }
    }

}

/// Hover-lit row. `.plain` alone gives no feedback at all, and the default
/// button chrome is blue — neither suits the panel.
///
/// §3a: this hovered before the rest of the app did, but statically — the
/// wash simply appeared. It now runs the same treatment as `HoverRow`: the
/// flip is animated on `Motion.hover`, the lit opacity matches, and the row
/// leans two points toward the pointer. Same feel everywhere, and the press
/// state still wins because it is written on top.
private struct PickerRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Theme.surfaceHi.opacity(configuration.isPressed ? 0.9 : (hovering ? 0.9 : 0)),
                in: RoundedRectangle(cornerRadius: Theme.radiusChip)
            )
            .offset(x: hovering && !configuration.isPressed ? 2 : 0)
            .shadow(color: .black.opacity(hovering && !configuration.isPressed ? 0.3 : 0),
                    radius: 3, y: 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                withAnimation(Motion.hover) { hovering = inside }
            }
    }
}

// MARK: - Window host

@MainActor
enum StartPickerWindow {
    /// Held so the window is not deallocated the moment `present` returns;
    /// `isReleasedWhenClosed = false` plus this static is the whole lifetime.
    private static var window: NSWindow?

    static func present(store: SessionStore, billable: Bool) {
        if let w = window, w.isVisible {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = StartPickerView(store: store) { label in
            // The closure SwiftUI hands back is not actor-isolated, but it
            // only ever runs from a button on the main thread.
            MainActor.assumeIsolated { pick(label, store: store, billable: billable) }
        }
        let hosting = NSHostingView(rootView: view)

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 330, height: 380),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(red: 0.106, green: 0.094, blue: 0.086, alpha: 1)
        w.contentView = hosting
        // Measured after the content is attached: the view's width is fixed,
        // so only its height is unknown until layout runs.
        hosting.layoutSubtreeIfNeeded()
        w.setContentSize(hosting.fittingSize)
        w.center()
        // Above the menu-bar panel, which is itself floating.
        w.level = .floating
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    /// Picking a section starts its timer and puts the window away. Separate
    /// so the main-actor isolation is stated once, not at the call site.
    private static func pick(_ label: String, store: SessionStore, billable: Bool) {
        store.start(label: label, billable: billable)
        WeeklySummaryScheduler.rearm(from: store)   // §3c: the week grew a run
        window?.orderOut(nil)
    }
}