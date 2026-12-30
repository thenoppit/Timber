//  ExportPicker.swift
//  Timber
//
//  §2 — the CSV export picker.
//
//  The old export dumped every session to a file with one click. This is
//  the same file, but chosen: a time range (this week, December 2026,
//  2026), a tickable list of the sections that carry time in that range
//  with their totals, and the row count and total time before anything is
//  written. The default landing spot is the Desktop, and the file is named
//  for its range: timber-export-2026-12-21_to_2026-12-27.csv.
//
//  The plan maths is pure and pinnable, like PickerPlan; the view speaks
//  the same Theme vocabulary as the rest of the app.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - The plan (pure)

@MainActor
enum ExportPlan {
    /// The ranges the picker offers. The week runs Monday to Monday and the
    /// month and year are calendar periods — the same maths the weekly
    /// forest uses, so "this week" here means the week the forest means.
    enum RangeKind: String, CaseIterable, Identifiable {
        case week = "Week"
        case month = "Month"
        case year = "Year"
        var id: String { rawValue }
    }

    /// One tickable section row: a section's totals for the chosen range.
    struct Row: Identifiable {
        let id: String          // a section's identity IS its name
        let label: String
        let folder: String?     // nil = Unfiled
        let minutes: Int
        let sessions: Int
        let seconds: Int
    }

    /// [from, to) bounds for a range kind, `offset` periods from the
    /// anchor's own period. offset 0 is the current week/month/year.
    static func bounds(kind: RangeKind, anchor: Date, offset: Int,
                       calendar: Calendar = .current) -> (from: Date, to: Date) {
        var cal = calendar
        if kind == .week { cal.firstWeekday = 2 }   // Monday, like the forest
        let from: Date
        switch kind {
        case .week:
            let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: anchor)
            from = cal.date(from: c) ?? cal.startOfDay(for: anchor)
        case .month:
            let c = cal.dateComponents([.year, .month], from: anchor)
            from = cal.date(from: c) ?? cal.startOfDay(for: anchor)
        case .year:
            let c = cal.dateComponents([.year], from: anchor)
            from = cal.date(from: c) ?? cal.startOfDay(for: anchor)
        }
        let unit: Calendar.Component = kind == .week ? .weekOfYear
            : kind == .month ? .month : .year
        let start = cal.date(byAdding: unit, value: offset, to: from) ?? from
        let end = cal.date(byAdding: unit, value: 1, to: start) ?? start
        return (start, end)
    }

    /// The picker's headline: "This week", "December 2026", "2026" — the
    /// spec's own examples. Stepped back, a week reads "Week of 14 Dec".
    static func title(kind: RangeKind, anchor: Date, offset: Int,
                      calendar: Calendar = .current) -> String {
        let b = bounds(kind: kind, anchor: anchor, offset: offset, calendar: calendar)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")   // same title on any machine
        switch kind {
        case .week:
            if offset == 0 { return "This week" }
            f.dateFormat = "d MMM"
            return "Week of \(f.string(from: b.from))"
        case .month:
            f.dateFormat = "MMMM yyyy"
            return f.string(from: b.from)
        case .year:
            f.dateFormat = "yyyy"
            return f.string(from: b.from)
        }
    }

    /// timber-export-2026-12-21_to_2026-12-27.csv — first day of the range
    /// through its LAST day (the bounds are exclusive at the far end).
    static func fileName(from: Date, to: Date,
                         calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let last = calendar.date(byAdding: .day, value: -1, to: to) ?? to
        return "timber-export-\(f.string(from: from))_to_\(f.string(from: last)).csv"
    }

    /// Where the picker points by default: the Desktop, with a home-folder
    /// fallback in case the directory lookup ever comes up empty.
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
    }

    /// One row per section carrying time inside the range — filed sections
    /// in folder order, Unfiled last, the same shape the picker uses.
    static func rows(store: SessionStore, from: Date, to: Date) -> [Row] {
        func row(_ label: String, _ folder: String?) -> Row? {
            let hits = store.sessions.filter {
                $0.label == label && $0.start >= from && $0.start < to
            }
            guard !hits.isEmpty else { return nil }
            let sec = hits.reduce(0) { $0 + $1.durationSec }
            return Row(id: label, label: label, folder: folder,
                       minutes: sec / 60, sessions: hits.count, seconds: sec)
        }
        var out: [Row] = []
        for f in store.orderedFolders {
            for label in store.labels(in: f.id) {
                if let r = row(label, f.name) { out.append(r) }
            }
        }
        for label in store.unfiledLabels {
            if let r = row(label, nil) { out.append(r) }
        }
        return out
    }

    /// Exactly the sessions the picker will write — chosen sections inside
    /// the range. The preview counts these, so the preview is the file.
    static func filteredSessions(store: SessionStore, from: Date, to: Date,
                                 labels: Set<String>) -> [FocusSession] {
        store.sessions
            .filter { $0.start >= from && $0.start < to && labels.contains($0.label) }
            .sorted { $0.start < $1.start }
    }
}

// MARK: - The picker

struct ExportPickerView: View {
    @ObservedObject var store: SessionStore

    @State private var kind: ExportPlan.RangeKind = .week
    @State private var offset = 0                 // 0 = current period; back only
    @State private var selected = Set<String>()

    private var bounds: (from: Date, to: Date) {
        ExportPlan.bounds(kind: kind, anchor: Date(), offset: offset)
    }
    private var rows: [ExportPlan.Row] {
        ExportPlan.rows(store: store, from: bounds.from, to: bounds.to)
    }
    private var chosen: [FocusSession] {
        ExportPlan.filteredSessions(store: store, from: bounds.from, to: bounds.to,
                                    labels: selected)
    }

    var body: some View {
        let r = bounds
        let all = rows
        let pick = chosen
        let totalSec = pick.reduce(0) { $0 + $1.durationSec }

        VStack(alignment: .leading, spacing: 8) {
            Text("EXPORT CSV")
                .font(Theme.body(9, .bold))
                .foregroundStyle(Theme.creamFaint)

            // The range: step back through past weeks, months, years.
            HStack(spacing: 6) {
                Button { offset -= 1 } label: {
                    Image(systemName: "chevron.left")
                        .font(Theme.symbol(10, .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.creamDim)
                Text(ExportPlan.title(kind: kind, anchor: Date(), offset: offset))
                    .font(Theme.pixelNum(13))
                    .foregroundStyle(Theme.cream)
                    .frame(minWidth: 118, alignment: .leading)
                Button { if offset < 0 { offset += 1 } } label: {
                    Image(systemName: "chevron.right")
                        .font(Theme.symbol(10, .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(offset < 0 ? Theme.creamDim : Theme.creamFaint)
                .disabled(offset >= 0)
                Spacer()
                Picker("", selection: $kind) {
                    ForEach(ExportPlan.RangeKind.allCases) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .controlSize(.small)
            }

            // The sections carrying time in the range, tickable.
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(all) { row in
                        Toggle(isOn: Binding(
                            get: { selected.contains(row.label) },
                            set: { on in
                                if on { selected.insert(row.label) }
                                else { selected.remove(row.label) }
                            })) {
                            HStack(spacing: 5) {
                                Text(row.label)
                                    .font(Theme.body(11))
                                    .foregroundStyle(Theme.cream)
                                if let folder = row.folder {
                                    Text("· \(folder)")
                                        .font(Theme.body(9))
                                        .foregroundStyle(Theme.creamFaint)
                                }
                                Spacer()
                                Text(WeeklySummary.hoursText(row.seconds))
                                    .font(Theme.pixelNum(10))
                                    .foregroundStyle(Theme.amber)
                                Text("\(row.sessions)×")
                                    .font(Theme.body(9))
                                    .foregroundStyle(Theme.creamFaint)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .frame(maxHeight: 168)

            Divider().overlay(Theme.stroke.opacity(0.6))

            // The preview: what the file will hold, before anything is written.
            Text("\(selected.count) of \(all.count) sections · \(pick.count) sessions · \(WeeklySummary.hoursText(totalSec))")
                .font(Theme.body(10))
                .foregroundStyle(Theme.creamDim)
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.doc")
                    .font(Theme.symbol(9))
                    .foregroundStyle(Theme.creamFaint)
                Text(ExportPlan.fileName(from: r.from, to: r.to))
                    .font(Theme.body(9, .medium))
                    .foregroundStyle(Theme.creamFaint)
                Spacer()
                Text("Desktop")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }

            HStack {
                Spacer()
                Button("Cancel") { ExportPickerWindow.close() }
                    .buttonStyle(.plain)
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.creamDim)
                Button("Export") { export(pick) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.leafDeep)
                    .controlSize(.small)
                    .font(Theme.body(11, .semibold))
                    .disabled(pick.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(LinearGradient(colors: [Theme.bgTop, Theme.bgBottom],
                                   startPoint: .top, endPoint: .bottom))
        .onAppear { refresh() }
        .onChange(of: kind) { _ in offset = 0; refresh() }
        .onChange(of: offset) { _ in refresh() }
    }

    /// Re-tick every section when the range changes — the selection is
    /// "everything carrying time in this range", refreshed, never stale.
    private func refresh() {
        let b = ExportPlan.bounds(kind: kind, anchor: Date(), offset: offset)
        selected = Set(ExportPlan.rows(store: store, from: b.from, to: b.to)
            .map(\.label))
    }

    private func export(_ sessions: [FocusSession]) {
        let r = bounds
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = ExportPlan.fileName(from: r.from, to: r.to)
        panel.directoryURL = ExportPlan.defaultDirectory
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            store.writeCSV(to: url, rows: sessions)
        }
    }
}

// MARK: - The window

/// §2: held so the window outlives `present` — the same lifetime trick as
/// the tree detail window. One window, re-pointed at whichever export was
/// last asked for; a fresh view resets the picker's state each time.
@MainActor
enum ExportPickerWindow {
    private static var window: NSWindow?
    private static var host: NSHostingView<AnyView>?

    static func present(store: SessionStore) {
        let view = AnyView(ExportPickerView(store: store).environmentObject(store))
        if let w = window, let h = host, w.isVisible {
            h.rootView = view
            h.layoutSubtreeIfNeeded()
            w.setContentSize(h.fittingSize)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 430),
                         styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Timber — export"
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
        host = hosting
    }

    static func close() { window?.close() }
}