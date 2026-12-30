//
//  TreeDetail.swift
//  Timber
//
//  §5 — clicking a tree in the forest opens its story.
//
//  The forest column is 44 pixels wide. It can carry a letter, a day number
//  and a tooltip, and nothing else — so everything the tree knows about itself
//  lives here instead: which day it grew on, how long it took, every session
//  that fed it, where it is on the ladder and what the next rung costs.
//
//  The tree itself is drawn bigger than the forest ever draws it — same
//  sprite, same palette, same integer scale, rendered at 4x instead of 2x so
//  the pixel art is the detail view rather than a thumbnail of one.
//

import SwiftUI

// MARK: - What one tree knows

/// Everything the detail window shows about a single day's tree, assembled by
/// the store so the view stays a view.
struct TreeDetailInfo: Identifiable {
    var id: Date { day }

    let day: Date
    let species: TreeSpecies
    let stage: Int
    let minutes: Double
    let isToday: Bool

    /// The day's sessions, longest first — the runs that fed the tree.
    let sessions: [FocusSession]
    let totalSec: Int

    /// The section that dominated the day, and its all-time total: the
    /// cumulative figure the spec asks for, measured where it means
    /// something — how much of this tree's species has been grown in total.
    let dominantLabel: String
    let dominantAllTimeSec: Int
    let allTimeSec: Int
    /// §5: which day of the forest week this tree stands on. The live view
    /// re-asks the store for THIS day every tick, and a date cannot walk
    /// back to its column.
    let dayIndex: Int

    var totalMinutes: Double { Double(totalSec) / 60 }
    var nextThreshold: Int? { Growth.nextThreshold(afterMinutes: minutes) }
    var nextStageName: String? {
        guard let n = nextThreshold else { return nil }
        let idx = Growth.stage(forMinutes: Double(n))
        return idx < Growth.stageNames.count ? Growth.stageNames[idx] : nil
    }

    /// Progress through the CURRENT rung, not through the whole ladder: a bar
    /// that resets each stage reads as progress, where one that only ever
    /// fills reads as a wall.
    var rungProgress: Double {
        let step = Double(TreeLadder.thresholds.first { Double($0) > minutes }
            ?? TreeLadder.maxMinutes)
        let floorMin = Double(TreeLadder.thresholds.filter { Double($0) <= minutes }.last ?? 0)
        guard step > floorMin else { return 1 }
        return min(max((minutes - floorMin) / (step - floorMin), 0), 1)
    }

    var isMaxed: Bool { nextThreshold == nil }

    /// §5: does a running session feed THIS day's tree? The live view's
    /// whole condition — pure, so the selftest can pin it.
    @MainActor func feedsLive(from store: SessionStore) -> Bool {
        guard store.isRunning, let active = store.activeStart else { return false }
        return Calendar.current.isDate(active, inSameDayAs: day)
    }
}

// MARK: - The window

struct TreeDetailView: View {
    @ObservedObject var store: SessionStore
    let info: TreeDetailInfo

    /// §5 live mode: the window is open AND a session is running that feeds
    /// THIS day's tree. The card then recomputes from the store on every
    /// tick — the clock counts up and the tree grows in front of you —
    /// instead of holding the snapshot taken when the tree was clicked.
    /// When nothing runs, `shown` is the snapshot and the window costs
    /// nothing: no timer, no redraw, no observer work.
    private var live: Bool { info.feedsLive(from: store) }
    private var shown: TreeDetailInfo {
        live ? (store.treeDetail(dayIndex: info.dayIndex) ?? info) : info
    }

    /// §5: the season this tree's day belongs to — the detail window paints
    /// from the season's own colours, never new ones.
    private var season: ForestSeason { ForestSeason.of(shown.day) }
    private var pal: ForestPalette { ForestPalette.forSeason(season) }

    /// Same two constants the panel uses, so the window does not introduce
    /// a third spacing vocabulary.
    private let tightGap: CGFloat = 4

    private var dfTime: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }

    private var dfDay: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM"
        return f
    }

    var body: some View {
        VStack(alignment: .leading, spacing: tightGap) {

            // MARK: The tree, drawn big
            HStack(alignment: .bottom, spacing: 14) {
                // §3d: the tree stands ON ground instead of floating in the
                // window. Tree and strip are separate grids stacked at layout
                // level — 80 px of tallest rung over 16 px of ground is exactly
                // the 96 px frame, so fittingSize does not move. They are not
                // merged into one grid on purpose: a forest ground letter would
                // land in a tree palette where `T` means trunk, not snow.
                // §5: the tree stands in its season's sky, with the season's
                // ambient life over its head — the forest scene's own motif
                // grids and palette, at the tree's own scale.
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(pal.skyTop), Color(pal.skyMid), Color(pal.skyLow)],
                        startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 0) {
                        SpriteView(
                            image: shown.species.image(stage: shown.stage, scale: 4,
                                                      minutes: shown.minutes))
                        SpriteView(
                            image: ForestScene.groundStrip(
                                season: ForestSeason.of(shown.day), scale: 4))
                    }
                    .frame(width: 96, height: 96, alignment: .bottom)
                    // §5: birds and the season's weather over the crown —
                    // deterministic per season and day, clear everywhere
                    // else so the sky shows through.
                    SpriteView(
                        image: ForestScene.ambientOverlay(
                            season: ForestSeason.of(shown.day),
                            day: shown.dayIndex, scale: 4))
                        .frame(width: 96, height: 56, alignment: .top)
                }
                .frame(width: 96, height: 96)

                VStack(alignment: .leading, spacing: 3) {
                    Text(TreeLadder.name(shown.stage))
                        .font(Theme.pixelNum(20))
                        .foregroundStyle(Theme.leaf)

                    Text("\(shown.species.displayName) · \(dfDay.string(from: shown.day))")
                        .font(Theme.body(11, .bold))
                        .foregroundStyle(Theme.creamDim)

                    Text(TimberTime.clock(Double(shown.totalSec)))
                        .font(Theme.pixelNum(16))
                        .foregroundStyle(Theme.cream)

                    if shown.isToday {
                        Text(live ? "Growing now" : "Growing today")
                            .font(Theme.body(10, .bold))
                            .foregroundStyle(Theme.amber)
                    }
                }

                Spacer(minLength: 0)
            }

            Divider().overlay(Theme.stroke.opacity(0.6))

            // MARK: Where it is on the ladder
            VStack(alignment: .leading, spacing: 4) {
                if shown.isMaxed {
                    Text("Ancient — maxed out. Every minute past three hours adds blossom.")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.amber)
                } else if let next = shown.nextThreshold, let name = shown.nextStageName {
                    ProgressView(value: shown.rungProgress)
                        .tint(Theme.leaf)
                        .frame(maxWidth: .infinity)
                    Text("\(max(0, Int(ceil(Double(next) - shown.minutes)))) min tracked until \(name.lowercased())")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.creamDim)
                }
            }

            Divider().overlay(Theme.stroke.opacity(0.6))

            // MARK: The sessions that fed it
            Text("SESSIONS THAT FED IT")
                .font(Theme.body(9, .bold))
                .foregroundStyle(Theme.creamFaint)

            if shown.sessions.isEmpty {
                Text("Nothing recorded — the live run hasn't stopped yet.")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamDim)
            } else {
                ForEach(shown.sessions) { s in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Theme.leaf.opacity(0.8))
                            .frame(width: 5, height: 5)
                        Text(s.label)
                            .font(Theme.body(11, .bold))
                            .foregroundStyle(Theme.cream)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(dfTime.string(from: s.start)) – \(dfTime.string(from: s.end))")
                            .font(Theme.body(10))
                            .foregroundStyle(Theme.creamDim)
                        Text(TimberTime.clock(Double(s.durationSec)))
                            .font(Theme.pixelNum(11))
                            .foregroundStyle(Theme.amber)
                    }
                }
            }

            Divider().overlay(Theme.stroke.opacity(0.6))

            // MARK: Cumulative
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.dominantLabel)
                        .font(Theme.body(10, .bold))
                        .foregroundStyle(Theme.cream)
                    Text("all-time on this section")
                        .font(Theme.body(9))
                        .foregroundStyle(Theme.creamFaint)
                }
                Spacer(minLength: 8)
                Text(TimberTime.clock(Double(shown.dominantAllTimeSec)))
                    .font(Theme.pixelNum(13))
                    .foregroundStyle(Theme.leaf)
            }

            HStack {
                Text("Everything, all time")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamDim)
                Spacer(minLength: 8)
                Text(TimberTime.clock(Double(shown.allTimeSec)))
                    .font(Theme.pixelNum(13))
                    .foregroundStyle(Theme.creamDim)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(
            LinearGradient(colors: [Theme.bgTop, Theme.bgBottom],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

// MARK: - Store access

extension SessionStore {
    /// Everything the detail window shows about one day's tree, or nil for an
    /// empty day — there is no tree to click on an empty day, so the forest
    /// column simply does not offer one.
    func treeDetail(dayIndex i: Int) -> TreeDetailInfo? {
        guard let tree = dayTree(i) else { return nil }
        let d = dayStart(i)
        // Longest run first: the detail window is a story about the day, and
        // the day's biggest run is its headline.
        let bucket = dayBucket(i).sorted { $0.durationSec > $1.durationSec }
        let dominant = tree.sections.first?.label ?? ""
        return TreeDetailInfo(
            day: d,
            species: tree.species,
            stage: tree.stage,
            minutes: tree.minutes,
            isToday: Calendar.current.isDateInToday(d),
            sessions: bucket,
            totalSec: daySec(d),
            dominantLabel: dominant,
            dominantAllTimeSec: recordedSec(forSection: dominant),
            allTimeSec: allTimeSec,
            dayIndex: i
        )
    }
}

// MARK: - Presentation

@MainActor
enum TreeDetailWindow {
    /// Held so the window outlives `present`; `isReleasedWhenClosed = false`
    /// plus this static is the whole lifetime. One window, re-pointed at
    /// whichever tree was last clicked.
    private static var window: NSWindow?
    private static var host: NSHostingView<AnyView>?

    static func present(store: SessionStore, dayIndex: Int) {
        guard let info = store.treeDetail(dayIndex: dayIndex) else { return }

        let view = AnyView(TreeDetailView(store: store, info: info)
            .environmentObject(store))

        if let w = window, let h = host, w.isVisible {
            // Same tree or a different one, the window follows.
            h.rootView = view
            h.layoutSubtreeIfNeeded()
            w.setContentSize(h.fittingSize)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(rootView: view)
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Timber — tree"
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
}