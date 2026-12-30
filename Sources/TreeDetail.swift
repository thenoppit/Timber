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
}

// MARK: - The window

struct TreeDetailView: View {
    @ObservedObject var store: SessionStore
    let info: TreeDetailInfo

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
                SpriteView(
                    image: info.species.image(stage: info.stage, scale: 4,
                                              minutes: info.minutes))
                    .frame(width: 96, height: 96, alignment: .bottom)

                VStack(alignment: .leading, spacing: 3) {
                    Text(TreeLadder.name(info.stage))
                        .font(Theme.pixelNum(20))
                        .foregroundStyle(Theme.leaf)

                    Text("\(info.species.displayName) · \(dfDay.string(from: info.day))")
                        .font(Theme.body(11, .bold))
                        .foregroundStyle(Theme.creamDim)

                    Text(TimberTime.clock(Double(info.totalSec)))
                        .font(Theme.pixelNum(16))
                        .foregroundStyle(Theme.cream)

                    if info.isToday {
                        Text("Growing today")
                            .font(Theme.body(10, .bold))
                            .foregroundStyle(Theme.amber)
                    }
                }

                Spacer(minLength: 0)
            }

            Divider().overlay(Theme.stroke.opacity(0.6))

            // MARK: Where it is on the ladder
            VStack(alignment: .leading, spacing: 4) {
                if info.isMaxed {
                    Text("Ancient — maxed out. Every minute past three hours adds blossom.")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.amber)
                } else if let next = info.nextThreshold, let name = info.nextStageName {
                    ProgressView(value: info.rungProgress)
                        .tint(Theme.leaf)
                        .frame(maxWidth: .infinity)
                    Text("\(max(0, Int(ceil(Double(next) - info.minutes)))) min tracked until \(name.lowercased())")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.creamDim)
                }
            }

            Divider().overlay(Theme.stroke.opacity(0.6))

            // MARK: The sessions that fed it
            Text("SESSIONS THAT FED IT")
                .font(Theme.body(9, .bold))
                .foregroundStyle(Theme.creamFaint)

            if info.sessions.isEmpty {
                Text("Nothing recorded — the live run hasn't stopped yet.")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamDim)
            } else {
                ForEach(info.sessions) { s in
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
                    Text(info.dominantLabel)
                        .font(Theme.body(10, .bold))
                        .foregroundStyle(Theme.cream)
                    Text("all-time on this section")
                        .font(Theme.body(9))
                        .foregroundStyle(Theme.creamFaint)
                }
                Spacer(minLength: 8)
                Text(TimberTime.clock(Double(info.dominantAllTimeSec)))
                    .font(Theme.pixelNum(13))
                    .foregroundStyle(Theme.leaf)
            }

            HStack {
                Text("Everything, all time")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamDim)
                Spacer(minLength: 8)
                Text(TimberTime.clock(Double(info.allTimeSec)))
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
            allTimeSec: allTimeSec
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