import SwiftUI

// MARK: - The full rundown
//
// Every session Timber has ever recorded. Three lenses over the same data:
//
//   Days     — grouped by day, date header then each session's label,
//              start–end time and duration, with a daily total on the header
//              and the weekly total pinned at the top.
//   Folders  — the same sessions grouped by folder, so a term of Uni work
//              reads as one block rather than scattered across weeks.
//   Reports  — day/week/month totals per category (ReportsView).
//
// Plus a search field over labels and notes.
//
// Staying fast with months of data:
//   • SessionStore memoises the day grouping AND the folder grouping, keyed on
//     the session count, so the 1 Hz ticker never re-sorts anything.
//   • LazyVStack inside a ScrollView, so only on-screen rows are built.
//   • DateFormatters allocated once, not per row.
//   • The search field filters a memoised list; typing doesn't re-group.
//
// `DayLog` lives in SessionStore.swift so the headless selftest can exercise
// the grouping without dragging SwiftUI into the test target.

struct HistoryView: View {
    @EnvironmentObject var store: SessionStore

    enum Lens: String, CaseIterable, Identifiable {
        case days = "Days", folders = "Folders", reports = "Reports"
        var id: String { rawValue }
    }

    @State private var lens: Lens
    @State private var query: String = ""
    /// The session whose editor is open. One at a time — the panel is 340pt
    /// wide and two open editors would be unreadable.
    @State private var editingID: UUID? = nil
    /// Folder sections collapsed in this view. Separate from the menu's
    /// collapse state on purpose: folding a folder to read a report shouldn't
    /// change how the start menu looks when the panel closes.
    @State private var collapsed: Set<UUID> = []
    /// Which week is on screen. 0 is the current week, the same week the forest
    /// shows, so the two views can never disagree about "now".
    @State private var weekOffset: Int = 0
    /// Days start CLOSED: the list reads as cumulative totals per day, with the
    /// individual sessions one click away. Nothing is hidden away or lost —
    /// `sessions.json` keeps every session either way.
    @State private var openDays: Set<Date> = []

    /// Which history folder rows are folded, and which section rows are opened
    /// to their sessions. Keyed "epoch|f|name" and "epoch|s|label" so the same
    /// name on two different days keeps its own state.
    @State private var foldedGroups: Set<String> = []
    @State private var openSections: Set<String> = []

    // §1: right-click works in the history lenses too, not only in the folder
    // browser. Same card, same router, its own anchor state.
    @State private var ctx: ContextTarget? = nil
    @State private var ctxY: CGFloat = 0
    /// A section being renamed from here. The history has no folder-management
    /// chrome, so the field is inline and small.
    @State private var renamingSection: String? = nil
    @State private var renameSectionDraft: String = ""
    @State private var renamingFolder: UUID? = nil
    @State private var addingSectionIn: UUID? = nil
    @State private var newSectionDraft: String = ""

    /// `initialLens` exists so the QA harness can capture each lens without
    /// driving the picker; the menu always uses the default.
    init(initialLens: Lens = .days) {
        _lens = State(initialValue: initialLens)
    }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            searchBar
            lensPicker
            // Reports and search cover all time, so a week stepper beside
            // either of them would be a lie.
            if lens != .reports && !searching { weekStepper }

            milestoneStrip

            if let id = editingID, let s = store.sessions.first(where: { $0.id == id }) {
                SessionEditView(session: s) { editingID = nil }
            } else if searching {
                searchResults
            } else {
                switch lens {
                case .days:     dayList
                case .folders:  folderList
                case .reports:  ReportsView()
                }
            }

            footer

            if let renamingSection {
                renameField(renamingSection)
            }

            // "New section inside" from a right-clicked folder header. The
            // field lives here rather than in the folder browser so the
            // history's own menu is not a dead end.
            if addingSectionIn != nil || newSectionDraft != "" {
                NewSectionField(
                    draft: $newSectionDraft,
                    create: {
                        // Hold the id before clearing the field: `addingSectionIn`
                        // is the folder to unfold, and it is about to be nil.
                        let target = addingSectionIn
                        guard let name = store.createSection(newSectionDraft, inFolder: target) else { return }
                        addingSectionIn = nil
                        newSectionDraft = ""
                        if let target { store.setFolderCollapsed(target, false) }
                        collapsed.remove(UUID(name: name))
                    },
                    cancel: {
                        addingSectionIn = nil
                        newSectionDraft = ""
                        // §3: no section means no folder.
                        store.pruneEmptyFolders()
                    }
                )
            }
        }
        // The card floats over the list rather than joining the VStack, so
        // opening it never reflows the rows underneath it.
        .overlay(alignment: .topLeading) {
            if let ctx {
                ContextMenuCard(
                    target: ctx,
                    items: menuItems(for: ctx),
                    onDismiss: { self.ctx = nil }
                )
                .offset(x: 12, y: min(max(ctxY - 8, 0), cardClamp))
                .zIndex(10)
            }
        }
    }

    // MARK: §3c — milestones

    /// A row of pixel squares: filled once earned, hollow otherwise, each
    /// square's tooltip naming the milestone and, when it is still locked,
    /// what it wants. Pure derivation from the log — the strip cannot drift
    /// from the sessions it counts because nothing is stored between them.
    private var milestoneStrip: some View {
        let stats = AchievementBook.stats(from: store)
        let unlocked = AchievementBook.unlockedIDs(stats)
        return HStack(spacing: 4) {
            Text("Milestones")
                .font(Theme.body(9, .semibold))
                .foregroundStyle(Theme.creamFaint)
            ForEach(AchievementBook.all) { a in
                Rectangle()
                    .fill(unlocked.contains(a.id) ? Theme.leafDeep : Theme.stroke)
                    .frame(width: 7, height: 7)
                    .help(unlocked.contains(a.id)
                        ? "\(a.name) — earned"
                        : "\(a.name) — \(a.hint)")
            }
            Spacer()
            Text("\(unlocked.count) / \(AchievementBook.all.count)")
                .font(Theme.body(9))
                .foregroundStyle(Theme.creamFaint)
        }
    }

    // MARK: §1 — right-click in the history

    /// What a right-clicked row offers. Section rows get the full set the
    /// spec asks for (Delete, Move to folder, Rename); a folder group gets the
    /// folder set including "New section inside".
    /// Keeps the card inside the history list. The same real-height clamp the
    /// browser uses: a long section menu must not push its last row off.
    private let listMax: CGFloat = 300
    private var cardClamp: CGFloat {
        guard let ctx else { return 0 }
        let h = ContextMenuCard.height(for: menuItems(for: ctx))
        return max(0, listMax - h - 4)
    }

    private func menuItems(for target: ContextTarget) -> [ContextMenuItem] {
        switch target.kind {
        case .folder(let id):
            return FolderMenus.folder(store, id, FolderMenus.FolderActions(
                onStart: {
                    if let def = store.defaultSection(in: id) { store.start(label: def) }
                },
                onNewSection: {
                    renamingSection = nil
                    addingSectionIn = id
                    newSectionDraft = ""
                    store.setFolderCollapsed(id, false)
                },
                onRename: {
                    renameSectionDraft = store.orderedFolders.first(where: { $0.id == id })?.name ?? ""
                    renamingFolder = id
                },
                onCollapse: {
                    let live = store.orderedFolders.first(where: { $0.id == id })?.collapsed ?? false
                    store.setFolderCollapsed(id, !live)
                },
                onArchive: { store.setFolderArchived(id, true) },
                onDelete: { store.deleteFolder(id) }
            )) ?? []

        case .pile:
            return FolderMenus.pile(store,
                                    collapsed: store.folderMeta.unfiledCollapsed,
                                    onNewSection: {
                                        addingSectionIn = nil
                                        newSectionDraft = ""
                                        store.setUnfiledCollapsed(false)
                                    },
                                    onCollapse: { store.toggleUnfiledCollapse() })

        case .section(let label):
            return FolderMenus.section(store, label, FolderMenus.SectionActions(
                onStart: { store.start(label: label) },
                onRename: {
                    renameSectionDraft = label
                    renamingSection = label
                },
                onMove: { store.moveCategory(label, toFolder: $0) },
                onArchive: { store.setSectionArchived(label, true) },
                onDelete: { store.deleteSection(label) }
            ))

        case .day:
            // As in FolderBrowser: forest days are right-clicked from the
            // panel's forest, never from a history list. Exhaustiveness, not
            // a menu.
            return []
        }
    }

    /// Inline rename field. Used for a section name; a folder rename reuses the
    /// same field via `renamingFolder`.
    @ViewBuilder
    private func renameField(_ current: String) -> some View {
        HStack(spacing: 4) {
            TextField("New name", text: $renameSectionDraft, onCommit: commitRename)
                .textFieldStyle(.plain)
                .font(Theme.body(10))
                .foregroundStyle(Theme.cream)
            Button("OK") { commitRename() }
                .buttonStyle(.plain)
                .font(Theme.body(10, .semibold))
                .foregroundStyle(Theme.leaf)
            Button("Cancel") {
                renamingSection = nil
                renamingFolder = nil
            }
            .buttonStyle(.plain)
            .font(Theme.body(10))
            .foregroundStyle(Theme.creamDim)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.surface.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    private func commitRename() {
        if let f = renamingFolder {
            store.renameFolder(f, to: renameSectionDraft)
            renamingFolder = nil
        } else if let old = renamingSection {
            store.renameSection(old, to: renameSectionDraft)
            renamingSection = nil
        }
        ctx = nil
    }

    // MARK: Week stepper

    /// The capsule look the lens picker uses, factored out so the stepper's
    /// arrows and its "This week" shortcut sit in the same family.
    private func chip(_ body: some View) -> some View {
        body
            .foregroundStyle(Theme.creamDim)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Theme.surface.opacity(0.6), in: Capsule())
    }

    /// How older weeks come back. Past weeks are never deleted — they are only
    /// outside the default view — so this is the whole "browse history" feature.
    private var weekStepper: some View {
        HStack(spacing: 6) {
            Button { stepWeek(weekOffset - 1) } label: {
                chip(Image(systemName: "chevron.left")
                        .font(Theme.symbol(10, .semibold))
                        .frame(width: 10))
            }
            .buttonStyle(.plain)
            .disabled(weekOffset <= store.oldestWeekOffset)
            .accessibilityLabel("Older week")

            Spacer(minLength: 4)
            // .bold, not .semibold: the bundle ships Pixelify Sans 400 and 700
            // only, so a semibold request is synthesised by overlaying a
            // second strike and the word smears. Measured at 4x zoom.
            Text(store.weekLabel(offset: weekOffset))
                .font(Theme.display(12, .bold))
                .foregroundStyle(Theme.cream)
                // The pixel face runs tall; without this the row's height is
                // set by the chevron chips and the ascenders get shaved.
                .fixedSize()
            if weekOffset != 0 {
                Button(action: { stepWeek(0) }) {
                    chip(Text("This week").font(Theme.body(9)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)

            Button { stepWeek(weekOffset + 1) } label: {
                chip(Image(systemName: "chevron.right")
                        .font(Theme.symbol(10, .semibold))
                        .frame(width: 10))
            }
            .buttonStyle(.plain)
            .disabled(weekOffset >= 0)
            .accessibilityLabel("Newer week")
        }
    }

    /// Changing week resets the disclosure state. An open day from last week has
    /// no reason to still be open, and keeping it would leak stale dates.
    private func stepWeek(_ to: Int) {
        weekOffset = to
        openDays = []
        collapsed = []
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(Theme.symbol(11))
                .foregroundStyle(Theme.creamFaint)
            TextField("Search labels and notes", text: $query)
                .textFieldStyle(.plain)
                .font(Theme.body(11))
            if searching {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.symbol(11))
                        .foregroundStyle(Theme.creamFaint)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.surface.opacity(0.65),
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    // MARK: Lens picker

    private var lensPicker: some View {
        HStack(spacing: 4) {
            ForEach(Lens.allCases) { l in
                Button { lens = l } label: {
                    Text(l.rawValue)
                        .font(Theme.body(10, lens == l ? .bold : .regular))
                        .foregroundStyle(lens == l ? Theme.bgBottom : Theme.creamDim)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            lens == l ? Theme.leaf : Theme.surface.opacity(0.6),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

        }
    }

    /// The VIEWED week's recorded seconds. `store.weekStats` is always the
    /// current week, so a figure built from it would sit above last week's
    /// rows and quietly contradict them.
    private var viewedWeekSec: Int {
        store.dayLogs(inWeek: weekOffset).reduce(0) { $0 + $1.totalSec }
    }

    // MARK: Days lens

    @ViewBuilder
    private var dayList: some View {
        let days = store.dayLogs(inWeek: weekOffset)

        if days.isEmpty {
            emptyNote(weekOffset == 0
                ? "Nothing recorded this week. Start a session and it shows up here."
                : "Nothing recorded in \(store.weekLabel(offset: weekOffset)).")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(days) { day in
                        dayGroup(day)
                    }
                }
            }
            // A floor so a single day never leaves a cramped sliver, a ceiling
            // so a busy week scrolls instead of pushing the panel off screen,
            // and indicators forced visible so an overflowing list always has
            // a scrollbar to grab rather than appearing on hover only.
            .frame(minHeight: 150, maxHeight: 300)
            .scrollIndicators(.visible)
        }
    }

    private func dayGroup(_ day: DayLog) -> some View {
        let sessions = daySessions(day)
        let isOpen = openDays.contains(day.day)
        return VStack(alignment: .leading, spacing: 3) {
            Button {
                if isOpen { openDays.remove(day.day) } else { openDays.insert(day.day) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(Theme.symbol(8, .bold))
                        .foregroundStyle(Theme.creamFaint)
                    Text(Self.dayLabel(day.day))
                        .font(Theme.display(11, .semibold))
                        .foregroundStyle(Theme.amber)
                    Text(sessions.count == 1 ? "1 session" : "\(sessions.count) sessions")
                        .font(Theme.body(9))
                        .foregroundStyle(Theme.creamFaint)
                    Spacer()
                    // The day's CUMULATIVE total sits on the header, which is
                    // what the list is for; the sessions are the drill-down.
                    Text(Self.duration(dayTotal(day)))
                        .font(Theme.pixelNum(11))
                        .foregroundStyle(Theme.creamDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                // Totals per section and folder, not every session: dozens of
                // one-minute rows buried the number the day is actually for.
                // Each section row opens to its own sessions, so nothing is
                // lost — it is one tap down instead of forty rows up.
                ForEach(store.dayTotals(for: day.day)) { g in
                    let fKey = "\(Int(day.day.timeIntervalSince1970))|f|\(g.name)"
                    let isFolded = foldedGroups.contains(fKey)
                    VStack(alignment: .leading, spacing: 2) {
                        Button {
                            if isFolded { foldedGroups.remove(fKey) }
                            else { foldedGroups.insert(fKey) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                                    .font(Theme.symbol(7, .bold))
                                    .foregroundStyle(Theme.creamFaint)
                                Text(g.name)
                                    .font(Theme.body(10, .semibold))
                                    .foregroundStyle(
                                        g.name == SessionStore.unfiledName
                                            ? Theme.creamDim : Theme.cream
                                    )
                                Text(g.sessionCount == 1
                                     ? "1 session" : "\(g.sessionCount) sessions")
                                    .font(Theme.body(8))
                                    .foregroundStyle(Theme.creamFaint)
                                Spacer()
                                Text(Self.duration(g.sec))
                                    .font(Theme.pixelNum(10))
                                    .foregroundStyle(Theme.creamDim)
                            }
                            .padding(.leading, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // §3a: the row warms and leans under the pointer, so
                        // the eye can find the one it is about to fold before
                        // it commits to the click.
                        .hoverRow(inset: 2)

                        // Folders roll their sections up: the number above is
                        // the sum of the rows beneath it, by construction.
                        if !isFolded {
                            ForEach(g.sections) { s in
                                sectionTotalRow(s, day: day)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surface.opacity(0.55),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
    }

    /// One section's row inside an open day: its TOTAL for that day, opening to
    /// its own sessions. The sessions used to be the whole list; now they are
    /// the drill-down, which is what makes a day of forty one-minute sessions
    /// readable at a glance without hiding a single one of them.
    @ViewBuilder
    private func sectionTotalRow(_ s: SessionStore.DaySectionTotal, day: DayLog) -> some View {
        let sKey = "\(Int(day.day.timeIntervalSince1970))|s|\(s.label)"
        let isExpanded = openSections.contains(sKey)
        VStack(alignment: .leading, spacing: 2) {
            Button {
                if isExpanded { openSections.remove(sKey) }
                else { openSections.insert(sKey) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(Theme.symbol(7, .bold))
                        .foregroundStyle(Theme.creamFaint)
                    Text(s.label)
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.cream)
                    Spacer()
                    Text(Self.duration(s.sec))
                        .font(Theme.pixelNum(10))
                        .foregroundStyle(Theme.creamDim)
                }
                .padding(.leading, 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // §3a: same treatment one level down — a section row is the thing
            // you expand to reach its sessions, so it should answer the
            // pointer like the folder row above it does.
            .hoverRow(inset: 2)

            if isExpanded {
                ForEach(s.sessions) { ses in
                    sessionRow(ses)
                }
            }
        }
    }

    // MARK: Folders lens

    @ViewBuilder
    private var folderList: some View {
        let groups = store.folderGroups(inWeek: weekOffset).filter { $0.sessionCount > 0 }

        if groups.isEmpty {
            emptyNote(weekOffset == 0
                ? "No folders recorded this week. File a section into one from the menu, or use the Days lens."
                : "No folders recorded in \(store.weekLabel(offset: weekOffset)).")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(groups) { g in
                        folderGroup(g)
                    }
                }
            }
            .frame(minHeight: 150, maxHeight: 300)
            .scrollIndicators(.visible)
        }
    }

    private func folderGroup(_ g: SessionStore.FolderDayGroup) -> some View {
        let isCollapsed = collapsed.contains(UUID(name: g.name))
        // Cumulative for the week, so the folder's own number means the same
        // thing as the day totals below it.
        let weekSec = g.days.reduce(0) { $0 + $1.totalSec }
        return VStack(alignment: .leading, spacing: 3) {
            SectionHeader(
                title: g.name,
                count: g.sessionCount,
                expanded: !isCollapsed,
                toggle: { toggle(g) },
                accent: g.name == SessionStore.unfiledName ? Theme.creamDim : Theme.sky,
                // This lens counts SESSIONS per folder, not categories.
                countNoun: "sessions",
                trailing: AnyView(
                    Text(Self.duration(weekSec))
                        .font(Theme.pixelNum(11))
                        .foregroundStyle(Theme.amber)
                )
            )
            .rightClick { y in
                let id = store.orderedFolders.first(where: { $0.name == g.name })?.id
                ctx = id.map { ContextTarget(kind: .folder($0), title: g.name) }
                    ?? ContextTarget(kind: .pile, title: g.name)
                ctxY = y
            }

            if !isCollapsed {
                ForEach(g.days) { day in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(Self.dayLabel(day.day))
                                .font(Theme.body(10, .medium))
                                .foregroundStyle(Theme.creamDim)
                            Spacer()
                            Text(Self.duration(day.totalSec))
                                .font(Theme.pixelNum(10))
                                .foregroundStyle(Theme.creamFaint)
                        }
                        .padding(.top, 2)

                        if openDays.contains(day.day) {
                            ForEach(day.sessions) { s in
                                sessionRow(s)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surface.opacity(0.45),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
    }

    private func toggle(_ g: SessionStore.FolderDayGroup) {
        let key = UUID(name: g.name)
        if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
    }

    // MARK: Search results

    @ViewBuilder
    private var searchResults: some View {
        let hits = store.search(query)

        if hits.isEmpty {
            emptyNote("Nothing matches “\(query.trimmingCharacters(in: .whitespaces))”.")
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(hits.count) \(hits.count == 1 ? "match" : "matches")")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(groupByDay(hits)) { day in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.dayLabel(day.day))
                                    .font(Theme.body(10, .medium))
                                    .foregroundStyle(Theme.amber)
                                ForEach(day.sessions) { s in
                                    sessionRow(s)
                                }
                            }
                        }
                    }
                }
                .frame(minHeight: 150, maxHeight: 300)
                .scrollIndicators(.visible)
            }
        }
    }

    // MARK: One session

    private func sessionRow(_ s: FocusSession) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(s.label)
                    .font(Theme.body(11, .medium))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let f = store.folderName(for: s.label) {
                    Text(f)
                        .font(Theme.body(8))
                        .foregroundStyle(Theme.sky.opacity(0.8))
                        .lineLimit(1)
                }

                if s.billable {
                    Image(systemName: "circle.hexagongon.fill")
                        .font(Theme.symbol(7))
                        .foregroundStyle(Theme.amber)
                        .help("Billable")
                }

                Spacer(minLength: 4)

                Text("\(Self.hhmm(s.start))–\(Self.hhmm(s.end))")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamFaint)

                Text(Self.duration(s.durationSec))
                    .font(Theme.body(10, .semibold))
                    .foregroundStyle(Theme.leaf.opacity(0.9))
                    .frame(width: 48, alignment: .trailing)

                // A pencil, not a sliders glyph: at 10pt on a dark panel the
                // three-line sliders icon read as a broken thumbnail.
                Button { editingID = s.id } label: {
                    Image(systemName: "pencil")
                        .font(Theme.symbol(9, .semibold))
                        .foregroundStyle(Theme.creamDim)
                }
                .buttonStyle(.plain)
                .padding(.leading, 1)
                .help("Edit this session — label, times, note, billable")
            }

            if !s.notes.isEmpty {
                Text(s.notes)
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        // §3a: sessions are list items and they do act on a click, so they get
        // the hover wash. No lean and no inset here, unlike the folder and
        // section rows: these sit at spacing 1, so a two-point slide would
        // read as jitter in a dense list, and any inset would grow every row
        // and push a long day past the card clamp.
        .hoverRow(lean: 0)
        .onTapGesture { editingID = s.id }
        .rightClick { y in
            ctx = ContextTarget(kind: .section(s.label), title: s.label)
            ctxY = y
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(10))
            .foregroundStyle(Theme.creamFaint)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            scopeLine(weekScope, primary: true)
            // Reports and search cover all time, so they get the all-time line
            // alone rather than a week figure they do not describe.
            if lens != .reports && !searching {
                scopeLine(allScope, primary: false)
            }
        }
    }

    private func scopeLine(_ text: String, primary: Bool) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .font(Theme.body(9))
                .foregroundStyle(primary ? Theme.creamFaint
                                         : Theme.creamFaint.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 4)
            if primary && store.totalEarnings > 0 {
                Text(String(format: "%.2f earned", store.totalEarnings))
                    .font(Theme.body(9, .semibold))
                    .foregroundStyle(Theme.amber)
            }
        }
    }

    /// What the footer counts. The lists are scoped to one week, so quoting an
    /// all-time figure beside them without the week's own number reads as a
    /// contradiction; both are here, week first.
    private var weekScope: String {
        guard lens != .reports && !searching else { return allScope }
        let days = store.dayLogs(inWeek: weekOffset)
        let n = days.reduce(0) { $0 + $1.sessions.count }
        let wk = store.weekLabel(offset: weekOffset).lowercased()
        return "\(n) \(n == 1 ? "session" : "sessions") · "
            + "\(HistoryView.duration(viewedWeekSec)) \(wk)"
    }

    private var allScope: String {
        let n = store.sessions.count
        return "\(n) \(n == 1 ? "session" : "sessions") · "
            + "\(HistoryView.duration(store.allTimeSec)) all time"
    }

    // MARK: Helpers

    /// Sessions of a day, honouring the search filter when one is active so a
    /// day header's count and total agree with the rows underneath it.
    private func daySessions(_ day: DayLog) -> [FocusSession] {
        guard searching else { return day.sessions }
        let lc = query.trimmingCharacters(in: .whitespaces).lowercased()
        return day.sessions.filter {
            $0.label.lowercased().contains(lc) || $0.notes.lowercased().contains(lc)
        }
    }

    private func dayTotal(_ day: DayLog) -> Int {
        daySessions(day).reduce(0) { $0 + $1.durationSec }
    }

    /// Buckets an arbitrary session list by day, newest day first — used by
    /// the search results, which come back sorted newest-first overall.
    private func groupByDay(_ sessions: [FocusSession]) -> [DayLog] {
        let cal = Calendar.current
        var buckets: [Date: [FocusSession]] = [:]
        for s in sessions {
            buckets[cal.startOfDay(for: s.start), default: []].append(s)
        }
        return buckets
            .map { DayLog(day: $0.key, sessions: $0.value.sorted { $0.start < $1.start }) }
            .sorted { $0.day > $1.day }
    }

    // MARK: Formatting

    /// Allocated once — a per-row DateFormatter is the classic way a "fast"
    /// history list turns slow after a few months.
    private static let hhmmFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM"
        return f
    }()

    static func hhmm(_ d: Date) -> String { hhmmFmt.string(from: d) }

    static func dayLabel(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return dayFmt.string(from: d)
    }

    /// "1h 05m" over an hour, "42m" under one.
    static func duration(_ secs: Int) -> String {
        let h = secs / 3600
        let m = (secs % 3600) / 60
        return h > 0 ? "\(h)h \(String(format: "%02d", m))m" : "\(m)m"
    }
}

// MARK: - Stable UUIDs from names
//
// The folders lens keys its collapse state off a name, so a folder folded in
// the history stays folded across redraws. A UUIDv5-style derivation keeps the
// key stable without a dictionary lookup.

extension UUID {
    init(name: String) {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x100000001b3
        for b in name.utf8 {
            h1 = (h1 ^ UInt64(b)) &* 0x100000001b3
            h2 = (h2 ^ UInt64(b)) &* 0xcbf29ce484222325
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { bytes[i] = UInt8((h1 >> (8 * UInt64(i))) & 0xff) }
        for i in 0..<8 { bytes[8 + i] = UInt8((h2 >> (8 * UInt64(i))) & 0xff) }
        // Version 4 / variant bits, so it reads as an ordinary UUID.
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        self = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}