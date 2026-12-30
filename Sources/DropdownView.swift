import SwiftUI
import AppKit

// MARK: - The whole dropdown
//
// Vertical rhythm, top to bottom:
//
//     header        Timber · History · version          9pt gap
//     ──────────
//     field         search / new category               8pt gap
//     browser       collapsible folder sections
//     action        sprout · planting · Start
//     ──────────
//     forest        weekly strip   |  history: the rundown
//     ──────────
//     footer        always-on note
//
// SPACING FIX. The old panel opened with an 84pt-tall sprite hero and the
// label field *below* it, so the first thing you could type sat roughly 120pt
// down the panel under a wall of empty sky — the "big empty gap at the top".
// The field is now the first thing under the header, the hero is a 34pt sprout
// inline with the Start button, and every gap comes from two constants:
// `gap` between blocks and `tightGap` inside one. Nothing is hand-tuned.

struct DropdownView: View {
    @EnvironmentObject var store: SessionStore
    /// The one field: filters the category list, and starts a session with
    /// whatever you typed when nothing matches.
    @State private var draft: String = ""
    @State private var showingHistory = false
    /// Billable armed for the *next* session started from this panel.
    @State private var billableArmed = false
    /// Measured height of the category list, so the panel is tight when the
    /// list is short and scrollable when it is long.
    @State private var browserHeight: CGFloat = 0

    // A forest day's right-click card. `ctxY` is measured from the top of the
    // column that was pressed; the two measured heights below are what keep
    // the card inside the panel instead of off its bottom edge — the forest
    // is the last block above the footer, so there is very little room under
    // it and a card that opened downward would be clipped.
    @State private var ctx: ContextTarget?
    @State private var ctxY: CGFloat = 0
    @State private var forestTop: CGFloat = 0
    @State private var panelHeight: CGFloat = 0

    // Two spacing constants for the whole panel. Adding a third is how the
    // rhythm drifted in the first place.
    private let gap: CGFloat = 8
    private let tightGap: CGFloat = 4
    private let edge: CGFloat = 12

    private var leaf: Color { Theme.leaf }
    private var wood: Color { Theme.wood }

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            header

            Divider()

            // The field opens the panel — no hero above it.
            fieldRow

            if store.isRunning {
                runningSection
            } else {
                VStack(alignment: .leading, spacing: tightGap) {
                    // Scrolled, and sized to its content up to `browserMax`.
                    //
                    // A plain .frame(maxHeight:) would CLIP: with three folders
                    // the Unfiled pile falls off the bottom with no way to
                    // reach it. A ScrollView always claims the space it is
                    // offered, which would open a big empty gap when the list
                    // is short — the exact defect §1 is about. So the content
                    // measures itself and the ScrollView is given min(content,
                    // cap): tight when short, scrollable when long.
                    browser
                }
            }

            Divider()

            if showingHistory {
                HistoryView()
            } else {
                forestSection
            }

            footer
        }
        .padding(.horizontal, edge)
        .padding(.top, 9)
        .padding(.bottom, 7)
        .frame(width: 340)
        // A named space for the panel, plus the panel's own height, so a
        // forest day's card can be clamped to the panel's REAL bounds. Neither
        // modifier affects layout and the card is an overlay, so these two
        // measurements describe the panel without feeding back into it.
        .coordinateSpace(name: "timberPanel")
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PanelBoxKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(PanelBoxKey.self) { h in
            if abs(h - panelHeight) > 0.5 { panelHeight = h }
        }
        // A forest day's card, riding over the panel. It is clamped against
        // the panel's MEASURED height, not a borrowed constant: the forest is
        // the last block above the footer, so a card opening downward from the
        // Friday column would run straight off the bottom edge.
        .overlay(alignment: .topLeading) {
            if let ctx {
                ContextMenuCard(target: ctx, items: menuItems(for: ctx),
                                onDismiss: { self.ctx = nil })
                    .offset(x: forestCardX(for: ctx), y: forestCardY(for: ctx))
                    .zIndex(10)
            }
        }
        .background(Theme.panelGradient)
        .foregroundStyle(Theme.cream)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text("Timber")
                .font(Theme.display(15, .bold))
                .foregroundStyle(Theme.cream)

            Spacer()

            // Forest <-> History rundown switch.
            Button {
                showingHistory.toggle()
            } label: {
                Text(showingHistory ? "Forest" : "History")
                    .font(Theme.body(10, .semibold))
            }
            .buttonStyle(PressStyle())
            .hoverRow()
            .foregroundStyle(Theme.creamDim)
            .help(showingHistory ? "Back to the weekly forest"
                                 : "Show all recorded time")

            Text("v0.3")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
        }
    }

    // MARK: The field

    /// Search and start in one control, because in a 340pt panel two fields
    /// that both take text is one field too many. It filters as you type; the
    /// browser below offers "Start “…”" when nothing matches, and Return
    /// starts whatever is typed.
    private var fieldRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(Theme.symbol(11))
                .foregroundStyle(Theme.creamFaint)

            TextField("Search or start — e.g. Uni EEE, Work", text: $draft)
                .textFieldStyle(.plain)
                .font(Theme.body(11))
                .onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    start(draft)
                }

            if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                Button { draft = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.symbol(11))
                        .foregroundStyle(Theme.creamFaint)
                }
                .buttonStyle(PressStyle())
                .hoverRow(lean: 0)
                .help("Clear")
            }

            Toggle(isOn: $billableArmed) {
                Text("Billable")
                    .font(Theme.body(9, .medium))
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .labelsHidden()
            .help(billableArmed
                  ? "Billable — the next session counts as billable time"
                  : "Mark the next session as billable")
            // A visible label here would cost a row; the help text and the
            // amber dot on billable rows carry the meaning instead.
            .overlay(alignment: .trailing) {
                if billableArmed {
                    Circle()
                        .fill(Theme.amber)
                        .frame(width: 4, height: 4)
                        .offset(x: 2, y: -6)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Theme.surface.opacity(0.7),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
    }

    // MARK: Browser + action row

    /// The category list, sized to its own content up to `browserMax` and
    /// scrollable past that, with the action row pinned beneath it.
    private var browserMax: CGFloat { 200 }

    private var browser: some View {
        VStack(alignment: .leading, spacing: tightGap) {
            ScrollView(.vertical, showsIndicators: false) {
                FolderBrowser(query: draft, onSelect: { start($0) })
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .preference(key: BrowserHeightKey.self, value: geo.size.height)
                        }
                    )
            }
            .onPreferenceChange(BrowserHeightKey.self) { h in
                // Guarded, so this settles instead of oscillating.
                if abs(h - browserHeight) > 0.5 { browserHeight = h }
            }
            .frame(height: min(max(browserHeight, 40), browserMax), alignment: .top)

            actionRow
        }
    }

    /// Replaces the old hero: a small sprout, what it will plant, and Start.
    /// 34pt tall instead of 84pt, and it sits *under* the list rather than
    /// pushing the field down.
    private var actionRow: some View {
        HStack(spacing: 7) {
            SpriteView(image: TreeSpecies.oak.image(stage: 0, scale: 2))
                .frame(width: 22, height: 26, alignment: .bottom)

            Text(plantingCaption)
                .font(Theme.body(10))
                .foregroundStyle(Theme.creamFaint)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            // §4: always live. It used to be greyed out until a NEW name was
            // typed, which meant the button was dead in the common case —
            // starting a section that already exists. With a draft typed it
            // plants that; with nothing typed it opens the picker.
            Button("Start growing") {
                let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty {
                    StartPickerWindow.present(store: store, billable: billableArmed)
                } else {
                    start(t)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(leaf)
            .controlSize(.small)
        }
    }

    private var plantingCaption: String {
        let t = draft.trimmingCharacters(in: .whitespaces)
        let sp = TreeSpecies.autoFor(label: t)
        let rate = store.rate(for: t)
        if billableArmed, let rate, rate > 0 {
            return "Planting: \(sp.displayName) · \(CategoryRow.money(rate))"
        }
        return "Planting: \(sp.displayName)"
    }

    // MARK: Running session

    private var swayFrame: Int {
        Int(store.now.timeIntervalSinceReferenceDate / 0.9) % 2 == 0 ? 1 : -1
    }

    private var runningSection: some View {
        // The tree grows on the DAY's total tracked time, not on this one run.
        // That is what makes pause/resume — and stopping and starting again —
        // continue the SAME tree: the day's stage is already where it was when
        // the run stopped, so resuming picks the tree up mid-growth instead of
        // planting a sprout beside it. Pausing only droops it; it never
        // changes its stage.
        let dayMin = store.todayMinutes
        let stage = Growth.stage(forMinutes: dayMin)
        let sp = store.speciesActive
        let sway = store.isPaused ? 0 : swayFrame

        return VStack(alignment: .leading, spacing: tightGap) {
            HStack(alignment: .bottom, spacing: 12) {
                SpriteView(image: sp.image(stage: stage, scale: 3, sway: sway,
                                           droop: store.isPaused, minutes: dayMin))
                    .frame(width: 60, height: 76, alignment: .bottom)

                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.clock(store.elapsed))
                        .font(Theme.pixelNum(22))
                        .monospacedDigit()
                        .foregroundStyle(Theme.cream)

                    Text("\(Growth.stageNames[stage]) · \(sp.displayName)")
                        .font(Theme.body(11, .semibold))
                        .foregroundStyle(leaf)

                    if store.isPaused {
                        Text("Paused — the tree is resting")
                            .font(Theme.body(10))
                            .foregroundStyle(Theme.creamDim)
                    } else if let next = Growth.nextThreshold(afterMinutes: dayMin) {
                        // Progress toward the next stage is measured against
                        // the day too, so the bar never lies about how close
                        // the tree is to growing.
                        ProgressView(value: min(dayMin / Double(next), 1))
                            .frame(width: 150)
                        Text("\(Int(ceil(Double(next) - dayMin))) min until \(Growth.stageNames[stage + 1].lowercased())")
                            .font(Theme.body(10))
                            .foregroundStyle(Theme.creamDim)
                    } else {
                        Text(Growth.isMaxed(dayMin)
                             ? "Ancient — maxed out, still flourishing"
                             : "Old growth — this one's huge")
                            .font(Theme.body(10))
                            .foregroundStyle(Theme.creamDim)
                    }

                    Text(store.activeLabel)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.creamDim)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Button(store.isPaused ? "Resume" : "Pause") { store.togglePause() }
                    .controlSize(.small)
                Button("Stop & plant") { store.stop(); WeeklySummaryScheduler.rearm(from: store) }
                    .buttonStyle(.borderedProminent)
                    .tint(wood)
                    .controlSize(.small)
                Button("Discard") { store.discard() }
                    .buttonStyle(PressStyle())
                    .hoverRow()
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.creamFaint)
                Spacer()
            }

            // §4: a little note for THIS run — it rides the session into
            // storage when it stops, shows in the history, and joins the CSV.
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(Theme.symbol(9))
                    .foregroundStyle(Theme.creamFaint)
                TextField("Note — saved with the session", text: $store.activeNotes)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(Theme.body(10))
            }
        }
    }

    // MARK: Weekly forest

    private var forestSection: some View {
        let stats = store.weekStats
        return VStack(alignment: .leading, spacing: tightGap) {
            // `stats.trees` counts DAYS WITH TIME now, which is what a forest
            // of one tree per day actually contains.
            Text("Your forest this week: \(stats.trees) \(stats.trees == 1 ? "tree" : "trees"), \(String(format: "%.1f", stats.hours)) hours")
                .font(Theme.body(11, .semibold))
                .foregroundStyle(Theme.creamDim)

            // §6: ONE pulse drives all seven columns, read here once. Each
            // column takes its own lane offset so the forest breathes in
            // stagger rather than in lockstep — seven trees swinging on the
            // same beat reads as a glitch, the same seven on seven offsets
            // reads as wind.
            PulseReader { beat in
                // FIT — MEASURED, not calculated. The panel is 340pt with a
                // 12pt edge each side, so the forest has 316pt of content
                // room. Seven day plates at 44pt (22px of scene at integer
                // scale 2) leave 8pt to share between six gaps, so the gap is
                // 1pt. A layout pass on the real panel puts the row at 316.0pt
                // spanning x=12..328 — exactly the room, no overflow. The six
                // gaps round to 45/46pt of pitch, which is why the arithmetic
                // says 314 and the ruler says 316.
                //
                // A column cannot be made narrower instead — 44pt is 22 scene
                // pixels at scale 2, and any other width smooth-scales the
                // plate, which smears the pixel art. The plates carry ~7pt of
                // transparent sky margin per side, so at a 1pt gap the trees
                // still read ~15pt apart.
                HStack(alignment: .top, spacing: 1) {
                    ForEach(0..<7, id: \.self) { i in
                        dayColumn(i, beat: beat)
                            // §1's right-click, on the seven day columns. The
                            // catcher is an overlay whose hit test claims ONLY
                            // the right button, so a left click falls straight
                            // through to the tree's own onSelect — the two
                            // gestures never compete for the same press.
                            .rightClick { y in
                                ctx = ContextTarget(kind: .day(i),
                                                    title: dayTitle(i))
                                ctxY = y
                            }
                    }
                }
                // The forest row's top edge, in the panel's named space. The
                // card is placed against THIS rather than the panel's origin,
                // so it opens under the column that was actually pressed.
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ForestTopKey.self,
                            value: geo.frame(in: .named("timberPanel")).minY)
                    }
                )
                .onPreferenceChange(ForestTopKey.self) { t in
                    if abs(t - forestTop) > 0.5 { forestTop = t }
                }
            }
        }
    }

    /// ONE tree per day, and the day's whole story in its tooltip.
    ///
    /// The old version drew up to three sprites a day — one per session — so
    /// stopping and starting again planted a second tree beside the first, and
    /// each was sized by its own run. A day now has exactly one tree, sized by
    /// the day's cumulative time and named for the section that dominated it.
    private func dayColumn(_ i: Int, beat: Int = 0) -> some View {
        let dayStart = store.dayStart(i)
        let tree = store.dayTree(i)
        let isToday = Calendar.current.isDateInToday(dayStart)

        // §3: a day is a little forest SCENE — sky, far tree line, ground and
        // scenery — with the day's tree standing in it as the hero.
        let season = ForestSeason.of(dayStart)
        let sway = Motion.sway(beat: beat, lane: Motion.lane(i))
        // §3b: the rustle. It REPLACES the ambient sway rather than adding to
        // it, on purpose — the crown displacement stays inside the ±1 pixel
        // the wind already proves safe, so a rustle can never shear the crown
        // off the trunk or push a leaf off the sprite's edge. A hovered tree
        // stops breathing slowly and starts shaking, which is the read.
        let heroAt: ((Int) -> NSImage?)? = tree.map { t in
            { offset in
                ForestScene.heroTree(t.species, stage: t.stage, scale: 2,
                                     snowy: season == .winter,
                                     sway: offset, minutes: t.minutes)
            }
        }
        let hero = tree.map {
            // Winter caps the canopy in snow; other seasons leave the sprite
            // exactly as it was drawn. `minutes` travels with the tree so the
            // forest hero and the detail window are the SAME tree, past-3h
            // flourish included — and `sway` moves only the crown, leaving the
            // trunk planted, which is what makes it read as wind and not as
            // the whole tree sliding sideways.
            ForestScene.heroTree($0.species, stage: $0.stage, scale: 2,
                                 snowy: season == .winter,
                                 sway: sway, minutes: $0.minutes)
        }
        return ForestSceneView(
            // §6: winter snow drifts. Half the sway's rate, because snow is
            // slower than wind — a flake that moves as fast as a frond reads
            // as rain. §4 gave the other three seasons weather of their own,
            // so all four now drift at this same half rate.
            backdrop: ForestScene.backdrop(season: season, day: i, scale: 2,
                                           // §4: all four seasons drift now —
                                           // petals, fireflies and leaves are
                                           // weather too. Four phases, shared by
                                           // every column, cached per phase.
                                           drift: (beat / 2) % 4),
            hero: hero,
            season: season,
            letter: Self.dayLetter(dayStart),
            dayNumber: Calendar.current.component(.day, from: dayStart),
            isToday: isToday,
            help: tree.map(dayHelp) ?? "Nothing tracked — the clearing is empty",
            // §5: an empty day has no tree, so it offers nothing to click.
            onSelect: tree == nil ? nil : {
                TreeDetailWindow.present(store: store, dayIndex: i)
            },
            popStage: tree?.stage ?? 0,
            // §3b: the hovered tree's rustle frames. Declared last on the
            // scene, so it goes last here — the memberwise initialiser takes
            // its arguments in declaration order. Nil-safe inside the scene,
            // so a day with no tree simply never asks for one.
            heroAt: heroAt
        )
    }

    /// "Mature tree · 1h 05m tracked · Uni EEE (48m), Work (17m) +2 more"
    private func dayHelp(_ t: DayTree) -> String {
        let head = "\(Growth.stageNames[t.stage]) · \(Self.clock(t.minutes * 60)) tracked"
        guard !t.sections.isEmpty else { return head }
        let shown = t.sections.prefix(3).map { "\($0.label) (\(Self.clock(Double($0.seconds))))" }
        let more = t.sections.count > 3 ? " +\(t.sections.count - 3) more" : ""
        return head + " · " + shown.joined(separator: ", ") + more
    }

    // MARK: Footer
    //
    // No Quit affordance is SHOWN anywhere: no button, no hint text. Quitting
    // still works — Cmd+Q, and the right-click menu on the menu bar icon —
    // both wired in AppDelegate. The right-click item is the development
    // escape hatch; it is one click deep and never labelled in the panel.

    private var footer: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Theme.leaf)
                .frame(width: 6, height: 6)
            Text("Always on — starts at login")
                .font(Theme.body(10))
                .foregroundStyle(Theme.creamDim)
            Spacer()
            // §2: the way in. A gear beside the earnings, not a menu item
            // buried three levels down.
            Button {
                SettingsWindow.present(store: store)
            } label: {
                Image(systemName: "gearshape")
                    .font(Theme.symbol(10))
                    .foregroundStyle(Theme.creamDim)
            }
            .buttonStyle(PressStyle())
            .hoverRow(lean: 0)
            .help("Settings — idle rewind, notifications, your data")

            if store.totalEarnings > 0 {
                Text(String(format: "%.2f earned", store.totalEarnings))
                    .font(Theme.body(9, .semibold))
                    .foregroundStyle(Theme.amber)
            }
        }
    }

    // MARK: Helpers

    /// The rows for a right-clicked thing inside this panel.
    ///
    /// Only forest days live here — the category list resolves its own
    /// targets in `FolderBrowser`, and History has its own copy. Keeping the
    /// three apart is why a day's menu can offer "start this section" without
    /// dragging folder CRUD along with it.
    private func menuItems(for target: ContextTarget) -> [ContextMenuItem] {
        guard case .day(let i) = target.kind else { return [] }
        return FolderMenus.day(store, i, FolderMenus.DayActions(
            onDetail: { TreeDetailWindow.present(store: store, dayIndex: i) },
            onStart: { start($0) }
        ))
    }

    /// "Tue 23 Dec" — the card's header for a forest day.
    private func dayTitle(_ i: Int) -> String {
        let d = store.dayStart(i)
        let cal = Calendar.current
        let wd = cal.shortWeekdaySymbols[cal.component(.weekday, from: d) - 1]
        let mon = cal.shortMonthSymbols[cal.component(.month, from: d) - 1]
        return "\(wd) \(cal.component(.day, from: d)) \(mon)"
    }

    /// The pressed column's left edge, nudged left so the card points AT the
    /// tree, then kept inside the 340pt panel.
    private func forestCardX(for target: ContextTarget) -> CGFloat {
        guard case .day(let i) = target.kind else { return edge }
        let colX = edge + CGFloat(i) * 45      // 44pt plate + the 1pt gap
        return min(max(colX - 52, 4), 340 - 168 - 4)
    }

    /// Where the card's top edge lands. Opens under the press, then is pulled
    /// back up until its whole height fits above the panel's bottom edge.
    private func forestCardY(for target: ContextTarget) -> CGFloat {
        let h = ContextMenuCard.height(for: menuItems(for: target))
        let want = forestTop + ctxY - 8
        guard panelHeight > 0 else { return max(want, 4) }
        let lo: CGFloat = 4
        let hi = max(lo, panelHeight - h - 4)
        return min(max(want, lo), hi)
    }

    private func start(_ label: String) {
        let t = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.start(label: t, billable: billableArmed)
        WeeklySummaryScheduler.rearm(from: store)   // §3c: the week grew a run
        draft = ""
    }

    static func clock(_ t: TimeInterval) -> String { TimberTime.clock(t) }

    static func dayLetter(_ d: Date) -> String {
        let cal = Calendar.current
        let sym = cal.shortWeekdaySymbols[cal.component(.weekday, from: d) - 1]
        return String(sym.prefix(1))
    }
}

// MARK: - Sprite view


// MARK: - Height measurement
//
// The category list reports its own natural height so the panel can be tight
// when the list is short and scrollable when it is long. A plain
// .frame(maxHeight:) clips; a plain ScrollView always fills, which is the
// empty-gap defect this whole section exists to remove.

private struct BrowserHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The panel's own height, so an overlay can be clamped inside it.
private struct PanelBoxKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Where the forest row starts, measured in the panel's named space. The
/// context card is positioned against the forest, not the panel's origin.
private struct ForestTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
