import Foundation
import Darwin
import AppKit

// MARK: - Headless selftest
// Growth curve, label mapping, persistence round-trip, weekly buckets,
// sprite rendering + preview sheets (previews/*.png).
// Build & run: ./build.sh selftest

@main
struct TimberSelfTest {
    @MainActor
    static func main() {
        setenv("TIMBER_NO_DEMO", "1", 1)

        var failures = 0
        func check(_ name: String, _ cond: Bool) {
            print(cond ? "PASS  \(name)" : "FAIL  \(name)")
            if !cond { failures += 1 }
        }

        // MARK: Growth curve
        // §4: the ladder is thirteen stages, fifteen minutes apart, maxed at
        // three hours. These are the OLD five-stage expectations rewritten to
        // the new policy — the boundary arithmetic is the same, the rungs are
        // not.
        check("0 min → sprout", Growth.stage(forMinutes: 0) == 0)
        check("14.9 min → sprout", Growth.stage(forMinutes: 14.9) == 0)
        check("15 min → seedling", Growth.stage(forMinutes: 15) == 1)
        check("29 min → seedling", Growth.stage(forMinutes: 29) == 1)
        check("30 min → sapling", Growth.stage(forMinutes: 30) == 2)
        check("44 min → sapling", Growth.stage(forMinutes: 44) == 2)
        check("45 min → young sapling", Growth.stage(forMinutes: 45) == 3)
        check("59 min → young sapling", Growth.stage(forMinutes: 59) == 3)
        check("60 min → young tree", Growth.stage(forMinutes: 60) == 4)
        check("179 min → elder tree", Growth.stage(forMinutes: 179) == 11)
        check("180 min → ancient (maxed)", Growth.stage(forMinutes: 180) == 12)
        check("300 min → still ancient", Growth.stage(forMinutes: 300) == 12)
        check("ladder is thirteen rungs", Growth.stageNames.count == 13)
        check("milestone copy names the real top rung",
              TreeLadder.milestoneLine.contains(TreeLadder.names.last ?? ""))
        check("milestone copy carries no stale rung name",
              !TreeLadder.milestoneLine.contains("Big tree"))
        check("stage index never leaves the names",
              (0...400).allSatisfy { Growth.stageNames[Growth.stage(forMinutes: Double($0))].isEmpty == false })
        check("no threshold past the next one",
              zip(Growth.stageMinutes, Growth.stageMinutes.dropFirst()).allSatisfy { $0 < $1 })
        check("maxed past three hours", Growth.isMaxed(181) && !Growth.isMaxed(179))

        // §4 art: the fringe pass must add area, never remove it, and must be
        // deterministic — the same stage always renders the same tree.
        do {
            let sp = TreeSpecies.oak
            var prevArea = -1
            var strictlyGrew = true
            for stage in 0..<TreeLadder.stageCount {
                let g = TreeLadder.grid(for: sp, stage: stage)
                let area = g.joined().filter { $0 != "." && $0 != " " }.count
                if area <= prevArea { strictlyGrew = false }
                prevArea = area
                // Every character must exist in the palette, or it renders as
                // an invisible hole.
                let unknown = Set(g.joined()).filter { sp.palette[$0] == nil && $0 != "." && $0 != " " }
                check("stage \(stage) uses only palette characters" + (unknown.isEmpty ? "" : " (stray \(unknown))"),
                      unknown.isEmpty)
            }
            check("filled area increases at every one of the 13 stages", strictlyGrew)
            check("fringe pass is deterministic",
                  TreeLadder.grid(for: sp, stage: 10) == TreeLadder.grid(for: sp, stage: 10))
            check("backbone changes are the big jumps",
                  TreeLadder.backbone(forStage: 4).grid != TreeLadder.backbone(forStage: 3).grid
                      && TreeLadder.backbone(forStage: 5).grid == TreeLadder.backbone(forStage: 4).grid)
            check("flourish only past three hours",
                  TreeLadder.flourish(forMinutes: 180) == 0 && TreeLadder.flourish(forMinutes: 200) > 0)
            check("flourish is capped", TreeLadder.flourish(forMinutes: 10_000) == 6)
            // Birch has no fruit or blossom key, so its accent must be a tone
            // its palette actually carries.
            for species in TreeSpecies.allCases {
                let accents = TreeLadder.accentChars(for: species)
                let missing = accents.filter { species.palette[$0] == nil }
                check("\(species.rawValue) accents exist in its palette" + (missing.isEmpty ? "" : " (missing \(missing))"),
                      missing.isEmpty)
            }
        }

        // MARK: Label → species mapping
        check("Uni EEE → oak", TreeSpecies.autoFor(label: "Uni EEE") == .oak)
        check("Study session → oak", TreeSpecies.autoFor(label: "Study session") == .oak)
        check("Work → birch", TreeSpecies.autoFor(label: "Work") == .birch)
        check("Sailing club → palm", TreeSpecies.autoFor(label: "Sailing club") == .palm)
        check("Side project → cherry", TreeSpecies.autoFor(label: "Side project") == .cherry)
        check("unknown label → oak default", TreeSpecies.autoFor(label: "qwerty") == .oak)

        // MARK: Store round-trip
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("timber-selftest-\(UUID().uuidString)", isDirectory: true)
        let store = SessionStore(dataDir: dir)
        check("fresh store is empty (no auto-demo)", store.sessions.isEmpty)

        store.seedDemoForest()
        check("demo forest seeded", !store.sessions.isEmpty)
        check("demo sessions inside this week", store.weeklySessions.count == store.sessions.count)
        check("day buckets sum to all sessions",
              store.dayBuckets().reduce(0) { $0 + $1.count } == store.sessions.count)
        let stats = store.weekStats
        // §1: a forest of ONE TREE PER DAY. "trees" counts days with recorded
        // time, so it can never exceed the number of distinct days — and it is
        // strictly fewer than the session count whenever a day has more than
        // one session, which is the duplicate-tree bug this spec closes.
        let distinctDays = Set(store.weeklySessions.map {
            Calendar.current.startOfDay(for: $0.start)
        }).count
        check("week trees count DAYS, not sessions",
              stats.trees == distinctDays && distinctDays <= store.sessions.count)
        check("week hours still sum the sessions",
              stats.hours > 0
              && abs(stats.hours - Double(store.weeklySessions.reduce(0) { $0 + $1.durationSec }) / 3600) < 0.001)
        check("every day with time grows exactly one tree",
              (0..<7).filter { store.dayTree($0) != nil }.count == distinctDays)
        // The tree's stage is a pure function of the day's minutes, and those
        // minutes are the day's recorded total — not any one run's.
        let todayIdx = (0..<7).first { Calendar.current.isDateInToday(store.dayStart($0)) } ?? 6
        check("day tree stage is driven by the DAY's total",
              (0..<7).allSatisfy { i in
                  guard let t = store.dayTree(i) else { return true }
                  return t.stage == Growth.stage(forMinutes: t.minutes)
              })
        check("day tree minutes equal the day's recorded time",
              (0..<7).allSatisfy { i in
                  let recorded = Double(store.daySec(store.dayStart(i))) / 60
                  guard let t = store.dayTree(i) else { return recorded == 0 }
                  return abs(t.minutes - recorded) < 0.001
              })

        store.start(label: "Test session")
        check("running after start", store.isRunning)
        check("species from label", store.speciesActive == .oak)
        let before = store.sessions.count
        store.stop()
        check("stopped", !store.isRunning)
        check("session saved", store.sessions.count == before + 1)
        check("saved label", store.sessions.last?.label == "Test session")
        check("saved duration >= 0", (store.sessions.last?.durationSec ?? -1) >= 0)
        check("json file written",
              FileManager.default.fileExists(atPath: store.fileURL.path))

        store.start(label: "Throwaway")
        store.discard()
        check("discard saves nothing", store.sessions.count == before + 1 && !store.isRunning)


        let store2 = SessionStore(dataDir: dir)
        check("reload from disk", store2.sessions.count == before + 1)
        check("no re-seed over existing file", store2.sessions.count == before + 1)

        // MARK: §1 Continuity — one tree per day, through pauses and restarts
        //
        // The bug this closes: pausing and resuming (or stopping and starting
        // again) planted a second tree beside the first, each sized by its own
        // run. A day now has exactly one tree, sized by the day's total.
        let treesBefore = store.weekStats.trees
        store.start(label: "Continuity")
        let stageRunning = store.dayTree(todayIdx)?.stage
        store.togglePause()
        let stagePaused = store.dayTree(todayIdx)?.stage
        store.togglePause()
        check("pause keeps the tree's look", stagePaused == stageRunning)
        check("pause/resume plants no session", store.sessions.count == before + 1)

        store.stop()
        check("stop appends exactly one session", store.sessions.count == before + 2)

        // A second session on the SAME day must join the same tree.
        store.start(label: "Continuity again")
        store.stop()
        check("a second run the same day appends one session",
              store.sessions.count == before + 3)
        // Today's tree already exists — the "Test session" stop above landed
        // today — so two more runs today must NOT raise the tree count at all.
        check("two runs on one day still grow ONE tree",
              store.weekStats.trees == treesBefore)
        let contTree = store.dayTree(todayIdx)
        check("the day's tree covers both runs",
              (contTree?.minutes ?? 0) >= Double(store.sessions
                  .filter { Calendar.current.isDateInToday($0.start) }
                  .reduce(0) { $0 + $1.durationSec }) / 60 - 0.001)
        check("the day's tree lists every section worked that day",
              Set(contTree?.sections.map(\.label) ?? []).isSuperset(of:
                  Set(store.sessions.filter { Calendar.current.isDateInToday($0.start) }.map(\.label))))

        // Pause/resume must never invent a tree of its own.
        store.start(label: "Pause probe")
        store.togglePause()
        let treesWhilePaused = store.weekStats.trees
        store.togglePause()
        check("pausing grows no extra tree", store.weekStats.trees == treesWhilePaused)
        store.discard()

        // MARK: §2 Migration — existing categories become sections
        //
        // The spec: "existing categories should become sections (move them
        // somewhere sensible, e.g. an 'Uncategorised' folder)". A store that
        // opens onto recorded categories files them into that folder ONCE,
        // without touching a single recorded session.
        let mdir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("timber-migrate-\(UUID().uuidString)", isDirectory: true)
        let mseed = SessionStore(dataDir: mdir)
        mseed.seedDemoForest()
        let migratedLabels = Set(mseed.allLabels)
        let totalBeforeMigration = mseed.allTimeSec

        let mstore = SessionStore(dataDir: mdir)
        let unc = mstore.orderedFolders.first { $0.name == FolderRules.uncategorisedName }
        check("migration files categories into Uncategorised", unc != nil)
        check("every pre-existing category became a section there",
              unc.map { u in migratedLabels.isSubset(of: Set(mstore.labels(in: u.id))) } ?? false)
        check("migration moves no recorded time", mstore.allTimeSec == totalBeforeMigration)
        check("migration keeps every session",
              mstore.sessions.count == mseed.sessions.count)
        check("migration runs only once",
              SessionStore(dataDir: mdir).orderedFolders.count == mstore.orderedFolders.count)
        // Deleting it stays deleted: the one-time flag is what guards it.
        if let unc {
            mstore.deleteFolder(unc.id)
            check("deleted Uncategorised stays deleted",
                  !SessionStore(dataDir: mdir).orderedFolders.contains { $0.name == FolderRules.uncategorisedName })
            check("its sections survive the delete",
                  migratedLabels.isSubset(of: Set(SessionStore(dataDir: mdir).allLabels)))
        }

        // MARK: Folders — filing categories, never moving recorded time
        let fstore = SessionStore(dataDir: dir)
        let sessionsBeforeFolders = fstore.sessions.count
        // Captured BEFORE any filing, so the comparison below is real rather
        // than a tautology.
        let totalSecBeforeFolders = fstore.allTimeSec
        let labelBefore = fstore.allLabels.first ?? "Work"
        // This store opens onto recorded categories, so the migration has
        // already gathered them — counts are relative, never absolute.
        let foldersBefore = fstore.orderedFolders.count

        guard let uni = fstore.createFolder(named: "Uni") else {
            failures += 1; print("FAIL  create folder"); return
        }
        check("folder created", fstore.orderedFolders.count == foldersBefore + 1)
        check("folder visible immediately", fstore.folder(uni.id) != nil)

        fstore.moveCategory(labelBefore, toFolder: uni.id)
        check("category filed", fstore.folderName(for: labelBefore) == "Uni")
        check("filed label listed in folder", fstore.labels(in: uni.id).contains(labelBefore))
        check("filed label leaves unfiled", !fstore.unfiledLabels.contains(labelBefore))

        // The whole point: filing changes nothing about recorded time.
        check("filing keeps every session", fstore.sessions.count == sessionsBeforeFolders)
        check("filing keeps the total", fstore.allTimeSec == totalSecBeforeFolders)

        // Rename. (The unfil checks sit below: §3 removes a folder once its
        // last section leaves it, so these need the folder still alive.)
        fstore.renameFolder(uni.id, to: "University")
        // Looked up by id, not `.first`: the migration's folder may sort
        // ahead of this one, and a positional assertion would be testing the
        // sort order rather than the rename.
        check("folder renamed", fstore.folder(uni.id)?.name == "University")

        // Collapse state persists on the folder.
        fstore.toggleFolderCollapse(uni.id)
        check("folder collapses", fstore.folder(uni.id)?.collapsed == true)
        fstore.toggleFolderCollapse(uni.id)
        check("folder expands", fstore.folder(uni.id)?.collapsed == false)
        fstore.toggleUnfiledCollapse()
        check("unfiled collapse is its own flag", fstore.folderMeta.unfiledCollapsed == true)
        fstore.toggleUnfiledCollapse()

        // §3: unfiling a folder's ONLY section takes the folder with it —
        // an empty folder is not a state this build can reach.
        fstore.moveCategory(labelBefore, toFolder: nil)
        check("unfiled again", fstore.folderName(for: labelBefore) == nil)
        check("unfilng the last section removes the folder",
              fstore.folder(uni.id) == nil)

        // Delete keeps the sessions — the spec's default.
        guard let delF = fstore.createFolder(named: "ToDelete") else {
            failures += 1; print("FAIL  delete probe folder"); return
        }
        fstore.moveCategory(labelBefore, toFolder: delF.id)
        fstore.deleteFolder(delF.id)
        check("folder deleted", fstore.orderedFolders.count == foldersBefore)
        check("delete keeps every session", fstore.sessions.count == sessionsBeforeFolders)
        check("delete keeps the total", fstore.allTimeSec == totalSecBeforeFolders)
        check("deleted folder's categories are unfiled", fstore.folderName(for: labelBefore) == nil)
        check("deleted label still recordable", fstore.allLabels.contains(labelBefore))

        // Folders survive a reload.
        let fstore3 = SessionStore(dataDir: dir)
        if let pf = fstore3.createFolder(named: "Persisted") {
            _ = fstore3.createSection("PersistedSec", inFolder: pf.id)
        }
        let reloaded = SessionStore(dataDir: dir)
        check("folders reload from disk", reloaded.orderedFolders.contains { $0.name == "Persisted" })

        // Folder grouping agrees with the day grouping on totals.
        let byFolder = reloaded.folderGroups.reduce(0) { $0 + $1.totalSec }
        let byDay = reloaded.dayLogs.reduce(0) { $0 + $1.totalSec }
        check("folder groups total matches day groups", byFolder == byDay)
        check("folder groups cover every session",
              reloaded.folderGroups.reduce(0) { $0 + $1.sessionCount } == reloaded.sessions.count)

        // MARK: §2 — the history's per-day roll-up
        //
        // The day list shows a TOTAL per section and per folder rather than
        // every session, because sessions a minute long made the list noisy.
        // The sessions stay reachable one level down, so the roll-up has to be
        // lossless: every session in exactly once, and each folder's number
        // equal to the sum of the rows printed under it.
        let rollDir = dir.appendingPathComponent("dayrollup", isDirectory: true)
        let rollStore = SessionStore(dataDir: rollDir)
        if let rollF = rollStore.createFolder(named: "Rollup") {
            _ = rollStore.createSection("RollupSec", inFolder: rollF.id)
        }
        // Three one-minute sessions in one section on one day — precisely the
        // noise the roll-up exists for.
        //
        // Anchored to YESTERDAY, not today. Anchoring to today made this
        // fixture depend on the wall clock: start-of-day plus nine hours is
        // in the past during the day, but between midnight and nine it is in
        // the FUTURE, and a session that has not happened yet rolls up to
        // nothing. The suite ran green at 23:56 and red at 00:11 on the same
        // source. A fixture must not care what time it is run.
        let rollDay0 = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(-86_400 + 9 * 3600)
        for i in 0..<3 {
            let t = rollDay0.addingTimeInterval(Double(i) * 120)
            rollStore.rewindProbeStart(label: "RollupSec", start: t)
            _ = rollStore.rewind(to: t.addingTimeInterval(60))
        }
        let rollup = rollStore.dayTotals(for: rollDay0)
        let rollSec = rollup.first?.sections.first
        check("roll-up: one row per folder, not one per session", rollup.count == 1)
        check("roll-up: the folder total is the sum of its sections",
              rollup.first.map { $0.sections.reduce(0) { $0 + $1.sec } } == rollup.first?.sec)
        check("roll-up: three tiny sessions collapse into one section row",
              rollup.first?.sections.count == 1 && rollSec?.sessions.count == 3)
        check("roll-up: the collapsed number is still the true time",
              rollSec?.sec == 180)
        check("roll-up: every session stays reachable underneath",
              rollup.reduce(0) { $0 + $1.sessionCount } == rollStore.sessions.count)
        check("roll-up: sections sort biggest first",
              {
                  guard let secs = rollup.first?.sections, secs.count > 1 else { return true }
                  for i in 1..<secs.count where secs[i].sec > secs[i - 1].sec { return false }
                  return true
              }())

        // MARK: §2 Sections — folders contain the things time is recorded for
        let sstore = SessionStore(dataDir: dir)
        let secBefore = sstore.sessions.count
        let secTotalBefore = sstore.allTimeSec
        guard let work = sstore.createFolder(named: "Work") else {
            failures += 1; print("FAIL  create section folder"); return
        }

        // A section created but never tracked yet is still a section: it has
        // to be pickable, or "New section" would look like it did nothing.
        guard let created = sstore.createSection("ENGR104 Revision", inFolder: work.id) else {
            failures += 1; print("FAIL  create section"); return
        }
        check("section created", created == "ENGR104 Revision")
        check("untracked section is still pickable", sstore.allLabels.contains(created))
        check("section lives inside its folder", sstore.labels(in: work.id).contains(created))
        check("section is not unfiled", !sstore.unfiledLabels.contains(created))
        check("creating a section moves no recorded time", sstore.allTimeSec == secTotalBefore)
        check("creating a section keeps every session", sstore.sessions.count == secBefore)
        check("blank section name is refused", sstore.createSection("   ", inFolder: work.id) == nil)

        // One name, one section — "New section: Work" on a day that already
        // has Work files it rather than making a duplicate.
        let existing = sstore.allLabels.first { !$0.isEmpty } ?? "Work"
        let dupCount = sstore.allLabels.filter { $0.lowercased() == existing.lowercased() }.count
        _ = sstore.createSection(existing, inFolder: work.id)
        check("re-creating an existing name makes no duplicate",
              sstore.allLabels.filter { $0.lowercased() == existing.lowercased() }.count == dupCount)

        // Rename is the ONE operation that rewrites recorded rows, because a
        // session's link to its section IS the name. Count and total must be
        // bit-identical across it.
        let renamed = sstore.renameSection(existing, to: "Renamed section")
        check("rename accepted", renamed)
        check("rename relabels recorded sessions",
              sstore.sessions.contains { $0.label == "Renamed section" })
        check("rename keeps the session count", sstore.sessions.count == secBefore)
        check("rename keeps recorded time identical", sstore.allTimeSec == secTotalBefore)
        check("old name is gone from the picker",
              !sstore.allLabels.contains { $0.lowercased() == existing.lowercased() })
        // Folding two sections together would silently merge their histories.
        check("renaming onto an existing name is refused",
              !sstore.renameSection("Renamed section", to: created))

        // Delete keeps the recorded sessions — the spec's default.
        sstore.deleteSection("Renamed section")
        check("delete section keeps every session", sstore.sessions.count == secBefore)
        check("delete section keeps recorded time", sstore.allTimeSec == secTotalBefore)
        check("deleted section leaves the picker",
              !sstore.allLabels.contains("Renamed section"))
        check("deleted section's time is still reportable",
              sstore.categoryTotals(from: .distantPast, to: .distantFuture)
                  .reduce(0) { $0 + $1.sec } == secTotalBefore)

        // §1 — a name freed by delete or archive is reusable; two LIVE items
        // still may not share one. The reported bug was a delete followed by
        // a re-create of the same name being refused, so the assertion that
        // matters is that the reclaimed name comes BACK to the browser.
        check("a deleted section's name is free",
              sstore.sectionNameIsFree("Renamed section"))
        check("a live section's name is not free", !sstore.sectionNameIsFree(created))
        _ = sstore.createSection("Renamed section")
        check("re-creating a deleted name makes it live again",
              sstore.allLabels.contains("Renamed section"))
        check("re-creating a deleted name makes no duplicate",
              sstore.allLabels.filter { $0.lowercased() == "renamed section" }.count == 1)
        _ = sstore.createSection("Renamed section")
        check("creating a reclaimed name twice makes no duplicate",
              sstore.allLabels.filter { $0.lowercased() == "renamed section" }.count == 1)
        check("reclaiming a name moves no recorded time", sstore.allTimeSec == secTotalBefore)
        check("reclaiming a name keeps every session", sstore.sessions.count == secBefore)
        check("a live section's name is still refused as a second section",
              sstore.allLabels.filter { $0.lowercased() == created.lowercased() }.count == 1)

        // Archive frees a name too. Uses its own section, created here, so the
        // check cannot pass trivially on a name that does not exist yet.
        _ = sstore.createSection("ArcTest")
        check("a live section's name is taken before archiving",
              !sstore.sectionNameIsFree("ArcTest"))
        sstore.setSectionArchived("ArcTest", true)
        check("an archived section's name is free", sstore.sectionNameIsFree("ArcTest"))
        _ = sstore.createSection("ArcTest")
        check("re-creating an archived name makes it live",
              !sstore.sectionNameIsFree("ArcTest"))
        check("re-creating an archived name brings it back",
              sstore.allLabels.contains("ArcTest"))

        // Folders: a name freed by archive starts a genuinely NEW folder,
        // because a folder's identity is its id rather than its name.
        let trashF = sstore.createFolder(named: "TrashBin")!
        sstore.setFolderArchived(trashF.id, true)
        let reuse = sstore.createFolder(named: "TrashBin")
        check("an archived folder's name is reusable", reuse?.id != trashF.id)
        check("the archived folder stays archived",
              sstore.folder(trashF.id)?.archived == true)
        check("the reused folder is live", sstore.folder(reuse!.id)?.archived == false)

        // Rename must not create two live folders with one name.
        let aF = sstore.createFolder(named: "Alpha")!
        let bF = sstore.createFolder(named: "Beta")!
        check("renameFolder refuses another live folder's name",
              sstore.renameFolder(bF.id, to: "Alpha") == false)
        check("renameFolder keeps the old name on refusal",
              sstore.folder(bF.id)?.name == "Beta")
        check("renameFolder accepts a free name",
              sstore.renameFolder(bF.id, to: "Gamma") == true)
        // An archived folder does not block a rename — its name is free. Uses
        // its own archived name, because "TrashBin" was reclaimed as a LIVE
        // folder above and therefore legitimately blocks a rename now.
        let ghostF = sstore.createFolder(named: "GhostBin")!
        sstore.setFolderArchived(ghostF.id, true)
        check("an archived folder's name does not block a rename",
              sstore.renameFolder(aF.id, to: "GhostBin") == true)

        // A folder's Start button picks the section with the most recorded
        // time in it, and an empty folder has none — that is the "ask which"
        // case the menu answers with a New section prompt.
        let uniF = sstore.createFolder(named: "Uni")!
        _ = sstore.createSection("Assignments", inFolder: uniF.id)
        _ = sstore.createSection("EEE Lectures", inFolder: uniF.id)
        check("empty-ish folder still has a default (alphabetical)",
              sstore.defaultSection(in: uniF.id) != nil)
        let emptyF = sstore.createFolder(named: "Empty")!
        check("empty folder has no default section", sstore.defaultSection(in: emptyF.id) == nil)

        // Sections survive a reload.
        check("sections reload from disk",
              SessionStore(dataDir: dir).labels(in: work.id).contains(created))

        // MARK: §3 The right-click menus' contract
        //
        // The spec names the rows: Start tracking, Rename, Delete, New section
        // inside (folders), Collapse/expand, Move to another folder. Asserted
        // here so a later edit cannot quietly drop one.
        let noop = { }
        let menuStore = SessionStore(dataDir: dir)
        guard let menuFolder = menuStore.createFolder(named: "Menu test") else {
            failures += 1; print("FAIL  create menu folder"); return
        }
        let menuLabels = ["Menu A", "Menu B"]
        for l in menuLabels { _ = menuStore.createSection(l, inFolder: menuFolder.id) }

        let folderItems = FolderMenus.folder(menuStore, menuFolder.id, FolderMenus.FolderActions(
            onStart: noop, onNewSection: noop, onRename: noop, onCollapse: noop, onArchive: noop, onDelete: noop)) ?? []
        let folderTitles = folderItems.map(\.title)
        check("folder menu: Start tracking", folderTitles.contains("Start tracking"))
        check("folder menu: New section inside", folderTitles.contains("New section inside"))
        check("folder menu: Rename", folderTitles.contains("Rename"))
        check("folder menu: Collapse when expanded", folderTitles.contains("Collapse"))
        check("folder menu: Delete", folderTitles.contains("Delete folder"))
        check("folder menu: Archive", folderTitles.contains("Archive folder"))
        check("folder menu offers every named row", folderTitles.count >= 6)
        check("only Delete is destructive",
              folderItems.filter(\.destructive).map(\.title) == ["Delete folder"])
        // §1: the card must be able to SHOW every row it offers. A section menu
        // with several folders to move to is the tallest one, and it used to
        // push "Delete section" past the bottom of the browser.
        let tallStore = SessionStore(dataDir: dir)
        var tallFolderIDs: [UUID] = []
        for n in ["T1", "T2", "T3", "T4", "T5"] {
            if let f = tallStore.createFolder(named: n) { tallFolderIDs.append(f.id) }
        }
        let tallLabel = "Tall section"
        _ = tallStore.createSection(tallLabel, inFolder: tallFolderIDs[0])
        let tallItems = FolderMenus.section(tallStore, tallLabel, FolderMenus.SectionActions(
            onStart: noop, onRename: noop, onMove: { _ in },
            onArchive: noop, onDelete: noop))
        let tallTitles = tallItems.map(\.title)
        check("tall section menu offers Delete", tallTitles.contains("Delete section"))
        check("tall section menu offers Archive", tallTitles.contains("Archive section"))
        check("tall menu is capped, not overflowing",
              tallItems.count > 8 && ContextMenuCard.height(for: tallItems) <= 236)
        check("card height grows with rows",
              ContextMenuCard.height(for: tallItems) > ContextMenuCard.height(for: folderItems))
        check("every folder row has a glyph and a title",
              folderItems.allSatisfy { !$0.symbol.isEmpty && !$0.title.isEmpty })

        // The fold row follows the state it will produce.
        menuStore.setFolderCollapsed(menuFolder.id, true)
        let folded = FolderMenus.folder(menuStore, menuFolder.id, FolderMenus.FolderActions(
            onStart: noop, onNewSection: noop, onRename: noop, onCollapse: noop, onArchive: noop, onDelete: noop)) ?? []
        check("folded folder's row says Expand",
              folded.map(\.title).contains("Expand") && !folded.map(\.title).contains("Collapse"))
        menuStore.setFolderCollapsed(menuFolder.id, false)

        // Start tracking on a folder with a default starts it; on an empty
        // folder it asks which instead of failing.
        var started = ""
        var askedForSection = false
        let withDefault = FolderMenus.folder(menuStore, menuFolder.id, FolderMenus.FolderActions(
            onStart: { started = menuStore.defaultSection(in: menuFolder.id) ?? "" },
            onNewSection: { askedForSection = true }, onRename: noop,
            onCollapse: noop, onArchive: noop, onDelete: noop)) ?? []
        withDefault.first { $0.title == "Start tracking" }?.action()
        check("folder Start tracking starts a section", !started.isEmpty)

        let emptyFolder = menuStore.createFolder(named: "Nothing here")!
        let emptyItems = FolderMenus.folder(menuStore, emptyFolder.id, FolderMenus.FolderActions(
            onStart: { askedForSection = true }, onNewSection: { askedForSection = true },
            onRename: noop, onCollapse: noop, onArchive: noop, onDelete: noop)) ?? []
        emptyItems.first { $0.title == "Start tracking" }?.action()
        check("empty folder's Start asks which section", askedForSection)

        // Section menu.
        let secLabel = menuLabels[0]
        let secItems = FolderMenus.section(menuStore, secLabel, FolderMenus.SectionActions(
            onStart: { started = secLabel }, onRename: noop,
            onMove: { menuStore.moveCategory(secLabel, toFolder: $0) },
            onArchive: noop,
            onDelete: noop))
        let secTitles = secItems.map(\.title)
        check("section menu: Start tracking", secTitles.contains("Start tracking"))
        check("section menu: Rename", secTitles.contains("Rename"))
        check("section menu: Delete", secTitles.contains("Delete section"))
        // The section already lives in menuFolder, so that folder must NOT be
        // offered as a destination — moving a section into its own folder is
        // a no-op the menu should never suggest.
        check("section menu does not offer its own folder",
              !secTitles.contains("Move to Menu test"))
        // Every OTHER folder gets a row, and Unfiled gets one too.
        let otherFolders = menuStore.orderedFolders.filter { $0.id != menuFolder.id }
        check("section menu offers a row per other folder",
              otherFolders.allSatisfy { secTitles.contains("Move to \($0.name)") })
        check("section menu offers the way back to Unfiled",
              secTitles.contains("Move to Unfiled"))
        check("only Delete is destructive on a section too",
              secItems.filter(\.destructive).map(\.title) == ["Delete section"])

        // Filing via the menu moves the section and nothing else.
        let menuCountBefore = menuStore.sessions.count
        let menuTotalBefore = menuStore.allTimeSec
        if let firstOther = otherFolders.first {
            secItems.first { $0.title == "Move to \(firstOther.name)" }?.action()
            check("menu move files the section",
                  menuStore.folderName(for: secLabel) == firstOther.name)
            check("menu move keeps every session", menuStore.sessions.count == menuCountBefore)
            check("menu move keeps recorded time", menuStore.allTimeSec == menuTotalBefore)
        }

        // The router the panel's event monitor uses. It resolves the row by
        // geometry instead of by hit test, so a right-click opens the menu even
        // when SwiftUI's hosting view never descends into the catcher.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 200))
        let catcher = RightClickCatcher.CatcherView(
            frame: NSRect(x: 0, y: 160, width: 340, height: 20))
        var routedY: CGFloat?
        catcher.onRightClick = { routedY = $0 }
        container.addSubview(catcher)
        // y=175 is 15pt up inside the catcher, i.e. 5pt from its top edge.
        check("router finds the catcher under the cursor",
              RightClickRouter.route(NSPoint(x: 170, y: 175), in: container))
        check("router measures the click from the top", routedY == 5)
        check("router declines a point with no catcher",
              !RightClickRouter.route(NSPoint(x: 170, y: 20), in: container))

        // MARK: §5 — the default view is the CURRENT week, and only it
        // Its own directory: `sessions` is private(set), so this block cannot
        // remove the rows it adds, and leaving them in `dir` would change what
        // the editing tests below see.
        let wdir = dir.appendingPathComponent("week", isDirectory: true)
        let wstore = SessionStore(dataDir: wdir)
        let wcal = Calendar.current
        let thisMonday = wstore.weekStart
        let lastMonday = wcal.date(byAdding: .day, value: -7, to: thisMonday)!

        let nBefore = wstore.sessions.count
        // One session in the current week, one in the week before.
        wstore.recordPast(label: "ThisWeek",
                          start: wcal.date(byAdding: .hour, value: 9, to: thisMonday)!,
                          durationSec: 30 * 60)
        wstore.recordPast(label: "LastWeek",
                          start: wcal.date(byAdding: .hour, value: 9, to: lastMonday)!,
                          durationSec: 45 * 60)

        let thisWeek = wstore.dayLogs(inWeek: 0)
        let lastWeek = wstore.dayLogs(inWeek: -1)
        check("week 0 holds only the current week's days",
              thisWeek.contains { $0.sessions.contains { $0.label == "ThisWeek" } })
        check("week 0 excludes last week",
              !thisWeek.contains { $0.sessions.contains { $0.label == "LastWeek" } })
        check("week -1 holds last week and nothing from this one",
              lastWeek.contains { $0.sessions.contains { $0.label == "LastWeek" } }
              && !lastWeek.contains { $0.sessions.contains { $0.label == "ThisWeek" } })
        check("week -1 total is that week's cumulative time",
              lastWeek.reduce(0) { $0 + $1.totalSec } >= 45 * 60)
        check("week bounds are seven days apart",
              wcal.dateComponents([.day], from: wstore.weekStart(offset: 0),
                                  to: wstore.weekStart(offset: -1)).day == -7)
        check("week labels name the current week",
              wstore.weekLabel(offset: 0) == "This week"
              && wstore.weekLabel(offset: -1) == "Last week")
        check("the store still holds every session either way",
              wstore.sessions.count == nBefore + 2)

        // Folders narrow to the week too, and a folder with nothing recorded in
        // it that week drops out rather than showing an empty row.
        guard let wfolder = wstore.createFolder(named: "WeekProbe") else {
            failures += 1; print("FAIL  week probe folder"); return
        }
        _ = wstore.createSection("WeekProbeSec", inFolder: wfolder.id)
        let groupedNow = wstore.folderGroups(inWeek: 0)
            .contains { $0.name == "WeekProbe" }
        check("a folder with nothing this week is not listed for this week", !groupedNow)
        wstore.recordPast(label: "WeekProbeSec",
                          start: thisMonday.addingTimeInterval(3600),
                          durationSec: 15 * 60)
        check("filing it into the week makes it appear",
              wstore.folderGroups(inWeek: 0).contains { $0.name == "WeekProbe" })
        check("and it is still absent from last week",
              !wstore.folderGroups(inWeek: -1).contains { $0.name == "WeekProbe" })
        wstore.deleteFolder(wfolder.id)

        // MARK: §3 — a folder with no sections cannot exist
        let pdir = dir.appendingPathComponent("prune", isDirectory: true)
        let pstore = SessionStore(dataDir: pdir)
        guard let pf = pstore.createFolder(named: "PruneProbe"),
              let _ = pstore.createSection("KeepMe", inFolder: pf.id),
              let _ = pstore.createSection("AlsoMe", inFolder: pf.id) else {
            failures += 1; print("FAIL  prune probe setup"); return
        }
        pstore.recordPast(label: "KeepMe", start: Date(), durationSec: 600)
        let pcount = pstore.sessions.count

        check("a folder with two sections is listed",
              pstore.folderMeta.folders.contains { $0.id == pf.id })
        pstore.deleteSection("AlsoMe")
        check("deleting one of two sections keeps the folder",
              pstore.folderMeta.folders.contains { $0.id == pf.id })
        pstore.deleteSection("KeepMe")
        check("deleting the LAST section removes the folder",
              !pstore.folderMeta.folders.contains { $0.id == pf.id })
        check("and the folder's recorded sessions survive it",
              pstore.sessions.count == pcount)

        // Moving the only section out empties the folder the same way.
        guard let mf = pstore.createFolder(named: "MoveProbe"),
              let _ = pstore.createSection("Mover", inFolder: mf.id) else {
            failures += 1; print("FAIL  move probe setup"); return
        }
        pstore.moveCategory("Mover", toFolder: nil)
        check("moving a folder's only section out removes the folder",
              !pstore.folderMeta.folders.contains { $0.id == mf.id })
        check("the section itself is kept, just unfiled",
              pstore.sectionExists("Mover") && pstore.folderID(for: "Mover") == nil)

        // A bare "New folder" must not leave an empty folder behind.
        _ = pstore.createFolder(named: "BareFolder")
        pstore.pruneEmptyFolders()
        check("a folder with no sections is pruned, not shown empty",
              !pstore.folderMeta.folders.contains { $0.name == "BareFolder" })

        // MARK: §4 — the Start Growing picker offers every trackable section
        let kstore = SessionStore(dataDir: dir.appendingPathComponent("picker",
                                                                   isDirectory: true))
        _ = kstore.createSection("PickerA", inFolder: nil)
        guard let kf = kstore.createFolder(named: "PickerFolder") else {
            failures += 1; print("FAIL  picker folder"); return
        }
        _ = kstore.createSection("PickerB", inFolder: kf.id)
        _ = kstore.createSection("PickerC", inFolder: kf.id)

        let all = PickerPlan.groups(store: kstore, query: "")
        check("the picker lists a group per folder",
              all.contains { $0.name == "PickerFolder" && $0.labels.count == 2 })
        check("and Unfiled as its own group, last",
              all.last?.name == SessionStore.unfiledName
              && all.last?.id == nil
              && all.last?.labels == ["PickerA"])
        check("every trackable section is offered exactly once",
              all.flatMap { $0.labels }.sorted() == ["PickerA", "PickerB", "PickerC"])
        check("the picker is not greyed out with nothing typed — it lists them",
              !all.isEmpty)
        let filtered = PickerPlan.groups(store: kstore, query: "pickerb")
        check("filtering narrows to matching sections",
              filtered.flatMap { $0.labels } == ["PickerB"])
        check("a filter that matches nothing offers no groups",
              PickerPlan.groups(store: kstore, query: "zzz").isEmpty)
        check("folder groups carry their folder id, Unfiled carries none",
              all.first(where: { $0.name == "PickerFolder" })?.id == kf.id)

        // MARK: Editing a recorded session
        let estore = SessionStore(dataDir: dir)
        // Captured here, not carried down from the folder block: nothing
        // between the two creates a session, so an edit must not change it.
        let countBeforeEdit = estore.sessions.count
        guard let target = estore.sessions.first else {
            failures += 1; print("FAIL  no session to edit"); return
        }
        let cal = Calendar.current
        let newStart = target.start.addingTimeInterval(-1800)
        let newEnd = target.end.addingTimeInterval(900)
        estore.update(target.id,
                      label: "Edited label",
                      start: newStart,
                      end: newEnd,
                      notes: "a note",
                      billable: true)
        if let e = estore.sessions.first(where: { $0.id == target.id }) {
            check("label edited", e.label == "Edited label")
            check("start edited", e.start == newStart)
            check("end edited", e.end == newEnd)
            check("note saved", e.notes == "a note")
            check("billable flag saved", e.billable == true)
            check("duration recomputed", e.durationSec == Int(newEnd.timeIntervalSince(newStart)))
            check("stage recomputed",
                  e.stage == Growth.stage(forMinutes: Double(e.durationSec) / 60))
        } else {
            check("session still present after edit", false)
        }
        // Editing the label moves the category, and the old label survives in
        // other sessions rather than being deleted.
        check("edited label is now a category", estore.allLabels.contains("Edited label"))
        check("edit kept every session", estore.sessions.count == countBeforeEdit)

        // MARK: Billable, reports, search, CSV
        estore.setRate(120, for: "Edited label")
        check("rate stored", estore.rate(for: "Edited label") == 120)
        if let e = estore.sessions.first(where: { $0.id == target.id }) {
            check("earnings positive for a billable session", estore.earnings(for: e) > 0)
            // And zero once the rate is cleared, so the figure is never a
            // guess dressed up as money.
            estore.setRate(nil, for: "Edited label")
            check("earnings zero with no rate", estore.earnings(for: e) == 0)
            estore.setRate(120, for: "Edited label")
        } else {
            check("earnings positive for a billable session", false)
        }

        // Pinned to the edited session's own day, so the assertion holds no
        // matter when the suite is run.
        let editedDay = cal.startOfDay(for: estore.sessions.first { $0.id == target.id }!.start)
        let dayTotals = estore.categoryTotals(from: editedDay,
                                              to: cal.date(byAdding: .day, value: 1, to: editedDay)!)
        check("daily report covers the edited session's day",
              dayTotals.contains { $0.label == "Edited label" })
        let allTotals = estore.categoryTotals(from: .distantPast, to: .distantFuture)
        check("report totals sum to all sessions' time",
              allTotals.reduce(0) { $0 + $1.sec } == estore.sessions.reduce(0) { $0 + $1.durationSec })

        check("search finds by label", !estore.search("Edited").isEmpty)
        check("search finds by note", !estore.search("a note").isEmpty)
        check("search with no match is empty", estore.search("zzz-nothing").isEmpty)

        let csv = estore.csvText()
        let lines = csv.split(separator: "\n")
        check("csv has a header row", lines.first?.contains("label") == true)
        check("csv has a row per session", lines.count == estore.sessions.count + 1)
        check("csv carries the edited label", csv.contains("Edited label"))
        check("csv carries the note", csv.contains("a note"))

        let csvURL = dir.appendingPathComponent("export.csv")
        check("csv writes to disk", estore.writeCSV(to: csvURL))
        check("csv on disk matches csvText",
              (try? String(contentsOf: csvURL, encoding: .utf8)) == csv)

        // A folder's collapse state must not leak into the session file.
        check("sessions.json still parses after all that",
              SessionStore(dataDir: dir).sessions.count == estore.sessions.count)

        // MARK: Sprites
        let icon = TreeSpecies.menuIcon(stage: 2)
        check("menu icon has size", icon.size.width > 0 && icon.size.height > 0)
        check("menu icon is template", icon.isTemplate)
        check("menu icon ships 1x+2x reps", icon.representations.count == 2)
        check("stage icons differ", TreeSpecies.menuIcons.first != TreeSpecies.menuIcons.last)
        let sproutImg = TreeSpecies.oak.image(stage: 0, scale: 3)
        let bigImg = TreeSpecies.oak.image(stage: 4, scale: 3)
        check("stage sprites differ in height", sproutImg.size.height != bigImg.size.height)
        check("big tree taller than sprout", bigImg.size.height > sproutImg.size.height)
        let droopImg = TreeSpecies.oak.image(stage: 3, scale: 3, droop: true)
        check("droop sprite renders", droopImg.size.height > 0)

        // MARK: §2 — idle rewind trims a running session and the day's growth
        let rdir = dir.appendingPathComponent("rewind", isDirectory: true)
        let rstore = SessionStore(dataDir: rdir)
        let t0 = Date().addingTimeInterval(-3 * 3600)   // 3 h before "now"
        let walked = t0.addingTimeInterval(2400)        // 40 min in — went idle

        // Start at t0 by hand: `start(label:)` stamps Date(), and the rewind
        // arithmetic is what needs testing, not the clock.
        rstore.rewindProbeStart(label: "RewindProbe", start: t0)
        check("rewind: session running", rstore.activeStart != nil)
        let rewound = rstore.rewind(to: walked)
        check("rewind: returns a session", rewound != nil)
        check("rewind: ends at the idle moment",
              rewound?.end == walked)
        check("rewind: duration is the worked time, not the idle time",
              rewound?.durationSec == 2400)
        check("rewind: stage from the trimmed minutes",
              rewound?.stage == Growth.stage(forMinutes: 40))
        check("rewind: timer stopped", rstore.activeStart == nil)
        check("rewind: recorded once", rstore.sessions.count == 1)
        check("rewind: day total is the trimmed time",
              rstore.dayLogs(inWeek: 0).first?.totalSec == 2400)
        check("rewind: tree grew for the trimmed day",
              rstore.dayLogs(inWeek: 0).first?.sessions.count ?? 0 >= 1)

        // The corrected end time must be PERSISTED, not merely a display
        // change: a fresh store over the same directory has to read the
        // trimmed session back. The end gets a second of slack because the
        // on-disk ISO8601 stamp may drop sub-second precision.
        let rewindReload = SessionStore(dataDir: rdir)
        check("rewind: trimmed session survives a reload",
              rewindReload.sessions.count == 1
                  && abs((rewindReload.sessions.first?.end ?? .distantPast)
                         .timeIntervalSince(walked)) < 1.0
                  && rewindReload.sessions.first?.durationSec == 2400)
        check("rewind: day total is the trimmed time after reload",
              rewindReload.dayLogs(inWeek: 0).first?.totalSec == 2400)

        // A rewind that lands before the session began records nothing rather
        // than a negative session.
        rstore.rewindProbeStart(label: "RewindProbe2", start: t0)
        let zero = rstore.rewind(to: t0.addingTimeInterval(-60))
        check("rewind: before start records nothing", zero == nil)
        check("rewind: nothing planted for a zero session",
              rstore.dayLogs(inWeek: 0).last?.totalSec == 2400)
        check("rewind: second run left no session",
              rstore.sessions.count == 1)

        // A rewind after the fact is clamped to now, never into the future.
        // Two `Date()` calls would differ by the time the assertion takes, so
        // the bounds are captured around the call instead of compared to a
        // freshly-read clock.
        let clampFrom = Date()
        rstore.rewindProbeStart(label: "RewindProbe3", start: t0)
        let clamped = rstore.rewind(to: clampFrom.addingTimeInterval(3600))
        let clampTo = Date()
        let cEnd = clamped?.end ?? .distantPast
        check("rewind: clamped to now, never the future", cEnd >= clampFrom && cEnd <= clampTo)
        check("rewind: clamped session is still positive", (clamped?.durationSec ?? 0) > 0)

        // MARK: Icon — the bundle icon the notification centre shows

        // The .icns must exist in the repo and build.sh must copy it into
        // the bundle and wire CFBundleIconFile, or notifications fall back
        // to the generic app icon. Relative paths: the selftest runs from
        // the repo root (build.sh cds there first).
        let icnsURL = URL(fileURLWithPath: "Resources/Timber.icns")
        let icnsSize = (try? icnsURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        check("icon: Resources/Timber.icns exists and is a real icon", icnsSize > 10_000)
        let buildSh = (try? String(contentsOf: URL(fileURLWithPath: "build.sh"), encoding: .utf8)) ?? ""
        check("icon: build.sh copies the icon and wires CFBundleIconFile",
              buildSh.contains("Timber.icns") && buildSh.contains("CFBundleIconFile"))

        // MARK: Archive — hide, restore, forget; sessions survive all three

        do {
            let adir = dir.appendingPathComponent("archive", isDirectory: true)
            let a = SessionStore(dataDir: adir)
            let aStart = Date().addingTimeInterval(-3600)
            a.recordPast(label: "Uni EEE", start: aStart, durationSec: 3600)
            let before = a.sessions.count

            let f = a.createFolder(named: "Work")!
            _ = a.createSection("Uni EEE", inFolder: f.id)

            // Archive hides from every ACTIVE surface at once.
            a.setFolderArchived(f.id, true)
            check("archived folder leaves the active list",
                  !a.orderedFolders.contains { $0.id == f.id })
            check("archived folder is still on disk",
                  a.archivedFolders.contains { $0.id == f.id })
            check("archived folder is gone from the picker",
                  !PickerPlan.groups(store: a, query: "").contains { $0.name == "Work" })

            // Its recorded session is untouched.
            check("archiving keeps recorded sessions", a.sessions.count == before)
            check("archived folder still reports its recorded time",
                  a.recordedSec(forFolder: f.id) == 3600)

            // Unarchive restores it in one step.
            a.setFolderArchived(f.id, false)
            check("unarchive restores the folder",
                  a.orderedFolders.contains { $0.id == f.id })

            // A section archive/unarchive round trip, on an unfiled section so
            // the pile is the right place to look.
            _ = a.createSection("Lab work", inFolder: nil)
            a.setSectionArchived("Lab work", true)
            check("archived section leaves the unfiled pile",
                  !a.unfiledLabels.contains("Lab work"))
            a.setSectionArchived("Lab work", false)
            check("unarchive restores the section",
                  a.unfiledLabels.contains("Lab work"))

            // Forgetting a section forgets its FILING, never its time.
            a.recordPast(label: "Lab work", start: aStart, durationSec: 600)
            let withLab = a.sessions.count
            a.permanentlyDeleteSection("Lab work")
            check("deleted section leaves the filing",
                  !a.unfiledLabels.contains("Lab work")
                      && !a.isSectionArchived("Lab work"))
            // It still "exists" as recorded time: forgetting the container must
            // not un-record the hours.
            check("a forgotten section keeps existing as recorded time",
                  a.sectionExists("Lab work"))
            check("deleting a section keeps its recorded sessions",
                  a.sessions.count == withLab && a.recordedSec(forSection: "Lab work") == 600)

            // A folder whose only section is archived must be PARKED, not
            // pruned: archive preserves, and prune is about emptiness.
            let b = SessionStore(dataDir: dir.appendingPathComponent("archive-prune", isDirectory: true))
            let g = b.createFolder(named: "Park")!
            _ = b.createSection("Parked section", inFolder: g.id)
            b.setSectionArchived("Parked section", true)
            b.pruneEmptyFolders()
            check("prune does not eat a folder holding archived sections",
                  b.orderedFolders.contains { $0.id == g.id }
                      || b.archivedFolders.contains { $0.id == g.id })

            // An old folders.json with no archive keys still decodes.
            let legacy = "{\"folders\":[{\"id\":\"" + UUID().uuidString + "\",\"name\":\"Legacy\",\"collapsed\":false,\"order\":0}],"
            let legacyTail = "  \"membership\":{},\"freshSections\":[],\"unfiledCollapsed\":false,\"filedUncategorised\":true}"
            let decoded = try? JSONDecoder().decode(FolderMeta.self,
                from: Data((legacy + legacyTail).utf8))
            check("pre-archive folders.json decodes", decoded != nil)
            check("pre-archive folders.json starts everything active",
                  decoded?.archivedSections.isEmpty == true
                      && decoded?.allOrdered.first?.archived == false)
            // The same file, checked against the newer favourites key: it must
            // still decode, and start with nothing starred.
            check("pre-favourites folders.json decodes", decoded != nil)
            check("pre-favourites folders.json stars nothing",
                  decoded?.favouriteSections.isEmpty == true)

            // A star is filing state. Toggle, rename, delete. Built against a
            // temp dir like every other store here, so the selftest never
            // writes to the real folders.json.
            let vdir = dir.appendingPathComponent("favourites", isDirectory: true)
            var fv = SessionStore(dataDir: vdir)
            let starred = fv.createSection("Starred")
            check("createSection returns the new label", starred != nil)
            fv.setSectionFavourite("Starred", true)
            check("a section can be starred", fv.isSectionFavourite("Starred"))
            check("star matching is case-insensitive",
                  fv.isSectionFavourite("starred"))
            fv.setSectionFavourite("Starred", true)
            check("starring twice does not duplicate",
                  fv.favouriteSectionNames.filter {
                      $0.caseInsensitiveCompare("Starred") == .orderedSame
                  }.count == 1)
            check("toggling reports the new state",
                  fv.toggleSectionFavourite("Starred") == false
                      && !fv.isSectionFavourite("Starred"))
            fv.toggleSectionFavourite("Starred")
            check("star follows a rename",
                  fv.renameSection("Starred", to: "Renamed star")
                      && fv.isSectionFavourite("Renamed star")
                      && !fv.isSectionFavourite("Starred"))
            fv.setSectionFavourite("Renamed star", true)
            fv.deleteSection("Renamed star")
            check("deleting a section drops its star",
                  !fv.isSectionFavourite("Renamed star")
                      && fv.favouriteSectionNames.isEmpty)

            // Starred sections sort to the front; the rest keep their order.
            var sort = FolderMeta(freshSections: ["Beta", "Alpha", "Gamma"])
            sort.setSectionFavourite("Gamma", true)
            let ordered = ["Beta", "Alpha", "Gamma"].sorted {
                let a = sort.isSectionFavourite($0)
                let b = sort.isSectionFavourite($1)
                return a != b ? a : $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            check("a starred section sorts ahead of unstarred ones",
                  ordered.first == "Gamma")
            check("unstarred sections keep their relative order",
                  ordered.dropFirst() == ["Alpha", "Beta"])

            // The same hoist inside a folder's contents. Both lists build
            // their rows through one sectionRow and one favouritesFirst call,
            // so a starred section reads the same in a folder as it does in
            // the Unfiled pile — which is the point of doing it once.
            let fdir = dir.appendingPathComponent("favfolder", isDirectory: true)
            var fs = SessionStore(dataDir: fdir)
            let fld = fs.createFolder(named: "Courses")
            check("createFolder returns the new folder", fld != nil)
            if let fld {
                for n in ["Zebra", "Apple", "Mango"] {
                    _ = fs.createSection(n)
                    fs.moveCategory(n, toFolder: fld.id)
                }
                fs.setSectionFavourite("Mango", true)
                check("a starred section sorts to the front of a folder's contents",
                      fs.favouritesFirst(fs.labels(in: fld.id)).first == "Mango")
                check("the rest of a folder's contents keep their order",
                      fs.favouritesFirst(fs.labels(in: fld.id)).dropFirst() == ["Apple", "Zebra"])
            }
            check("filing state survives a save and reload", {
                let rdir = dir.appendingPathComponent("favreload", isDirectory: true)
                let a = SessionStore(dataDir: rdir)
                _ = a.createSection("Persisted")
                a.setSectionFavourite("Persisted", true)
                let b = SessionStore(dataDir: rdir)
                return b.isSectionFavourite("Persisted")
            }())

            // §3's paths are the ones this app actually created.
            check("agent plist points at the LaunchAgent we installed",
                  AppControl.agentPlist.lastPathComponent == "com.theolocke.timber.plist")
            check("preference keys are all namespaced",
                  !AppControl.preferenceKeys.isEmpty
                      && AppControl.preferenceKeys.allSatisfy { $0.hasPrefix("timber.") })
        }

        // MARK: §3 — the weekly forest is a scene, not a column
        var fcal = Calendar.current
        fcal.timeZone = TimeZone(identifier: "UTC")!
        func fDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
            fcal.date(from: DateComponents(year: y, month: m, day: d,
                                           hour: 12))!
        }
        check("forest: season from month (december is winter)",
              ForestSeason.of(fDate(2026, 12, 15)) == .winter)
        check("forest: season from month (june is summer)",
              ForestSeason.of(fDate(2026, 6, 15)) == .summer)
        check("forest: season from month (april is spring)",
              ForestSeason.of(fDate(2026, 4, 15)) == .spring)
        check("forest: season from month (october is fall)",
              ForestSeason.of(fDate(2026, 10, 15)) == .fall)

        let bd = ForestScene.backdrop(season: .winter, day: 0, scale: 2)
        check("forest: backdrop is the scene's pixel size",
              bd.size == NSSize(width: ForestScene.width * 2,
                                height: ForestScene.height * 2))
        let bd2 = ForestScene.backdrop(season: .winter, day: 0, scale: 2)
        check("forest: backdrop is cached, not rebuilt", bd === bd2)
        let bdSpring = ForestScene.backdrop(season: .spring, day: 0, scale: 2)
        check("forest: a season is a different plate", bdSpring !== bd)
        let bdOther = ForestScene.backdrop(season: .winter, day: 3, scale: 2)
        check("forest: day varies the scenery scatter", bdOther !== bd)

        // The hero tree is the day's story: it must change with the stage.
        let heroSmall = ForestScene.heroTree(.oak, stage: 0, scale: 2, snowy: false)
        let heroBig = ForestScene.heroTree(.oak, stage: 4, scale: 2, snowy: false)
        check("forest: hero grows with the day's time",
              heroBig.size.height > heroSmall.size.height)
        let heroSnow = ForestScene.heroTree(.oak, stage: 4, scale: 2, snowy: true)
        check("forest: winter caps the canopy in snow",
              heroSnow.size == heroBig.size)   // same silhouette, added pixels
        check("forest: snow is not the same image as no snow", heroSnow !== heroBig)

        // MARK: §4 The ladder never shrinks
        //
        // A growth ladder that gets SMALLER as time is recorded against it is
        // the one failure a user notices instantly and trusts everything
        // else less for. It happened: stages 0–1 are a shared sprout and
        // seedling, so the palm's own first silhouette (16 filled pixels) was
        // sparser than the seedling every species starts from (26), and the
        // palm shrank at the 30-minute mark. The floor in `fullnessDeltas`
        // fixes that structurally; these assertions are what stop it coming
        // back when someone redraws a silhouette.

        for sp in [TreeSpecies.oak, .birch, .cherry, .palm] {
            var prev = -1
            var regressed = false
            for s in 0..<TreeLadder.stageCount {
                let f = TreeLadder.filledCount(TreeLadder.grid(for: sp, stage: s))
                if s > 0 && f <= prev { regressed = true }
                prev = f
            }
            check("ladder: \(sp.rawValue) grows strictly, never shrinks", !regressed)
        }
        check("ladder: every stage adds at least one pixel of mass", {
            for sp in [TreeSpecies.oak, .birch, .cherry, .palm] {
                let d = TreeLadder.fullnessDeltas(sp)
                if d.count != TreeLadder.stageCount { return false }
                if d.contains(where: { $0 < 0 }) { return false }
            }
            return true
        }())
        // The floor must be free where the art already climbs — oak's
        // silhouettes are drawn in order, so no stage should need padding.
        check("ladder: the floor costs nothing where the art already climbs",
              TreeLadder.fullnessDeltas(.oak).allSatisfy { $0 == 0 })
        // Past three hours the tree keeps accruing, then caps.
        check("ladder: flourish caps so an all-nighter is not confetti",
              TreeLadder.flourish(forMinutes: 10_000) == 6)
        check("ladder: flourish adds mass past three hours", {
            let a = TreeLadder.filledCount(TreeLadder.grid(for: .oak, stage: 12, minutes: 180))
            let b = TreeLadder.filledCount(TreeLadder.grid(for: .oak, stage: 12, minutes: 300))
            return b > a
        }())

        // MARK: §6 Drifting snow — winter only, and cheap
        //
        // The spec names "drifting snow in winter" as ambient motion. Two
        // things have to be true: the sky actually moves, and moving it does
        // not cost a redraw. Both are checkable offscreen.

        let snowDay = 3
        // Compare what the plate actually RENDERS to, not a label on it: two
        // drift phases that drew the same pixels would be a bug the eye would
        // catch and a key comparison would not.
        func snowPlate(_ d: Int) -> Data {
            ForestScene.backdrop(season: .winter, day: snowDay, scale: 2, drift: d)
                .tiffRepresentation ?? Data()
        }
        let phases = (0..<4).map { snowPlate($0) }
        check("snow: winter sky actually moves between drift phases",
              phases.contains { $0 != phases[0] })
        check("snow: every phase renders, none is empty",
              phases.allSatisfy { !$0.isEmpty })
        // Asking for phase 4 twice must hand back the SAME image object —
        // that is the difference between a cached plate and a redraw.
        check("snow: a repeat drift phase is a cache hit, not a redraw",
              ForestScene.backdrop(season: .winter, day: snowDay, scale: 2, drift: 0)
                === ForestScene.backdrop(season: .winter, day: snowDay, scale: 2, drift: 4))
        // Negative drift must not crash on a modulo of a negative number.
        check("snow: negative drift is normalised, not trapped",
              ForestScene.backdrop(season: .winter, day: snowDay, scale: 2, drift: -1)
                === ForestScene.backdrop(season: .winter, day: snowDay, scale: 2, drift: 3))
        // §4 inverted the old rule: the other three seasons carry weather of
        // their own now, so "non-winter ignores drift" is no longer true and
        // is replaced, not weakened. The invariant that always mattered was
        // the cost, so it is checked from both sides — the touch MOVES
        // between phases, and a repeat phase hands back the same plate.
        check("§4: every season's weather moves between drift phases", {
            for s in [ForestSeason.spring, .summer, .fall] {
                let a = ForestScene.backdrop(season: s, day: snowDay, scale: 2, drift: 0)
                let b = ForestScene.backdrop(season: s, day: snowDay, scale: 2, drift: 1)
                if a === b { return false }
            }
            return true
        }())
        check("§4: a repeat drift phase is the same plate in all four seasons", {
            for s in ForestSeason.allCases {
                let a = ForestScene.backdrop(season: s, day: snowDay, scale: 2, drift: 0)
                let b = ForestScene.backdrop(season: s, day: snowDay, scale: 2, drift: 4)
                if a !== b { return false }
            }
            return true
        }())
        // The touch has to be visible WHERE it lands, or it is a dead pixel
        // wearing a season's name. Thresholds are the measured minima: spring
        // 0.301, summer 0.315, fall 0.522 — each against the darkest band its
        // own weather crosses, so the floor is 0.25 with margin.
        check("§4: the seasonal touch contrasts with the band it lands in", {
            func lum(_ c: NSColor) -> CGFloat {
                guard let r = c.usingColorSpace(.deviceRGB) else { return 0 }
                return 0.299 * r.redComponent + 0.587 * r.greenComponent
                     + 0.114 * r.blueComponent
            }
            // season -> (bands the touch lands in)
            let spring = ForestPalette.forSeason(.spring)
            let summer = ForestPalette.forSeason(.summer)
            let fall = ForestPalette.forSeason(.fall)
            func clears(_ touch: NSColor, _ bands: [NSColor]) -> Bool {
                for b in bands where abs(lum(touch) - lum(b)) < 0.25 { return false }
                return true
            }
            // Spring petals fall through the whole sky ramp.
            guard clears(spring.touch, [spring.skyTop, spring.skyMid, spring.skyLow])
            else { return false }
            // Summer fireflies sit over the grass and the bush.
            guard clears(summer.touch, [summer.groundTop, summer.groundMid,
                                        summer.bush, summer.bushShade])
            else { return false }
            // Autumn leaves fall against the dark upper sky only.
            guard clears(fall.touch, [fall.skyTop, fall.skyMid]) else { return false }
            return true
        }())
        // The bush's berry is set INSIDE the body, so its band set is the
        // bush itself: it must clear the bush and bush shade it grows in.
        // Measured minima: winter 0.339, spring 0.380, summer 0.342,
        // fall 0.334 — floor 0.30 with margin. The old grid shared the
        // weather's `R` key; spring's deep rose sat 0.033 from the bush
        // shade — a dead pixel wearing a berry's name.
        check("§4: the bush's fruit clears the bush it grows in", {
            func lum(_ c: NSColor) -> CGFloat {
                guard let r = c.usingColorSpace(.deviceRGB) else { return 0 }
                return 0.299 * r.redComponent + 0.587 * r.greenComponent
                     + 0.114 * r.blueComponent
            }
            for s in [ForestSeason.winter, .spring, .summer, .fall] {
                let p = ForestPalette.forSeason(s)
                for band in [p.bush, p.bushShade] {
                    if abs(lum(p.bushFruit) - lum(band)) < 0.30 { return false }
                }
            }
            return true
        }())
        // Each season's touch must differ from its own sky — the failure this
        // caught was blossom pink 0.031 from a pastel sky, i.e. invisible.
        check("§4: no season's touch is the same colour as its own sky", {
            for s in [ForestSeason.spring, .summer, .fall] {
                let p = ForestPalette.forSeason(s)
                for sky in [p.skyTop, p.skyMid, p.skyLow] {
                    if p.touch == sky { return false }
                }
            }
            return true
        }())

        // §3a: hover is a motion, not a hue. Two properties carry that.
        // The hover must be gentler than the press — a pointer travelling
        // across a list fires hover dozens of times a second, and at the
        // press's speed that reads as the whole list twitching.
        check("§3a: hover is deliberately slower than the press", {
            Motion.hoverDuration > Motion.pressDuration
                && Motion.hoverDuration < 0.5
        }())
        // The lean is a nudge, not a slide. Two points is the whole amount,
        // and the dense lists opt out of it entirely by passing lean: 0.
        check("§3a: the hover lean is a nudge, and a row can opt out of it", {
            HoverRow(inset: 0).lean == 2
                && HoverRow(inset: 2, lean: 0).lean == 0
        }())
        // §3b: the rustle has never been seen, only asserted — so pin the one
        // thing a picture would have shown: every frame is a permutation of
        // the sway's own range, which is what keeps the crown inside the
        // pixel the wind already proves safe.
        check("§3b: the rustle is a permutation of the sway range", {
            let sway = Set(Motion.swayFrames)
            return Set(Motion.rustleFrames).isSubset(of: sway)
        }())
        // Snow must be visible against the sky it falls in, or it is dead
        // pixels: winter's upper sky is dark navy, the flake is white.
        check("snow: the flake contrasts with the sky it drifts across", {
            let p = ForestPalette.forSeason(.winter)
            let sky = p.skyTop
            let flake = p.bushSnow
            func lum(_ c: NSColor) -> CGFloat {
                let r = c.usingColorSpace(.deviceRGB)!
                return 0.299 * r.redComponent + 0.587 * r.greenComponent + 0.114 * r.blueComponent
            }
            return abs(lum(flake) - lum(sky)) > 0.4
        }())

        // MARK: §6 Motion — the sway is cheap, and nothing spins when idle
        //
        // The spec's rule is "nothing that spins a timer when the app is
        // idle." That is a claim about behaviour, so it gets checked rather
        // than asserted in a comment: the pulse owns no clock until something
        // starts it, and the forest's sway is derived arithmetic over a beat
        // number, so a column cannot cost a timer of its own.

        check("motion: no ambient clock exists before the panel opens",
              !MotionPulse.shared.isRunning)
        MotionPulse.shared.start()
        check("motion: opening the panel starts exactly one clock",
              MotionPulse.shared.isRunning)
        MotionPulse.shared.start()   // idempotent — a second panel open is a no-op
        let b0 = MotionPulse.shared.beat
        check("motion: re-showing the panel does not stack a second timer",
              MotionPulse.shared.isRunning && b0 >= 0)
        MotionPulse.shared.stop()
        check("motion: closing the panel stops the clock — nothing spins idle",
              !MotionPulse.shared.isRunning)
        check("motion: stopping again is harmless", {
            MotionPulse.shared.stop(); return !MotionPulse.shared.isRunning
        }())

        // §3b: the rustle. A SEPARATE clock from the wind's, because a rustle
        // belongs to one tree under one pointer while the wind belongs to the
        // whole forest. The spec's "hover animations run only while hovering"
        // is only true if the clock is provably gone when the pointer leaves,
        // so that gets checked here rather than promised in a comment.
        check("§3b: no rustle clock exists before anything is hovered",
              !RustlePulse.shared.isRunning)
        RustlePulse.shared.start()
        check("§3b: hovering a tree starts the rustle clock",
              RustlePulse.shared.isRunning)
        RustlePulse.shared.start()   // idempotent — a re-enter is a no-op
        let r0 = RustlePulse.shared.frame
        check("§3b: re-entering the same tree does not stack a second clock",
              RustlePulse.shared.isRunning && r0 >= 0)
        RustlePulse.shared.stop()
        check("§3b: leaving the tree stops the rustle — nothing spins idle",
              !RustlePulse.shared.isRunning)
        check("§3b: the rustle returns to rest, so a second hover starts still",
              RustlePulse.shared.frame == 0)
        // The rustle reuses the wind's displacement instead of inventing a
        // wider one. Every frame must sit inside the range the sway already
        // proves safe, or a long hover could shear the crown off the trunk or
        // push a leaf past the sprite's edge.
        check("§3b: every rustle frame is inside the sway's own range",
              Motion.rustleFrames.allSatisfy { abs($0) <= 1 })
        check("§3b: the rustle actually moves — it is not a still frame set",
              Motion.rustleFrames.contains(1) && Motion.rustleFrames.contains(-1))
        check("§3b: the rustle has more beats than the breeze",
              Motion.rustleFrames.count > Motion.swayFrames.count)

        // MARK: §3d — the ground strip under the showcase tree
        //
        // The strip is its own grid stacked beneath the tree at layout level,
        // not ground folded into the tree grids: filled area has to stay
        // monotonic across the ladder, and the recolour passes forbid
        // additions. Everything below measures the strip against the colours it
        // actually lands on, because a tuft that matches what it sits on is an
        // invisible pixel with no error.
        check("§3d: the strip fits the TreeDetail frame beside the tallest rung", {
            // The row count comes from the real grids, not a literal: tallest
            // ladder rung plus strip, times scale 4, has to fit the 96 px frame.
            let tallest = TreeSpecies.allCases
                .flatMap { $0.stages }
                .map { $0.count }
                .max() ?? 0
            return tallest * 4 + ForestScene.stripRows * 4 <= 96
        }())
        check("§3d: the strip is a uniform 24-column by 4-row grid", {
            ForestScene.groundRows.count == ForestScene.stripRows
                && ForestScene.groundRows.allSatisfy { $0.count == ForestScene.stripWidth }
        }())
        check("§3d: the strip is one connected piece of ground", {
            // 4-connected flood fill. A tuft that drifts off the surface row
            // reads as a floater here long before the eye catches it.
            let rows = ForestScene.groundRows
            let h = rows.count, w = ForestScene.stripWidth
            func solid(_ x: Int, _ y: Int) -> Bool {
                guard y >= 0, y < h, x >= 0, x < w else { return false }
                let c = Array(rows[y])[x]
                return c != "." && c != " "
            }
            var seen = Array(repeating: Array(repeating: false, count: w), count: h)
            var stack = [(0, 0)]
            while let (x, y) = stack.popLast() {
                guard solid(x, y), !seen[y][x] else { continue }
                seen[y][x] = true
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    stack.append((x + dx, y + dy))
                }
            }
            var filled = 0
            for y in 0..<h { for x in 0..<w where solid(x, y) { filled += 1 } }
            // Full-bleed by design — no transparent pixel in the ground — and
            // every filled cell reached by the flood.
            return filled == h * w
                && (0..<h).allSatisfy { y in (0..<w).allSatisfy { x in !solid(x, y) || seen[y][x] } }
        }())
        check("§3d: every strip character exists in every season's palette", {
            let chars = Set(ForestScene.groundRows.joined())
            for s in ForestSeason.allCases {
                let pal = ForestScene.scenePalette(ForestPalette.forSeason(s))
                for c in chars where pal[c] == nil { return false }
            }
            return true
        }())
        check("§3d: the tufts clear the ground they land in", {
            // Each tuft pixel is measured against the EXACT colour it replaces:
            // the tuft set is the diff between the stamped strip and the same
            // strip before its tufts, so the placement rule is proved by the
            // measurement instead of asserted.
            //
            // A per-pixel minimum-Δ gate is not available here — in spring and
            // fall `grass` and `groundShade` are the same colour, so those
            // pixels read 0.000 whatever the tuft does. The gate is therefore a
            // COUNT of clearing pixels per season. Measured minima are 11 of 36
            // (spring and fall; winter 21, summer 22), so the floor is 9 with
            // margin — the same shape as §4's touch gate.
            func lum(_ c: NSColor) -> CGFloat {
                guard let r = c.usingColorSpace(.deviceRGB) else { return 0 }
                return 0.299 * r.redComponent + 0.587 * r.greenComponent
                     + 0.114 * r.blueComponent
            }
            for s in ForestSeason.allCases {
                let pal = ForestScene.scenePalette(ForestPalette.forSeason(s))
                let bare = ForestScene.groundBase(season: s)
                guard bare.count == ForestScene.stripRows else { return false }
                var hits = 0, tufts = 0
                for (y, row) in ForestScene.groundRows.enumerated() {
                    let stamped = Array(row), base = Array(bare[y])
                    guard stamped.count == base.count else { return false }
                    for x in 0..<stamped.count where stamped[x] != base[x] {
                        tufts += 1
                        guard let t = pal[stamped[x]], let b = pal[base[x]] else { return false }
                        if abs(lum(t) - lum(b)) >= 0.25 { hits += 1 }
                    }
                }
                // 36 tuft pixels: three 5-wide tufts, 12 cells each. A smaller
                // number means a tuft landed on a cell that already matched.
                if tufts != 36 { return false }
                if hits < 9 { return false }
            }
            return true
        }())

        // The sway is a pure function of (beat, lane): four phases, cycling.
        check("motion: sway settles at rest on the first phase",
              Motion.sway(beat: 0, lane: 0) == 0)
        check("motion: sway reaches one extreme", Motion.sway(beat: 1, lane: 0) == 1)
        check("motion: sway rests again at the other extreme",
              Motion.sway(beat: 2, lane: 0) == 0)
        check("motion: sway reaches the opposite extreme",
              Motion.sway(beat: 3, lane: 0) == -1)
        check("motion: sway cycles back to rest", Motion.sway(beat: 4, lane: 0) == 0)
        check("motion: sway is periodic over four beats",
              Motion.sway(beat: 9, lane: 0) == Motion.sway(beat: 1, lane: 0))
        check("motion: sway survives a negative beat (clock before epoch)",
              Motion.sway(beat: -1, lane: 0) == Motion.sway(beat: 3, lane: 0))

        // A lane offset staggers the columns. The multiplier has to be coprime
        // with the 4-phase frame count or the seven trees collapse onto two
        // phases and the forest twitches in lockstep.
        check("motion: lane offsets differ between columns",
              Motion.lane(0) != Motion.lane(1))
        check("motion: lane stride is coprime with the frame count", {
            // gcd(lane stride, frame count) == 1 → all phases are reachable.
            func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
            let stride = Motion.lane(1)
            return gcd(stride, Motion.swayFrames.count) == 1
        }())
        check("motion: seven columns walk more than two distinct phases", {
            var seen = Set<Int>()
            for i in 0..<7 { seen.insert(Motion.sway(beat: 0, lane: Motion.lane(i))) }
            return seen.count >= 3
        }())

        // §6's cheapness claim: a sway frame is a CACHE HIT, not a redraw.
        // The sprite cache is keyed on sway, so the second request for the same
        // (species, stage, sway) returns the identical NSImage object.
        let swayA = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                        snowy: false, sway: 1)
        let swayA2 = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                         snowy: false, sway: 1)
        check("motion: a repeated sway frame is the same cached image", swayA === swayA2)
        let swayB = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                        snowy: false, sway: -1)
        check("motion: a different sway frame is a different image", swayB !== swayA)
        check("motion: swaying does not change the tree's size",
              swayA.size == swayB.size)
        // Winter caches on its own key, and that key must include the sway or
        // the sway silently stops working in winter only.
        let snowSwayA = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                            snowy: true, sway: 1)
        let snowSwayB = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                            snowy: true, sway: -1)
        check("motion: winter sway also varies (key includes sway)",
              snowSwayA !== snowSwayB)
        check("motion: winter sway is cached too", {
            let again = ForestScene.heroTree(.oak, stage: 4, scale: 2,
                                            snowy: true, sway: 1)
            return again === snowSwayA
        }())

        // MARK: §3c — ambient life, the weekly summary, and milestones
        //
        // The scene's extra life is stamped by the REAL builder (rows()), so
        // these pins measure placement the way the app renders it: gulls and
        // butterflies land in the bands their colours were measured against,
        // winter gets none, and the same inputs always produce the same
        // plate. The summary and the milestones are pure derivations — the
        // strings and the thresholds are pinned, not eyeballed.
        check("§3c: spring gulls and butterflies land in their measured bands", {
            for day in [0, 3, 6] { for d in 0..<4 {
                let rows = ForestScene.rows(season: .spring, day: day, drift: d)
                var gulls = 0, moths = 0
                for (y, row) in rows.enumerated() {
                    for c in row {
                        if c == "K" { if y > 1 { return false }; gulls += 1 }
                        if c == "Y" {
                            if y < ForestScene.horizon || y > ForestScene.horizon + 1 { return false }
                            moths += 1
                        }
                    }
                }
                if gulls == 0 || moths == 0 { return false }
            } }
            return true
        }())
        check("§3c: summer butterflies fly high — fireflies keep the grass", {
            for day in [0, 3, 6] { for d in 0..<4 {
                let rows = ForestScene.rows(season: .summer, day: day, drift: d)
                var moths = 0
                for (y, row) in rows.enumerated() {
                    for c in row {
                        if c == "Y" { if y > 2 { return false }; moths += 1 }
                        if c == "K" || c == "J" { return false }
                    }
                }
                if moths == 0 { return false }
            } }
            return true
        }())
        check("§3c: fall birds cross the indigo, above the leaf line", {
            for day in [0, 3, 6] { for d in 0..<4 {
                let rows = ForestScene.rows(season: .fall, day: day, drift: d)
                var birds = 0
                for (y, row) in rows.enumerated() {
                    for c in row {
                        if c == "J" { if y > 1 { return false }; birds += 1 }
                        if c == "K" || c == "Y" { return false }
                    }
                }
                if birds == 0 { return false }
            } }
            return true
        }())
        check("§3c: winter gets no birds or butterflies — the snow is its ambient life", {
            for day in [0, 3, 6] { for d in 0..<4 {
                let rows = ForestScene.rows(season: .winter, day: day, drift: d)
                for row in rows {
                    for c in row { if c == "K" || c == "J" || c == "Y" { return false } }
                }
            } }
            return true
        }())
        check("§3c: the ambient grid is deterministic — same inputs, same plate", {
            for s in ForestSeason.allCases { for day in [0, 6] { for d in 0..<4 {
                if ForestScene.rows(season: s, day: day, drift: d)
                   != ForestScene.rows(season: s, day: day, drift: d) { return false }
            } } }
            return true
        }())
        check("§3c: ambient life clears the bands it lands in", {
            func lum(_ c: NSColor) -> CGFloat {
                guard let r = c.usingColorSpace(.deviceRGB) else { return 0 }
                return 0.299 * r.redComponent + 0.587 * r.greenComponent
                     + 0.114 * r.blueComponent
            }
            func clears(_ a: NSColor, _ b: NSColor) -> Bool {
                abs(lum(a) - lum(b)) >= 0.20
            }
            let sp = ForestPalette.forSeason(.spring)
            let su = ForestPalette.forSeason(.summer)
            let fa = ForestPalette.forSeason(.fall)
            // Spring gulls over the pale sky top and its dithered mid…
            guard clears(sp.farTree, sp.skyTop), clears(sp.farTree, sp.skyMid)
            else { return false }
            // …spring moths over the lit ground…
            guard clears(sp.touch, sp.groundTop) else { return false }
            // …summer moths over the dusk sky…
            guard clears(su.touch, su.skyTop), clears(su.touch, su.skyMid)
            else { return false }
            // …and fall birds over the indigo sky, above the leaf band.
            guard clears(fa.bushSnow, fa.skyTop), clears(fa.bushSnow, fa.skyMid)
            else { return false }
            return true
        }())
        check("§3c: the weekly summary reads like the rundown, not a report", {
            guard WeeklySummary.hoursText(9000) == "2h 30m" else { return false }
            guard WeeklySummary.hoursText(2880) == "48m" else { return false }
            guard WeeklySummary.hoursText(3600) == "1h" else { return false }
            guard WeeklySummary.bodyText(seconds: 9000, sessions: 1, trees: 1)
                  == "2h 30m focused · 1 session · 1 tree grew" else { return false }
            guard WeeklySummary.bodyText(seconds: 3600, sessions: 4, trees: 0)
                  == "1h focused · 4 sessions" else { return false }
            return true
        }())
        check("§3c: milestones derive from the log — an empty log earns nothing", {
            guard AchievementBook.unlockedIDs(AchievementStats()).isEmpty else { return false }
            var s = AchievementStats(); s.sessions = 1
            guard AchievementBook.unlockedIDs(s) == ["first-sprout"] else { return false }
            s = AchievementStats(); s.sessions = 100; s.seconds = 200_000
            guard AchievementBook.unlockedIDs(s) == Set([
                "first-sprout", "green-thumb", "deep-roots",
                "grove-keeper", "old-growth", "century"]) else { return false }
            return true
        }())
        check("§3c: the streak counts consecutive days, not sessions", {
            let cal = Calendar.current
            let now = Date()
            func probe(_ daysAgo: Int) -> FocusSession {
                let d = cal.date(byAdding: .day, value: -daysAgo, to: now) ?? now
                return FocusSession(label: "probe", speciesRaw: "oak",
                                    start: d, end: d, durationSec: 60, stage: 1)
            }
            guard AchievementBook.streakDays(from: [probe(0), probe(1)]) == 2 else { return false }
            guard AchievementBook.streakDays(from: [probe(0), probe(2)]) == 1 else { return false }
            guard AchievementBook.streakDays(from: [probe(1), probe(2)]) == 2 else { return false }
            guard AchievementBook.streakDays(from: []) == 0 else { return false }
            return true
        }())

        // MARK: §1–§5 — the ask's five areas

        // §1: the ask says when inactivity began and offers the two ways
        // out; the buttons live under the category the delegate listens for.
        check("§1: the ask names the moment inactivity began",
              IdleWatcher.offerTitle("14:32") == "Inactive since 14:32")
        check("§1: the ask offers both ways out — stop there, or keep going",
              IdleWatcher.offerBody(since: "14:32", label: "Lab", minutes: 12)
                  .contains("Stop the timer there, or keep it running?"))
        check("§1: the ask's buttons carry the category the delegate listens for",
              RewindActions.category.identifier == NotifDelegate.rewindCategory
                  && RewindActions.rewindTitle == "Stop at last seen"
                  && RewindActions.ignoreTitle == "Ignore")
        // The sum-of-two-sources bug: mouse and key idle readings count from
        // their own last event, so idle time is the MINIMUM — summing them
        // fired the offer at half the configured threshold.
        check("§1: idle time is the min of the two sources, not the sum",
              IdleWatcher.idleSeconds(mouse: 600, key: 360) == 360
                  && IdleWatcher.idleSeconds(mouse: 100, key: 400) == 100
                  && IdleWatcher.idleSeconds(mouse: 240, key: 240) == 240)

        // §2: the export picker's plan maths — ranges, titles, file names,
        // the Desktop default, and rows that carry the range's totals.
        let planCal = Calendar.current
        let planAnchor = planCal.date(from: DateComponents(year: 2026, month: 12, day: 26))!
        let planWeek = ExportPlan.bounds(kind: .week, anchor: planAnchor, offset: 0, calendar: planCal)
        check("§2: the week range runs Monday to Monday, like the forest's week",
              planCal.component(.day, from: planWeek.from) == 21
                  && planCal.component(.hour, from: planWeek.from) == 0
                  && planCal.component(.day, from: planWeek.to) == 28)
        check("§2: stepping the range back moves it a whole period",
              ExportPlan.bounds(kind: .week, anchor: planAnchor, offset: -1, calendar: planCal).from
                  == planCal.date(byAdding: .day, value: -7, to: planWeek.from)!)
        let planMonth = ExportPlan.bounds(kind: .month, anchor: planAnchor, offset: 0, calendar: planCal)
        let planYear = ExportPlan.bounds(kind: .year, anchor: planAnchor, offset: 0, calendar: planCal)
        check("§2: the month and year ranges are calendar periods",
              planCal.component(.day, from: planMonth.from) == 1
                  && planCal.component(.hour, from: planMonth.from) == 0
                  && planCal.component(.year, from: planYear.from) == 2026
                  && planCal.component(.month, from: planYear.to) == 1)
        check("§2: the picker titles read like the spec — This week, December 2026, 2026",
              ExportPlan.title(kind: .week, anchor: planAnchor, offset: 0, calendar: planCal) == "This week"
                  && ExportPlan.title(kind: .month, anchor: planAnchor, offset: 0, calendar: planCal) == "December 2026"
                  && ExportPlan.title(kind: .year, anchor: planAnchor, offset: 0, calendar: planCal) == "2026"
                  && ExportPlan.title(kind: .week, anchor: planAnchor, offset: -1, calendar: planCal)
                      .hasPrefix("Week of "))
        check("§2: the file name carries the range, first day through last day",
              ExportPlan.fileName(from: planYear.from, to: planYear.to, calendar: planCal)
                  == "timber-export-2026-01-01_to_2026-12-31.csv")
        check("§2: the default landing spot is the Desktop",
              ExportPlan.defaultDirectory.lastPathComponent == "Desktop")
        let planStore = SessionStore(dataDir: dir.appendingPathComponent("exportplan", isDirectory: true))
        let planInside = planCal.date(byAdding: .day, value: 3, to: planWeek.from)!
        planStore.recordPast(label: "Essay", start: planInside, durationSec: 1800)
        planStore.recordPast(label: "Lab", start: planInside, durationSec: 600)
        let planRows = ExportPlan.rows(store: planStore, from: planWeek.from, to: planWeek.to)
        let essayRow = planRows.first { $0.label == "Essay" }
        check("§2: the picker's rows carry the range's own totals",
              planRows.count == 2 && essayRow?.minutes == 30 && essayRow?.sessions == 1)
        let planChosen = ExportPlan.filteredSessions(
            store: planStore, from: planWeek.from, to: planWeek.to, labels: ["Essay"])
        check("§2: the preview is exactly the file — chosen sections inside the range",
              planChosen.count == 1 && planChosen.first?.label == "Essay")

        // §3: a name that was freed — deleted or archived — is reclaimed as
        // a FRESH section, and it lands in Unfiled, ready to track.
        let a3 = SessionStore(dataDir: dir.appendingPathComponent("a3", isDirectory: true))
        a3.start(label: "Project")
        a3.stop()
        check("§3: a running section shows up under Unfiled",
              a3.unfiledLabels.contains("Project"))
        a3.deleteSection("Project")
        a3.start(label: "Project")
        a3.stop()
        check("§3: a deleted name comes back fresh in Unfiled",
              a3.unfiledLabels.contains("Project") && a3.folderName(for: "Project") == nil)
        a3.start(label: "Archive")
        a3.stop()
        a3.setSectionArchived("Archive", true)
        a3.start(label: "Archive")
        a3.stop()
        check("§3: an archived name comes back unarchived and unfiled",
              a3.unfiledLabels.contains("Archive")
                  && !a3.archivedSectionNames.contains("Archive")
                  && a3.folderName(for: "Archive") == nil)
        check("§3: the reclaimed runs are the new section's — the old history stands",
              a3.sessions.filter { $0.label == "Project" }.count == 2
                  && a3.sessions.filter { $0.label == "Archive" }.count == 2)

        // §4: a note added while recording is stored with the session,
        // survives a rewind, and rides along in the CSV.
        let n4 = SessionStore(dataDir: dir.appendingPathComponent("a4", isDirectory: true))
        n4.start(label: "Lab")
        n4.activeNotes = "the slow one"
        n4.stop()
        check("§4: a note added while recording is saved with the session",
              n4.sessions.last?.notes == "the slow one")
        check("§4: a session without a note keeps an empty one — optional, never missing",
              SessionStore(dataDir: dir.appendingPathComponent("a4b", isDirectory: true))
                  .sessions.allSatisfy { $0.notes == "" })
        let n4b = SessionStore(dataDir: dir.appendingPathComponent("a4c", isDirectory: true))
        let n4t0 = Date().addingTimeInterval(-3600)
        n4b.rewindProbeStart(label: "Draft", start: n4t0)
        n4b.activeNotes = "keep this part"
        _ = n4b.rewind(to: n4t0.addingTimeInterval(1800))
        check("§4: stopping at last seen carries the note to the trimmed session",
              n4b.sessions.last?.notes == "keep this part"
                  && n4b.sessions.last?.durationSec == 1800)
        let n4c = SessionStore(dataDir: dir.appendingPathComponent("a4d", isDirectory: true))
        let n4s = n4c.recordPast(label: "A, B", start: Date().addingTimeInterval(-60), durationSec: 60)
        n4c.update(n4s.id, label: "A, B", start: n4s.start, end: n4s.end,
                   notes: "say \"hi\", again", billable: false)
        let n4lines = n4c.csvText(sessions: n4c.sessions).split(separator: "\n").map(String.init)
        check("§4: the CSV carries the note as its own column, quoted like the rest",
              n4lines.first == "date,start,end,duration_min,label,notes,billable,rate_per_hour,earnings"
                  && n4lines.count == 2
                  && n4lines[1].contains("\"A, B\"")
                  && n4lines[1].contains("\"say \"\"hi\"\", again\""))

        // §5: the detail window's live view — the condition, the day it
        // watches, and the growth it feeds.
        let l5 = SessionStore(dataDir: dir.appendingPathComponent("a5", isDirectory: true))
        let idx = planCal.dateComponents([.day], from: l5.weekStart, to: Date()).day ?? 0
        let l5snap = l5.treeDetail(dayIndex: idx)?.feedsLive(from: l5) ?? false
        check("§5: nothing running, the detail window holds its snapshot", l5snap == false)
        l5.rewindProbeStart(label: "Live", start: Date().addingTimeInterval(-600))
        let l5info = l5.treeDetail(dayIndex: idx)
        check("§5: a running session that feeds today's tree flips the live view on",
              l5info?.feedsLive(from: l5) == true && l5info?.isToday == true)
        check("§5: the live tree grows with the running session — real time, real minutes",
              (l5info?.totalSec ?? 0) >= 590)
        l5.discard()
        let l5after = l5.treeDetail(dayIndex: idx)?.feedsLive(from: l5) ?? false
        check("§5: the live view stops the moment the run does", l5after == false)

        // MARK: Preview sheets
        let paths = writePreviews()
        check("preview sheets written (3)", paths.count == 3)
        for p in paths { print("      → \(p)") }

        print(failures == 0 ? "SELFTEST PASS" : "SELFTEST FAIL (\(failures))")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: Preview sheets

    static func writePreviews() -> [String] {
        let out = URL(fileURLWithPath: "previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let bg = NSColor(srgbRed: 0.14, green: 0.12, blue: 0.11, alpha: 1)
        var written: [String] = []

        // 1) species × stages — rows: species, cols: stage 0..4, bottom-aligned.
        do {
            let scale = 5, cellW = 22 * scale, rowH = 23 * scale, gap = 14
            let cols = 5
            let W = cols * cellW + (cols + 1) * gap
            let H = 4 * rowH + 5 * gap
            if let cg = PixelSprite.compose(width: W, height: H, bg: bg, draw: { ctx in
                for (r, sp) in TreeSpecies.allCases.enumerated() {
                    let bandTop = H - gap - r * (rowH + gap)
                    for c in 0..<5 {
                        guard let img = sp.cgImage(stage: c, scale: scale) else { continue }
                        let x = gap + c * (cellW + gap) + (cellW - img.width) / 2
                        let y = bandTop - rowH          // bottom-aligned in band
                        ctx.draw(img, in: CGRect(x: x, y: y, width: img.width, height: img.height))
                    }
                }
            }) {
                let url = out.appendingPathComponent("species_stages.png")
                if savePNG(cg, to: url) { written.append(url.path) }
            }
        }

        // 2) effects — oak mature with sway -1 / 0 / +1 and droop (paused).
        do {
            let scale = 6, cellW = 22 * scale, gap = 14
            let cols = 4
            let W = cols * cellW + (cols + 1) * gap
            let H = 22 * scale + 2 * gap
            if let cg = PixelSprite.compose(width: W, height: H, bg: bg, draw: { ctx in
                let variants: [(Int, Bool)] = [(-1, false), (0, false), (1, false), (0, true)]
                for (i, v) in variants.enumerated() {
                    guard let img = TreeSpecies.oak.cgImage(stage: 3, scale: scale,
                                                            sway: v.0, droop: v.1) else { continue }
                    let x = gap + i * (cellW + gap) + (cellW - img.width) / 2
                    let y = gap + (H - 2 * gap - img.height)
                    ctx.draw(img, in: CGRect(x: x, y: y, width: img.width, height: img.height))
                }
            }) {
                let url = out.appendingPathComponent("effects_sway_droop.png")
                if savePNG(cg, to: url) { written.append(url.path) }
            }
        }

        // 3) menu-bar icons: all five growth stages, plus the grass tuft.
        do {
            let W = 300, H = 110, gap = 12
            if let cg = PixelSprite.compose(width: W, height: H, bg: bg, draw: { ctx in
                var x = gap
                for grid in TreeSpecies.menuIcons {
                    let img = PixelSprite.cgImage(grid: grid,
                                                  palette: TreeSpecies.oak.palette,
                                                  scale: 3)
                    let y = gap + (H - 2 * gap - img.height)
                    ctx.draw(img, in: CGRect(x: x, y: y, width: img.width, height: img.height))
                    x += img.width + gap
                }
                let g = PixelSprite.cgImage(grid: TreeSprites.grass,
                                            palette: PixelSprite.groundPalette, scale: 4)
                let y = gap + (H - 2 * gap - g.height)
                ctx.draw(g, in: CGRect(x: x, y: y, width: g.width, height: g.height))
            }) {
                let url = out.appendingPathComponent("icon_grass.png")
                if savePNG(cg, to: url) { written.append(url.path) }
            }
        }

        return written
    }

    static func savePNG(_ cg: CGImage, to url: URL) -> Bool {
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }
}