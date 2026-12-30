import Foundation
import Combine

// MARK: - Model

/// A single day in the history rundown.
struct DayLog: Identifiable {
    let day: Date
    let sessions: [FocusSession]      // chronological within the day
    var id: Date { day }
    var totalSec: Int { sessions.reduce(0) { $0 + $1.durationSec } }
}

struct FocusSession: Codable, Identifiable {
    var id: UUID = UUID()
    var label: String
    var speciesRaw: String
    var start: Date
    var end: Date
    var durationSec: Int
    var stage: Int

    // Billable tracking and per-session notes. Both are OPTIONAL in the JSON:
    // a sessions.json written by an earlier build has neither key, and the
    // rule for this project is that existing data keeps working. The
    // hand-written init(from:) below defaults them instead of throwing
    // keyNotFound, and the encoder still writes every key — so a new build
    // reading an old file works, and an old build reading a new file works
    // too (a synthesized decoder ignores keys it doesn't know).
    var notes: String = ""
    var billable: Bool = false

    var species: TreeSpecies { TreeSpecies(rawValue: speciesRaw) ?? .oak }

    enum CodingKeys: String, CodingKey {
        case id, label, speciesRaw, start, end, durationSec, stage, notes, billable
    }

    init(id: UUID = UUID(), label: String, speciesRaw: String, start: Date, end: Date,
         durationSec: Int, stage: Int, notes: String = "", billable: Bool = false) {
        self.id = id
        self.label = label
        self.speciesRaw = speciesRaw
        self.start = start
        self.end = end
        self.durationSec = durationSec
        self.stage = stage
        self.notes = notes
        self.billable = billable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label       = try c.decode(String.self, forKey: .label)
        speciesRaw  = try c.decode(String.self, forKey: .speciesRaw)
        start       = try c.decode(Date.self, forKey: .start)
        end         = try c.decode(Date.self, forKey: .end)
        durationSec = try c.decodeIfPresent(Int.self, forKey: .durationSec) ?? 0
        stage       = try c.decodeIfPresent(Int.self, forKey: .stage) ?? 0
        notes       = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        billable    = try c.decodeIfPresent(Bool.self, forKey: .billable) ?? false
    }
}

// MARK: - Category metadata (picker state + hourly rates)
//
// Deliberately kept in its OWN file, categories.json, beside sessions.json
// rather than inside it: the rule for this project is not to change the
// session store's format. So "which categories am I showing in the picker"
// and "what is this category worth per hour" never touch a recorded session.
// Removing a category therefore cannot lose time data — the sessions keep
// pointing at the label, they just stop offering it as a starting point.
struct CategoryMeta: Codable {
    /// Labels taken out of the picker. Their sessions are untouched.
    var hidden: [String] = []
    /// label -> hourly rate. Absent means "no rate set".
    var rates: [String: Double] = [:]

    enum CodingKeys: String, CodingKey { case hidden, rates }

    init(hidden: [String] = [], rates: [String: Double] = [:]) {
        self.hidden = hidden
        self.rates = rates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        rates  = try c.decodeIfPresent([String: Double].self, forKey: .rates) ?? [:]
    }
}

// MARK: - Growth curve

enum Growth {
    /// §4: thirteen stages, one every fifteen minutes, maxed at three hours.
    /// The ladder itself lives in TreeLadder; this is the curve's face, kept so
    /// every existing call site reads the same names it always did.
    static let stageMinutes = TreeLadder.thresholds
    static let stageNames = TreeLadder.names

    static func stage(forMinutes m: Double) -> Int {
        stageMinutes.filter { m >= Double($0) }.count
    }

    static func nextThreshold(afterMinutes m: Double) -> Int? {
        stageMinutes.first { m < Double($0) }
    }

    /// True past the three-hour mark: the tree is maxed and only flourishes.
    static func isMaxed(_ m: Double) -> Bool { m >= Double(TreeLadder.maxMinutes) }
}

// MARK: - One tree per day
//
// The forest is a week at a glance: seven columns, one tree a day. So growth
// is driven by the DAY's cumulative tracked time rather than by any single
// run. That is what makes pause/resume — and stopping and starting again —
// continue the same tree instead of planting a duplicate beside it.

struct DayTree {
    let day: Date
    let species: TreeSpecies
    let stage: Int
    let minutes: Double
    /// The day's sections, most time first. Drives the tooltip and the
    /// "default section" a folder's Start button picks.
    let sections: [(label: String, seconds: Int)]
    var sessionCount: Int { sections.count }
}

// MARK: - Store

@MainActor
final class SessionStore: ObservableObject {

    static let shared = SessionStore()

    @Published private(set) var sessions: [FocusSession] = []

    // Active session state
    @Published var activeLabel: String = ""
    /// Billable flag armed for the session about to be started.
    @Published var activeBillable: Bool = false
    /// §4: the note being typed for the running session. It rides the session
    /// into storage when the run stops or is rewound, shows in the history,
    /// and joins the CSV. Optional and empty by default, so existing data
    /// keeps loading untouched.
    @Published var activeNotes: String = ""
    @Published private(set) var activeStart: Date?
    @Published private(set) var pausedAt: Date?
    @Published private(set) var pausedTotal: TimeInterval = 0
    @Published var now: Date = Date()

    // Always-on is owned by the LaunchAgent (com.theolocke.timber.plist,
    // RunAtLoad + KeepAlive), not by an in-app toggle. Keeping both would
    // double-launch the status item.

    private var timer: Timer?
    let dataDir: URL

    init(dataDir: URL? = nil) {
        if let dataDir {
            self.dataDir = dataDir
        } else if let env = ProcessInfo.processInfo.environment["TIMBER_DATA_DIR"] {
            self.dataDir = URL(fileURLWithPath: env)
        } else {
            self.dataDir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Timber", isDirectory: true)
        }

        let existed = FileManager.default.fileExists(atPath: fileURL.path)
        load()
        loadCategories()
        loadFolders()
        fileUncategorisedIfNeeded()

        // First launch ever: plant a demo forest so the weekly garden
        // isn't empty. Delete sessions.json to start clean.
        if !existed && sessions.isEmpty
            && ProcessInfo.processInfo.environment["TIMBER_NO_DEMO"] == nil {
            seedDemoForest()
        }
    }

    // MARK: Derived session state

    var isRunning: Bool { activeStart != nil }
    var isPaused: Bool { pausedAt != nil }
    var speciesActive: TreeSpecies { TreeSpecies.autoFor(label: activeLabel) }

    var elapsed: TimeInterval {
        guard let s = activeStart else { return 0 }
        var e = now.timeIntervalSince(s) - pausedTotal
        if let p = pausedAt { e -= now.timeIntervalSince(p) }
        return max(0, e)
    }

    // MARK: Controls

    /// §2: trim a RUNNING session so it ends at the moment inactivity began.
    ///
    /// The idle watcher asks for this when the user walks away mid-session.
    /// Everything after `when` is discarded — the session is recorded with its
    /// end pulled back, so the day's tree grows from the time actually spent
    /// rather than from the time the laptop was left open on the desk.
    ///
    /// `when` is clamped to now and the result to zero, so a rewind requested
    /// after the fact can never produce a negative or future session.
    @discardableResult
    func rewind(to when: Date) -> FocusSession? {
        guard let s = activeStart else { return nil }
        let end = min(when, Date())

        // Same arithmetic as `elapsed`, but measured to `end` instead of now,
        // including a pause that is still open at that moment.
        var e = end.timeIntervalSince(s) - pausedTotal
        if let p = pausedAt, p < end { e -= end.timeIntervalSince(p) }
        let secs = max(0, Int(e))

        // Capture before resetting: resetActive clears the label and the
        // billable flag the session below is built from.
        let label = activeLabel
        let speciesRaw = speciesActive.rawValue
        let billable = activeBillable
        let notes = activeNotes
        resetActive()

        guard secs > 0 else {
            // The whole run happened while idle: nothing was actually spent,
            // so nothing is planted and nothing is recorded.
            save()
            return nil
        }

        let session = FocusSession(
            label: label,
            speciesRaw: speciesRaw,
            start: s,
            end: end,
            durationSec: secs,
            stage: Growth.stage(forMinutes: Double(secs) / 60),
            notes: notes,
            billable: billable
        )
        sessions.append(session)
        save()
        return session
    }

    func start(label: String, billable: Bool = false) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, activeStart == nil else { return }

        // §3: a name that was freed — deleted or archived — is reclaimed as a
        // FRESH section before the run starts. The search bar's "Start" row
        // routes here directly, and without this the new section decoded fine
        // and still never appeared: the old hide mark kept it out of every
        // list. A name still in use is left exactly as it is.
        if !liveSectionNames().contains(trimmed.lowercased()) {
            reclaimSectionName(trimmed)
            // §3: the reclaimed name starts FRESH in Unfiled — the filing
            // slot the freed name wore is given up with it, exactly like
            // the archive slot. Membership keys are exact strings, so the
            // sweep is case-insensitive; old sessions keep their label.
            let staleSlots = folderMeta.membership.keys.filter {
                $0.caseInsensitiveCompare(trimmed) == .orderedSame
            }
            for key in staleSlots { folderMeta.membership[key] = nil }
            let alreadyFresh = folderMeta.freshSections.contains {
                $0.caseInsensitiveCompare(trimmed) == .orderedSame
            }
            if !alreadyFresh { folderMeta.freshSections.append(trimmed) }
            saveFolders()
        }

        activeLabel = trimmed
        activeBillable = billable
        activeStart = Date()
        pausedAt = nil
        pausedTotal = 0
        now = Date()
        startTicker()
    }

    func togglePause() {
        guard activeStart != nil else { return }
        if pausedAt == nil {
            pausedAt = Date()
            stopTicker()          // elapsed freezes; tree droops
        } else if let p = pausedAt {
            pausedTotal += now.timeIntervalSince(p)
            pausedAt = nil
            now = Date()
            startTicker()
        }
    }

    /// Stop and plant the tree.
    func stop() {
        guard let s = activeStart else { return }
        let e = elapsed
        let session = FocusSession(
            label: activeLabel,
            speciesRaw: speciesActive.rawValue,
            start: s,
            end: Date(),
            durationSec: Int(e),
            stage: Growth.stage(forMinutes: e / 60),
            notes: activeNotes,
            billable: activeBillable
        )
        sessions.append(session)
        save()
        resetActive()
    }

    /// Abandon without saving — nothing dies, it just never got planted.
    func discard() {
        guard activeStart != nil else { return }
        resetActive()
    }

    private func resetActive() {
        activeStart = nil
        activeLabel = ""
        activeBillable = false
        activeNotes = ""
        pausedAt = nil
        pausedTotal = 0
        stopTicker()
    }

    // MARK: Ticker (1 s while a session runs; frozen while paused)

    private func startTicker() {
        stopTicker()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTicker() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Weekly forest

    /// Monday 00:00 of the current week.
    var weekStart: Date {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return cal.date(from: comps) ?? Calendar.current.startOfDay(for: Date())
    }

    func dayStart(_ i: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: i, to: weekStart) ?? weekStart
    }

    var weeklySessions: [FocusSession] {
        let ws = weekStart
        let we = dayStart(7)
        return sessions.filter { $0.start >= ws && $0.start < we }
            .sorted { $0.start < $1.start }
    }

    func dayBucket(_ i: Int) -> [FocusSession] {
        let s = dayStart(i)
        let e = dayStart(i + 1)
        return weeklySessions.filter { $0.start >= s && $0.start < e }
    }

    func dayBuckets() -> [[FocusSession]] {
        (0..<7).map { dayBucket($0) }
    }

    /// Seconds accrued by the running session, but only when it started on
    /// this day. A run that began yesterday belongs to yesterday's tree.
    func liveRunSec(on dayStart: Date) -> Int? {
        guard let s = activeStart else { return nil }
        guard Calendar.current.isDate(s, inSameDayAs: dayStart) else { return nil }
        return Int(elapsed)
    }

    /// Everything recorded on a day, plus the live run when it is today's.
    func daySec(_ dayStart: Date) -> Int {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        var total = 0
        for s in sessions where s.start >= dayStart && s.start < end { total += s.durationSec }
        if let live = liveRunSec(on: dayStart) { total += live }
        return total
    }

    /// Minutes tracked today — the number the forest's tree actually grows on.
    var todayMinutes: Double {
        Double(daySec(Calendar.current.startOfDay(for: Date()))) / 60
    }

    /// The one tree for a day of the current week, or nil for an empty day.
    ///
    /// Its species is the section that DOMINATED the day — most recorded time
    /// wins, earliest run breaks a tie — so a day spent mostly on Uni EEE
    /// grows an oak whatever else happened around it, and pause/resume can
    /// never change which tree a day grows.
    func dayTree(_ i: Int) -> DayTree? {
        let d = dayStart(i)
        let bucket = dayBucket(i)
        let live = liveRunSec(on: d)
        var secs: [String: Int] = [:]
        var firstAt: [String: Date] = [:]
        var species: [String: TreeSpecies] = [:]
        for s in bucket {
            secs[s.label, default: 0] += s.durationSec
            if let f = firstAt[s.label] { if s.start < f { firstAt[s.label] = s.start } }
            else { firstAt[s.label] = s.start }
            species[s.label] = s.species
        }
        if let live, !activeLabel.isEmpty {
            secs[activeLabel, default: 0] += live
            if firstAt[activeLabel] == nil { firstAt[activeLabel] = activeStart ?? d }
            species[activeLabel] = speciesActive
        }
        let total = secs.values.reduce(0, +)
        guard total > 0 else { return nil }

        let dominant = secs.keys.sorted { a, b in
            let ma = secs[a] ?? 0, mb = secs[b] ?? 0
            if ma != mb { return ma > mb }
            return (firstAt[a] ?? .distantPast) < (firstAt[b] ?? .distantPast)
        }.first

        // Prefer the species the dominant section's sessions actually recorded,
        // so a day's tree is the tree it grew while it was happening.
        let sp: TreeSpecies
        if let dom = dominant {
            sp = species[dom] ?? TreeSpecies.autoFor(label: dom)
        } else { sp = .oak }

        let minutes = Double(total) / 60
        return DayTree(
            day: d, species: sp, stage: Growth.stage(forMinutes: minutes), minutes: minutes,
            sections: secs.sorted { $0.value > $1.value }.map { (label: $0.key, seconds: $0.value) }
        )
    }

    var weekStats: (trees: Int, hours: Double) {
        let list = weeklySessions
        let secs = list.reduce(0) { $0 + $1.durationSec }
        // One tree per DAY: the count is days with time, not runs. Stopping
        // and starting again, or pausing and resuming, no longer plants a
        // second tree beside the first.
        let cal = Calendar.current
        var days = Set(list.map { cal.startOfDay(for: $0.start) })
        let today = cal.startOfDay(for: Date())
        if liveRunSec(on: today) != nil { days.insert(today) }
        return (days.count, Double(secs) / 3600)
    }

    // MARK: Persistence

    var fileURL: URL { dataDir.appendingPathComponent("sessions.json") }

    // MARK: Categories — picker state and hourly rates
    //
    // Persisted separately from sessions.json (see CategoryMeta above) so the
    // session store's format is never touched by a picker edit or a rate.

    @Published private(set) var categoryMeta = CategoryMeta()

    /// Folders/sections. Its own file too — folders.json — for the same
    /// reason: filing a category must never rewrite the session store.
    @Published private(set) var folderMeta = FolderMeta()

    var categoriesURL: URL { dataDir.appendingPathComponent("categories.json") }
    var foldersURL: URL { dataDir.appendingPathComponent("folders.json") }

    /// Every distinct label ever recorded, most-used first, minus the hidden
    /// ones. `recents` in the view is just the head of this list.
    var allLabels: [String] {
        var counts: [String: Int] = [:]
        for s in sessions { counts[s.label, default: 0] += 1 }
        // A section created but never tracked yet is still a section: it has
        // to appear in the picker, or "New section" would look like it did
        // nothing. Zero runs keeps it behind everything already recorded.
        for f in folderMeta.freshSections where counts[f] == nil { counts[f] = 0 }
        let hidden = Set(categoryMeta.hidden)
        return counts.keys
            .filter { !hidden.contains($0) }
            .sorted { a, b in
                let ca = counts[a, default: 0], cb = counts[b, default: 0]
                return ca == cb ? a.localizedCaseInsensitiveCompare(b) == .orderedAscending : ca > cb
            }
    }

    /// Labels the user removed from the picker. Their sessions still exist.
    var hiddenLabels: [String] {
        categoryMeta.hidden.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Take a category out of the picker. Sessions are untouched — this is
    /// the "keep the recorded time, drop the category" choice the spec asked
    /// to be told about.
    func hideCategory(_ label: String) {
        guard !categoryMeta.hidden.contains(label) else { return }
        categoryMeta.hidden.append(label)
        saveCategories()
    }

    func unhideCategory(_ label: String) {
        categoryMeta.hidden.removeAll { $0 == label }
        saveCategories()
    }

    func rate(for label: String) -> Double? { categoryMeta.rates[label] }

    func setRate(_ rate: Double?, for label: String) {
        if let rate, rate > 0 { categoryMeta.rates[label] = rate }
        else { categoryMeta.rates[label] = nil }
        saveCategories()
    }

    func loadCategories() {
        guard let data = try? Data(contentsOf: categoriesURL) else { return }
        let dec = JSONDecoder()
        if let m = try? dec.decode(CategoryMeta.self, from: data) { categoryMeta = m }
    }

    func saveCategories() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(categoryMeta) else { return }
        try? data.write(to: categoriesURL, options: .atomic)
    }

    // MARK: Folders — filing categories into sections
    //
    // Same contract as hiding a category: a folder is a drawer, not a
    // container for the data. Every mutation below touches folderMeta only,
    // and `allLabels` still comes straight from `sessions`, so a folder
    // operation cannot lose, hide or reorder recorded time.

    /// Folders in display order.
    var orderedFolders: [Folder] { folderMeta.ordered }

    func folderID(for label: String) -> UUID? { folderMeta.folderID(for: label) }

    func folderName(for label: String) -> String? { folderMeta.folderName(for: label) }

    func folder(_ id: UUID) -> Folder? { folderMeta.folder(id) }

    /// Labels filed in a folder. Includes categories with no sessions yet, so
    /// a freshly created folder is visible and can be filled.
    func labels(in folderID: UUID) -> [String] {
        let filed = Set(folderMeta.labels(in: folderID))
        // Union with the picker's ordering so a folder lists its known
        // categories most-used first, then any brand-new ones alphabetically.
        let known = allLabels.filter { filed.contains($0) }
        let fresh = filed.subtracting(known).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        return known + fresh
    }

    /// Categories filed nowhere. Drives the "Unfiled" section.
    var unfiledLabels: [String] { folderMeta.unfiled(all: allLabels) }

    @discardableResult
    func createFolder(named name: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Case-insensitive: "uni" and "Uni" are one folder, not two that look
        // identical in the menu. Only a LIVE folder claims the name — one worn
        // by an archived folder has been freed, so start a fresh folder
        // instead of quietly handing back the archived one.
        if let existing = folderMeta.liveFolder(named: trimmed) { return existing }
        let order = (folderMeta.folders.map(\.order).max() ?? -1) + 1
        let f = Folder(name: trimmed, order: order)
        folderMeta.folders.append(f)
        saveFolders()
        return f
    }

    /// Rename a folder. Returns false when another LIVE folder already wears
    /// the name: two live folders sharing one is how the menu turns into two
    /// identical rows. An archived folder doesn't block a name — it is out of
    /// the way, and the name is free.
    @discardableResult
    func renameFolder(_ id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let i = folderMeta.folders.firstIndex(where: { $0.id == id }) else { return false }
        let t = trimmed.lowercased()
        let taken = folderMeta.folders.contains {
            $0.id != id && !$0.archived && $0.name.lowercased() == t
        }
        guard !taken else { return false }
        folderMeta.folders[i].name = trimmed
        saveFolders()
        return true
    }

    /// Deleting a folder KEEPS every recorded session — its sections drop to
    /// Unfiled. This is the choice the spec asked to be told about, and it is
    /// also encoded in `FolderRules` so it reads as deliberate, not accidental.
    func deleteFolder(_ id: UUID) {
        folderMeta.folders.removeAll { $0.id == id }
        for (label, fid) in folderMeta.membership where fid == id {
            folderMeta.membership[label] = nil
        }
        // A section created inside the deleted folder is kept, not destroyed:
        // it just becomes unfiled. Deleting a container must not eat the
        // things the user typed into it.
        folderMeta.freshSections.removeAll { folderMeta.membership[$0] == id }
        saveFolders()
    }

    /// File a section into a folder, or pull it back out with `nil`.
    func moveCategory(_ label: String, toFolder id: UUID?) {
        if let id { folderMeta.membership[label] = id }
        else { folderMeta.membership[label] = nil }
        saveFolders()
        // §3: moving a section out can empty the folder it came from.
        pruneEmptyFolders()
    }

    func toggleFolderCollapse(_ id: UUID) {
        guard let i = folderMeta.folders.firstIndex(where: { $0.id == id }) else { return }
        folderMeta.folders[i].collapsed.toggle()
        saveFolders()
    }

    /// Set collapse state outright. The context menu says "Collapse" or
    /// "Expand" depending on what it will do, so it needs to SET a state
    /// rather than flip one blind.
    func setFolderCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard let i = folderMeta.folders.firstIndex(where: { $0.id == id }),
              folderMeta.folders[i].collapsed != collapsed else { return }
        folderMeta.folders[i].collapsed = collapsed
        saveFolders()
    }

    /// Unfiled is not a folder, so its collapse state is its own flag.
    func toggleUnfiledCollapse() {
        folderMeta.unfiledCollapsed.toggle()
        saveFolders()
    }

    /// Explicit, because "New section here" must unfold the pile to show the
    /// field — a toggle would fold it if it were already open.
    func setUnfiledCollapsed(_ collapsed: Bool) {
        guard folderMeta.unfiledCollapsed != collapsed else { return }
        folderMeta.unfiledCollapsed = collapsed
        saveFolders()
    }

    // MARK: Sections — the things time is recorded against
    //
    // A section is a name. Sessions point at the name, so creating and
    // deleting sections are filing operations that cannot reach recorded
    // time; RENAMING is the one exception and is documented on the function.

    /// True when a section of this name already exists — recorded or fresh.
    /// Case-insensitive, matching how folders are matched, so "EEE" and "eee"
    /// are one section rather than two that look identical.
    func sectionExists(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return false }
        if sessions.contains(where: { $0.label.lowercased() == t }) { return true }
        return folderMeta.freshSections.contains { $0.lowercased() == t }
    }

    /// The names worn by sections the browser is actually SHOWING.
    ///
    /// This answers a narrower question than `sectionExists`, and the
    /// difference is the whole point. `sectionExists` means "has this name ever
    /// been known" — it counts recorded sessions and archived items, because
    /// a rename must not fold one history into another. Uniqueness needs the
    /// narrow set: two LIVE sections may not share a name, but a name freed by
    /// delete or archive is free to reuse.
    ///
    /// Deleting a section hides its label and keeps the sessions; archiving
    /// keeps everything and marks it. Either way the name stops being live, so
    /// a fresh section may take it. Old sessions keep their own label — the
    /// new section is a fresh thing, not a resurrection.
    func liveSectionNames() -> Set<String> {
        // `unfiledLabels` already drops hidden and archived labels.
        var live = Set(unfiledLabels.map { $0.lowercased() })
        // Every key in `membership` is filed — assigning nil removes it — so
        // the keys are exactly the filed, live section names.
        for (label, _) in folderMeta.membership {
            guard !folderMeta.isSectionArchived(label) else { continue }
            live.insert(label.lowercased())
        }
        return live
    }

    /// Is this name free for a NEW section? Case-insensitive, like every other
    /// section lookup here, so "uni" and "Uni" are one section.
    func sectionNameIsFree(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return !liveSectionNames().contains(t.lowercased())
    }

    /// Create a section, optionally filing it straight into a folder. Returns
    /// the name to track, or nil when the name was empty.
    @discardableResult
    func createSection(_ name: String, inFolder folderID: UUID? = nil) -> String? {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // A LIVE name is one section, not two that look identical in the menu:
        // "New section: Work" on a day that already has Work just files it
        // rather than making a duplicate.
        if liveSectionNames().contains(t.lowercased()) {
            if let folderID { moveCategory(t, toFolder: folderID) }
            return t
        }
        // The name is free — never used, or freed by a delete or an archive.
        // Reclaim it as a FRESH section, which means clearing the marks that
        // were hiding it. `deleteSection` hides the label and keeps the
        // sessions, so without this the new section decodes fine and still
        // never appears: that was the reported bug. Old sessions keep their
        // own label either way; nothing is merged into the new one.
        //
        // A section's identity IS its name (there is no id), so reusing a freed
        // name necessarily reuses its archive slot. Noted as a consequence.
        reclaimSectionName(t)
        // §3: give up the filing slot(s) the freed name wore — membership
        // keys are exact strings, so the sweep is case-insensitive. A
        // caller that names a folder still gets one: that assignment
        // lands after this.
        let staleSlots = folderMeta.membership.keys.filter {
            $0.caseInsensitiveCompare(t) == .orderedSame
        }
        for key in staleSlots { folderMeta.membership[key] = nil }
        let alreadyFresh = folderMeta.freshSections.contains {
            $0.caseInsensitiveCompare(t) == .orderedSame
        }
        if !alreadyFresh { folderMeta.freshSections.append(t) }
        if let folderID { folderMeta.membership[t] = folderID }
        saveFolders()
        return t
    }

    /// Clear the hide and archive marks wearing a section name, so a reclaimed
    /// name can show up again. Sections are identified by name, so this is the
    /// price of reuse: the archived slot for that name is given up.
    func reclaimSectionName(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let hiddenBefore = categoryMeta.hidden.count
        categoryMeta.hidden.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
        if categoryMeta.hidden.count != hiddenBefore { saveCategories() }
        let archBefore = folderMeta.archivedSections.count
        folderMeta.archivedSections.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
        if folderMeta.archivedSections.count != archBefore { saveFolders() }
    }

    /// Rename a section. THE ONE MIGRATION IN THE APP: a section's name is the
    /// only link between a recorded session and the thing it was recorded for,
    /// so every session wearing the old name is relabelled. Ids, timestamps,
    /// durations, notes and the count are untouched — the selftest asserts the
    /// total is bit-identical before and after. Rates and the picker's hidden
    /// list are keyed by name too, so they follow the section.
    @discardableResult
    func renameSection(_ old: String, to newRaw: String) -> Bool {
        let new = newRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return false }
        // One name, one section. Folding two sections together by renaming one
        // onto the other would silently merge their histories, so it is
        // refused and the field stays open.
        guard !sectionExists(new) else { return false }

        let countBefore = sessions.count
        let totalBefore = sessions.reduce(0) { $0 + $1.durationSec }

        for i in sessions.indices where sessions[i].label == old { sessions[i].label = new }
        folderMeta.renameSection(old, to: new)
        if let r = categoryMeta.rates.removeValue(forKey: old) { categoryMeta.rates[new] = r }
        if let h = categoryMeta.hidden.firstIndex(of: old) { categoryMeta.hidden[h] = new }
        // A session that is running right now follows its section.
        if activeLabel == old { activeLabel = new }

        historyCache = nil
        folderGroupCache = nil
        save(); saveCategories(); saveFolders()

        precondition(sessions.count == countBefore, "a relabel changed the session count")
        precondition(sessions.reduce(0) { $0 + $1.durationSec } == totalBefore,
                     "a relabel changed recorded time")
        return true
    }

    /// Delete a section: out of every folder and out of the picker. Its
    /// recorded sessions stay — the history and the reports both read
    /// `sessions`, never the filing state, so the time is still there.
    func deleteSection(_ label: String) {
        folderMeta.removeSection(label)
        saveFolders()
        hideCategory(label)
        // §3: that section may have been its folder's last.
        pruneEmptyFolders()
    }

    /// §3 — a folder with no sections cannot exist.
    ///
    /// The spec offered two ways to guarantee this: create a folder only when
    /// its first section arrives, or delete the folder when its last section
    /// goes. BOTH are here, because either alone leaves a hole: creation-only
    /// still lets a delete orphan an empty folder, and delete-only still lets
    /// a bare "New folder" create one. Pruning after every edit that could
    /// empty a folder makes the state unreachable rather than merely hidden,
    /// which is what "no empty folder state visible" actually needs.
    ///
    /// Folders with recorded sessions are never touched — a folder goes only
    /// when it holds no sections at all, and its sessions live in
    /// `sessions.json` independently of where they were filed.
    func pruneEmptyFolders() {
        // Archived sections still count as content: archiving a folder's last
        // section must park the folder, not delete it.
        let empty = folderMeta.folders.filter { f in
            !f.archived && folderMeta.rawLabels(in: f.id).isEmpty
        }.map(\.id)
        guard !empty.isEmpty else { return }
        folderMeta.folders.removeAll { empty.contains($0.id) }
        saveFolders()
    }

    // MARK: Archive (§1/§2)
    //
    // Archive hides; delete forgets. Both keep recorded sessions: a session is
    // a row in sessions.json carrying its own label, and nothing here rewrites
    // history. That is the choice the spec asked to have noted — deleting a
    // folder or section removes the CONTAINER and its filing, never the time
    // already recorded under it, so the history view and the forest keep
    // showing those days afterwards.

    var archivedFolders: [Folder] { folderMeta.archivedFolders }
    var archivedSectionNames: [String] { folderMeta.archivedSections }

    func isFolderArchived(_ id: UUID) -> Bool { folderMeta.isArchived(id) }

    func isSectionArchived(_ label: String) -> Bool { folderMeta.isSectionArchived(label) }

    func setFolderArchived(_ id: UUID, _ archived: Bool) {
        folderMeta.setFolderArchived(id, archived)
        saveFolders()
    }

    func setSectionArchived(_ label: String, _ archived: Bool) {
        folderMeta.setSectionArchived(label, archived)
        saveFolders()
    }

    // MARK: Favourites
    //
    // A star is filing state and nothing more: it sorts a section toward the
    // top of its list and draws a marker beside it. It never touches a recorded
    // session, which is why it lives in folders.json next to `membership`
    // rather than in sessions.json.

    var favouriteSectionNames: [String] { folderMeta.favouriteSections }

    func isSectionFavourite(_ label: String) -> Bool { folderMeta.isSectionFavourite(label) }

    func setSectionFavourite(_ label: String, _ favourite: Bool) {
        folderMeta.setSectionFavourite(label, favourite)
        saveFolders()
    }

    /// Flip a section's star. Returns the new state so the caller can label the
    /// menu row without reading the store a second time.
    @discardableResult
    func toggleSectionFavourite(_ label: String) -> Bool {
        let next = !folderMeta.isSectionFavourite(label)
        setSectionFavourite(label, next)
        return next
    }

    /// The given labels with starred ones hoisted to the front, each group
    /// keeping the order it arrived in. Used by both the Unfiled list and a
    /// folder's contents, so a section reads the same wherever it appears.
    func favouritesFirst(_ labels: [String]) -> [String] {
        let starred = labels.filter { folderMeta.isSectionFavourite($0) }
        let rest = labels.filter { !folderMeta.isSectionFavourite($0) }
        return starred + rest
    }

    /// Remove a folder for good. Its sections survive as unfiled when they have
    /// recorded time, and are forgotten when they were never used.
    func permanentlyDeleteFolder(_ id: UUID) {
        folderMeta.forgetFolder(id)
        saveFolders()
    }

    /// Remove a section for good. Recorded sessions keep their label.
    func permanentlyDeleteSection(_ label: String) {
        let match = folderMeta.archivedSections.first {
            $0.caseInsensitiveCompare(label) == .orderedSame
        } ?? label
        folderMeta.forgetSection(match)
        saveFolders()
        hideCategory(match)
    }

    /// Everything recorded under a section, newest first — the archive view's
    /// "what was recorded here" list.
    func sessions(forSection label: String) -> [FocusSession] {
        sessions.filter { $0.label.caseInsensitiveCompare(label) == .orderedSame }
            .sorted { $0.start > $1.start }
    }

    /// Everything recorded under a folder: its sections' sessions plus any
    /// orphaned session still carrying the folder's own name.
    func sessions(inFolder id: UUID) -> [FocusSession] {
        guard let folder = folderMeta.folder(id) else { return [] }
        var names = Set(folderMeta.labels(in: id))
        names.insert(folder.name)
        return sessions.filter { names.contains($0.label) }.sorted { $0.start > $1.start }
    }

    func recordedSec(forSection label: String) -> Int {
        sessions(forSection: label).reduce(0) { $0 + $1.durationSec }
    }

    func recordedSec(forFolder id: UUID) -> Int {
        sessions(inFolder: id).reduce(0) { $0 + $1.durationSec }
    }

    /// A folder's default section: the one with the most recorded time in it,
    /// so the folder's Start button does the obvious thing; alphabetical first
    /// for a folder that has never been used; nil when it is empty — that is
    /// the "ask which" case, and the caller offers a New section instead.
    func defaultSection(in folderID: UUID) -> String? {
        let secs = labels(in: folderID)
        guard !secs.isEmpty else { return nil }
        var mins: [String: Int] = [:]
        for s in sessions where folderMeta.folderID(for: s.label) == folderID {
            mins[s.label, default: 0] += s.durationSec
        }
        return secs.sorted { a, b in
            let ma = mins[a] ?? 0, mb = mins[b] ?? 0
            if ma != mb { return ma > mb }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }.first
    }

    // MARK: One-time migration — the pre-folder categories

    /// The build that introduced folders filed every category that existed
    /// before it into a real "Uncategorised" folder, so the menu opens on a
    /// structure you can see and edit rather than an invisible pile. Guarded
    /// by `filedUncategorised`, which is why it runs once: delete the folder
    /// afterwards and it stays deleted across launches. Sessions are only ever
    /// read here — filing is the whole operation.
    func fileUncategorisedIfNeeded() {
        guard !folderMeta.filedUncategorised else { return }
        let existing = allLabels
        // Nothing to file YET — do not burn the one-time flag on an empty
        // store, or a user whose first session comes later would never see
        // their categories gathered. The flag is spent only when there was
        // something to gather.
        guard !existing.isEmpty else { return }
        folderMeta.filedUncategorised = true
        let f = createFolder(named: FolderRules.uncategorisedName)
        guard let f else { saveFolders(); return }
        for label in existing where folderMeta.membership[label] == nil {
            folderMeta.membership[label] = f.id
        }
        saveFolders()
    }

    func loadFolders() {
        guard let data = try? Data(contentsOf: foldersURL) else { return }
        let dec = JSONDecoder()
        if var m = try? dec.decode(FolderMeta.self, from: data) {
            // Drop membership pointing at a folder that no longer exists, so
            // a hand-edited or truncated file degrades to "unfiled".
            let live = Set(m.folders.map(\.id))
            m.membership = m.membership.filter { live.contains($0.value) }
            folderMeta = m
            // §3: same philosophy as the filter above — a file that predates
            // this rule, or was hand-edited, may hold a folder with nothing in
            // it. Drop those on the way in so the empty state is never drawn.
            pruneEmptyFolders()
        }
    }

    func saveFolders() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(folderMeta) else { return }
        try? data.write(to: foldersURL, options: .atomic)
        // Any filing change can move a session between groups.
        folderGroupCache = nil
    }

    // MARK: Billable hours

    /// Earnings for one session: billable, and its category has a rate.
    func earnings(for s: FocusSession) -> Double {
        guard s.billable, let r = categoryMeta.rates[s.label] else { return 0 }
        return r * Double(s.durationSec) / 3600
    }

    var billableSec: Int { sessions.filter(\.billable).reduce(0) { $0 + $1.durationSec } }
    var totalEarnings: Double { sessions.reduce(0.0) { $0 + earnings(for: $1) } }

    // MARK: Reports — daily / weekly / monthly totals per category

    struct CategoryTotal: Identifiable {
        let label: String
        let sec: Int
        let billableSec: Int
        let earnings: Double
        var id: String { label }
        var hours: Double { Double(sec) / 3600 }
    }

    /// Per-category totals for a half-open range [from, to) — the
    /// daily/weekly/monthly report the Klokki-parity list asks for.
    func categoryTotals(from: Date, to: Date) -> [CategoryTotal] {
        var sec: [String: Int] = [:]
        var bsec: [String: Int] = [:]
        var earn: [String: Double] = [:]
        for s in sessions where s.start >= from && s.start < to {
            sec[s.label, default: 0] += s.durationSec
            if s.billable { bsec[s.label, default: 0] += s.durationSec }
            earn[s.label, default: 0] += earnings(for: s)
        }
        return sec.keys.map { label in
            CategoryTotal(label: label, sec: sec[label]!,
                          billableSec: bsec[label, default: 0], earnings: earn[label, default: 0])
        }
        .sorted { $0.sec > $1.sec }
    }

    var todayRange: (from: Date, to: Date) {
        let cal = Calendar.current
        let from = cal.startOfDay(for: Date())
        return (from, cal.date(byAdding: .day, value: 1, to: from) ?? from)
    }

    var monthRange: (from: Date, to: Date) {
        let cal = Calendar.current
        let from = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        return (from, cal.date(byAdding: .month, value: 1, to: from) ?? from)
    }

    // MARK: Editing a recorded session

    /// Change a session's label, time range, notes or billable flag.
    /// durationSec and the tree's growth stage are DERIVED from the new range,
    /// so the forest and the report can never disagree about how long a
    /// session was. A range that ends before it starts is clamped rather than
    /// stored negative — a tree with negative age is not a feature.
    func update(_ id: UUID,
                label: String? = nil,
                start: Date? = nil,
                end: Date? = nil,
                notes: String? = nil,
                billable: Bool? = nil) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        if let l = label { sessions[i].label = l.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let s = start { sessions[i].start = s }
        if let e = end   { sessions[i].end = e }
        if let n = notes { sessions[i].notes = n }
        if let b = billable { sessions[i].billable = b }

        if sessions[i].end < sessions[i].start { sessions[i].end = sessions[i].start }
        sessions[i].durationSec = max(0, Int(sessions[i].end.timeIntervalSince(sessions[i].start)))
        sessions[i].stage = Growth.stage(forMinutes: Double(sessions[i].durationSec) / 60)
        historyCache = nil          // count didn't change, contents did
        folderGroupCache = nil      // …and a new label can change its folder
        save()
    }

    /// Drop a session entirely. Only reachable from the edit sheet, which is
    /// why it says so — the picker's × never gets anywhere near this.
    func deleteSession(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        historyCache = nil
        folderGroupCache = nil
        save()
    }

    // MARK: History search

    /// Sessions matching a free-text query over label or notes, newest first.
    func search(_ query: String) -> [FocusSession] {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        let lc = t.lowercased()
        return sessions
            .filter { $0.label.lowercased().contains(lc) || $0.notes.lowercased().contains(lc) }
            .sorted { $0.start > $1.start }
    }

    // MARK: CSV export

    /// One row per session, stable column order so a spreadsheet keeps its
    /// columns. Plain RFC4180-ish quoting: a field is quoted when it holds a
    /// comma, a quote or a newline, and embedded quotes are doubled.
    func csvText() -> String { csvText(sessions: sessions) }

    /// §2: the same columns over any chosen rows — the export picker hands in
    /// the range and sections it built, so the format lives in one place.
    func csvText(sessions rows: [FocusSession]) -> String {
        func q(_ s: String) -> String {
            s.contains(",") || s.contains("\"") || s.contains("\n")
                ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                : s
        }
        let dayFmt = DateFormatter();  dayFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "HH:mm"

        var lines = ["date,start,end,duration_min,label,notes,billable,rate_per_hour,earnings"]
        for s in rows.sorted(by: { $0.start < $1.start }) {
            let rate = categoryMeta.rates[s.label]
            lines.append([
                dayFmt.string(from: s.start),
                timeFmt.string(from: s.start),
                timeFmt.string(from: s.end),
                String(s.durationSec / 60),
                q(s.label),
                q(s.notes),
                s.billable ? "yes" : "no",
                rate.map { String(format: "%.2f", $0) } ?? "",
                String(format: "%.2f", earnings(for: s)),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    func writeCSV(to url: URL) -> Bool {
        do {
            try csvText().write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    /// §2: write exactly the rows the export picker selected.
    @discardableResult
    func writeCSV(to url: URL, rows: [FocusSession]) -> Bool {
        do {
            try csvText(sessions: rows).write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode([FocusSession].self, from: data) {
            sessions = decoded
        }
    }

    func save() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Full time rundown

    /// One day's worth of sessions, newest day first. Lives here (not in the
    /// view) so the headless selftest can exercise the grouping without
    /// dragging SwiftUI into the test target.
    var allTimeSec: Int { sessions.reduce(0) { $0 + $1.durationSec } }

    /// Sessions grouped by calendar day, newest first.
    ///
    /// Memoised on the session *count* — the 1 Hz ticker republishes `now`
    /// every second, and re-bucketing months of sessions on each tick is the
    /// one way a "fast" history list turns slow. Counts only change when a
    /// session starts, stops or is discarded, which is exactly when a re-sort
    /// is owed.
    private var historyCache: (count: Int, days: [DayLog])?

    var dayLogs: [DayLog] {
        if let c = historyCache, c.count == sessions.count { return c.days }

        let cal = Calendar.current
        var buckets: [Date: [FocusSession]] = [:]
        for s in sessions {
            buckets[cal.startOfDay(for: s.start), default: []].append(s)
        }
        let days = buckets
            .map { DayLog(day: $0.key, sessions: $0.value.sorted { $0.start < $1.start }) }
            .sorted { $0.day > $1.day }

        historyCache = (sessions.count, days)
        return days
    }

    // MARK: Full rundown grouped by folder

    /// One folder's worth of the full rundown: its days, newest first.
    struct FolderDayGroup: Identifiable {
        let name: String
        let days: [DayLog]
        var totalSec: Int { days.reduce(0) { $0 + $1.totalSec } }
        var sessionCount: Int { days.reduce(0) { $0 + $1.sessions.count } }
        var id: String { name }
    }

    /// Where the "unfiled" pile is labelled, so history and menu agree.
    static let unfiledName = "Unfiled"

    /// Memoised exactly like `dayLogs`, and for the same reason: the 1 Hz
    /// ticker republishes `now` every second, so anything computed in a view
    /// body runs 60×/minute. `saveFolders()` clears this, which covers every
    /// mutation that can change a grouping (move, rename, delete, collapse).
    private var folderGroupCache: (count: Int, groups: [FolderDayGroup])?

    /// Every session filed under its folder, Unfiled last, folders in their
    /// own display order.
    var folderGroups: [FolderDayGroup] {
        if let c = folderGroupCache, c.count == sessions.count { return c.groups }

        let cal = Calendar.current
        var byFolder: [String: [Date: [FocusSession]]] = [:]
        for s in sessions {
            let name = folderName(for: s.label) ?? SessionStore.unfiledName
            byFolder[name, default: [:]][cal.startOfDay(for: s.start), default: []].append(s)
        }

        let orders = Dictionary(uniqueKeysWithValues: orderedFolders.map { ($0.name, $0.order) })
        let groups = byFolder.map { name, days in
            let logs = days
                .map { DayLog(day: $0.key, sessions: $0.value.sorted { $0.start < $1.start }) }
                .sorted { $0.day > $1.day }
            return FolderDayGroup(name: name, days: logs)
        }
        .sorted { a, b in
            let oa = orders[a.name], ob = orders[b.name]
            // Unfiled has no order, so it always sorts last.
            if oa == nil { return false }
            if ob == nil { return true }
            if oa != ob { return oa! < ob! }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        folderGroupCache = (sessions.count, groups)
        return groups
    }

    // MARK: - Per-day totals
    //
    // The history's day rows show a TOTAL per section and per folder, not
    // every session: sessions a minute long made the list noisy. The sessions
    // are still reachable — each section row expands to them — so nothing is
    // lost, only demoted one level.

    /// One section's contribution to a single day.
    struct DaySectionTotal: Identifiable {
        let label: String
        let sec: Int
        let sessions: [FocusSession]
        var id: String { label }
    }

    /// One folder's contribution to a single day. `sec` is the SUM of its
    /// sections, so the folder's number and the rows under it always agree —
    /// a roll-up that disagreed with its parts would be worse than no roll-up.
    struct DayFolderTotal: Identifiable {
        let name: String
        let sections: [DaySectionTotal]
        var sec: Int { sections.reduce(0) { $0 + $1.sec } }
        var sessionCount: Int { sections.reduce(0) { $0 + $1.sessions.count } }
        var id: String { name }
    }

    private var dayTotalsCache: (count: Int, map: [Date: [DayFolderTotal]])?

    /// A day's time rolled up by folder, then section. Folders keep their own
    /// display order with Unfiled last, exactly like `folderGroups`.
    func dayTotals(for day: Date) -> [DayFolderTotal] {
        let key = Calendar.current.startOfDay(for: day)
        if let c = dayTotalsCache, c.count == sessions.count {
            return c.map[key] ?? []
        }
        let map = buildDayTotals()
        dayTotalsCache = (sessions.count, map)
        return map[key] ?? []
    }

    private func buildDayTotals() -> [Date: [DayFolderTotal]] {
        let cal = Calendar.current
        let orders = Dictionary(uniqueKeysWithValues: orderedFolders.map { ($0.name, $0.order) })

        // day -> folder -> label -> sessions
        var nested: [Date: [String: [String: [FocusSession]]]] = [:]
        for s in sessions {
            let d = cal.startOfDay(for: s.start)
            let f = folderName(for: s.label) ?? SessionStore.unfiledName
            nested[d, default: [:]][f, default: [:]][s.label, default: []].append(s)
        }

        var out: [Date: [DayFolderTotal]] = [:]
        for (d, folders) in nested {
            out[d] = folders.map { name, byLabel in
                let sections = byLabel.map { label, ss in
                    DaySectionTotal(
                        label: label,
                        sec: ss.reduce(0) { $0 + $1.durationSec },
                        sessions: ss.sorted { $0.start < $1.start }
                    )
                }
                // Biggest first: the point of a total is to see where the day
                // went, and that is the top row.
                .sorted { a, b in
                    if a.sec != b.sec { return a.sec > b.sec }
                    return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
                }
                return DayFolderTotal(name: name, sections: sections)
            }
            .sorted { a, b in
                let oa = orders[a.name], ob = orders[b.name]
                // Unfiled has no order, so it sorts last, as everywhere else.
                if oa == nil { return false }
                if ob == nil { return true }
                if oa != ob { return oa! < ob! }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
        return out
    }

    // MARK: - Week scoping
    //
    // The forest and the history both default to the CURRENT week and nothing
    // else: last week's trees are gone from the forest view, and the history
    // opens on this week's days. Older weeks stay in `sessions` untouched —
    // they are simply not in the default view — and `weekStart(offset:)` below
    // is what makes them reachable again.
    //
    // These filter the memoised groupings rather than re-bucketing, so the
    // 1 Hz ticker still costs one array scan and no re-sort.

    /// Monday 00:00 of the week `offset` weeks from the current one.
    /// 0 is this week, -1 the week before, +1 next week.
    func weekStart(offset: Int) -> Date {
        guard offset != 0 else { return weekStart }
        // Seven whole days, not 7*86400 seconds: a DST change inside the span
        // would otherwise drift the boundary by an hour.
        return Calendar.current.date(byAdding: .day, value: offset * 7, to: weekStart)
            ?? weekStart
    }

    /// Allocated once; the history's week stepper rebuilds its label on every
    /// redraw, and a DateFormatter is not cheap to make.
    private static let weekFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    /// Human label for a week offset: "This week", "Last week", "2 weeks ago",
    /// or the Monday's date for anything further out.
    func weekLabel(offset: Int) -> String {
        switch offset {
        case 0:  return "This week"
        case -1: return "Last week"
        default:
            if offset < 0 { return "\(-offset) weeks ago" }
            return Self.weekFmt.string(from: weekStart(offset: offset))
        }
    }

    /// Day logs for one week only, newest day first.
    func dayLogs(inWeek offset: Int) -> [DayLog] {
        let start = weekStart(offset: offset)
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start
        return dayLogs.filter { $0.day >= start && $0.day < end }
    }

    /// Folder groups narrowed to one week, with folders that recorded nothing
    /// that week dropped out entirely.
    func folderGroups(inWeek offset: Int) -> [FolderDayGroup] {
        let start = weekStart(offset: offset)
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start
        return folderGroups.compactMap { g in
            let days = g.days.filter { $0.day >= start && $0.day < end }
            guard !days.isEmpty else { return nil }
            return FolderDayGroup(name: g.name, days: days)
        }
    }

    /// How many weeks back the store actually has data, so the history can
    /// disable "older" rather than stepping into an empty week.
    var oldestWeekOffset: Int {
        guard let first = sessions.map(\.start).min() else { return 0 }
        let days = Calendar.current.dateComponents([.day], from: first, to: weekStart).day ?? 0
        return -(max(days, 0) / 7)
    }

    // MARK: Demo seed (first launch only)

    /// Test seam: start a session with a stamped start time.
    ///
    /// `start(label:)` stamps `Date()`, which is right for the app and useless
    /// for testing rewind arithmetic. This sets the same published state the
    /// real path sets, so `rewind(to:)` is exercised exactly as it runs live.
    func rewindProbeStart(label: String, start: Date) {
        resetActive()
        activeStart = start
        activeLabel = label        // speciesActive is derived from the label
        startTicker()
    }

    /// Records a session that already finished. The live path is start()/stop()
    /// against the clock; this exists so the selftest can build a known history
    /// — a session last week and one this week — without waiting for a week.
    @discardableResult
    func recordPast(label: String, start: Date, durationSec: Int) -> FocusSession {
        let end = start.addingTimeInterval(TimeInterval(durationSec))
        let s = FocusSession(
            label: label,
            speciesRaw: TreeSpecies.autoFor(label: label).rawValue,
            start: start,
            end: end,
            durationSec: durationSec,
            stage: Growth.stage(forMinutes: Double(durationSec) / 60)
        )
        sessions.append(s)
        save()
        return s
    }

    /// Exposed (not private) so the selftest can exercise it.
    func seedDemoForest() {
        let cal = Calendar.current
        let ws = weekStart
        let today = cal.startOfDay(for: Date())
        let plan: [[(String, Int)]] = [
            [("Uni EEE", 95), ("Work", 50)],
            [("Uni EEE", 130), ("Side project", 35)],
            [("Sailing club", 80), ("Work", 45)],
            [("Uni EEE", 70), ("Work", 95), ("Side project", 40)],
            [("Sailing club", 55), ("Uni EEE", 110)],
            [("Side project", 65), ("Sailing club", 50)],
            [("Uni EEE", 45), ("Work", 30)],
        ]
        var out: [FocusSession] = []
        for day in 0..<7 {
            guard let dayStart = cal.date(byAdding: .day, value: day, to: ws) else { continue }
            if cal.startOfDay(for: dayStart) > today { break }   // no future trees
            var cursor = cal.date(byAdding: .hour, value: 9, to: dayStart)!
            for (label, mins) in plan[day] {
                let start = cursor
                let end = start.addingTimeInterval(TimeInterval(mins * 60))
                out.append(FocusSession(
                    label: label,
                    speciesRaw: TreeSpecies.autoFor(label: label).rawValue,
                    start: start,
                    end: end,
                    durationSec: mins * 60,
                    stage: Growth.stage(forMinutes: Double(mins))
                ))
                cursor = end.addingTimeInterval(25 * 60)
            }
        }
        sessions = out
        save()
    }
}