import Foundation

// MARK: - Folders and the sections inside them
//
// A FOLDER is a container — "Uni", "Work", "Personal". A SECTION is the thing
// time is actually recorded against, and it lives INSIDE a folder — "EEE
// Lectures", "ENGR104 Revision", "Assignments". Filing and renaming never
// touch a recorded session: folders and sections are a drawer over the labels
// in sessions.json, kept in their OWN file, folders.json, beside it. That is
// the same reason categories.json exists, and it is why "deleting a folder
// keeps its recorded time" holds by construction rather than by care.
//
// A session points at a *section name* (its `label`) and keeps doing so
// forever. Renaming a section is the one operation that rewrites recorded
// rows — see SessionStore.renameSection — because the label IS the link
// between a session and the thing it was recorded for.

/// One folder: a container for sections.
struct Folder: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// Collapse state is remembered, so a tidy menu stays tidy between
    /// openings instead of springing open every time.
    var collapsed: Bool = false
    /// Manual ordering. New folders are appended; nothing reorders under you.
    var order: Int = 0
    /// Archived: hidden from the picker, the browser and every menu, but kept
    /// — with its filing and its recorded sessions — for the Settings archive
    /// view. Additive with a default, so an existing folders.json decodes
    /// unchanged and every folder starts out active.
    var archived: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, collapsed, order, archived
    }

    /// Declaring `init(from:)` suppresses the memberwise initialiser, so the
    /// one call site that builds a folder keeps its own.
    init(name: String, order: Int = 0) {
        self.name = name
        self.order = order
    }

    /// Tolerant decode. A Swift default value does NOT make the synthesised
    /// decoder tolerant — `archived` would still be a REQUIRED key, and a
    /// folders.json written before archiving existed would fail to load, losing
    /// every folder. Every field therefore decodes with a fallback.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    }
}

/// Persisted folder/section state. Tolerant decode: a missing or half-written
/// file means "nothing filed yet", never a failed launch.
struct FolderMeta: Codable {
    var folders: [Folder] = []
    /// Section name -> folder id. Absent means "in no folder".
    var membership: [String: UUID] = [:]
    /// Sections the user created that have no recorded sessions yet. They are
    /// real sections — they belong in the picker and in a folder — but they
    /// are not derivable from `sessions`, so they need their own list.
    var freshSections: [String] = []
    /// Whether the Unfiled pile is collapsed. Not a folder, so not a Folder —
    /// a pseudo-folder with a reserved UUID would show up in every folder
    /// list and rename menu. One Bool is the honest shape.
    var unfiledCollapsed: Bool = false
    /// Set once the existing categories have been moved into the
    /// "Uncategorised" folder. Without this flag the migration would re-fire
    /// every launch and resurrect a folder the user deliberately deleted.
    var filedUncategorised: Bool = false
    /// Sections the user archived. A section is a NAME, not an object with an
    /// id, so archiving one is a name in a list — the same shape `membership`
    /// already uses.
    var archivedSections: [String] = []
    /// Sections the user starred. Same shape as `archivedSections` — a section
    /// is a NAME here, not an object with an id — and the same tolerant
    /// decoder below, so a `folders.json` written before favourites existed
    /// still loads. A star is filing state: it sorts a list, it never touches
    /// a recorded session.
    var favouriteSections: [String] = []

    enum CodingKeys: String, CodingKey {
        case folders, membership, freshSections, unfiledCollapsed, filedUncategorised
        case archivedSections
        case favouriteSections
    }

    init(folders: [Folder] = [], membership: [String: UUID] = [:],
         freshSections: [String] = [], unfiledCollapsed: Bool = false,
         filedUncategorised: Bool = false, archivedSections: [String] = [],
         favouriteSections: [String] = []) {
        self.folders = folders
        self.membership = membership
        self.freshSections = freshSections
        self.unfiledCollapsed = unfiledCollapsed
        self.filedUncategorised = filedUncategorised
        self.archivedSections = archivedSections
        self.favouriteSections = favouriteSections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        membership = try c.decodeIfPresent([String: UUID].self, forKey: .membership) ?? [:]
        freshSections = try c.decodeIfPresent([String].self, forKey: .freshSections) ?? []
        unfiledCollapsed = try c.decodeIfPresent(Bool.self, forKey: .unfiledCollapsed) ?? false
        // Older files simply lack the key; false means "migrate on next load".
        filedUncategorised = try c.decodeIfPresent(Bool.self, forKey: .filedUncategorised) ?? false
        archivedSections = try c.decodeIfPresent([String].self, forKey: .archivedSections) ?? []
        // The archived-flag lesson, applied again: a Swift default value does
        // NOT make the synthesised decoder tolerant, so every key is read with
        // decodeIfPresent. An old file with no favourites key decodes to an
        // empty list rather than throwing and losing the user's folders.
        favouriteSections = try c.decodeIfPresent([String].self, forKey: .favouriteSections) ?? []
    }

    // MARK: Pure reads (no store, no SwiftUI — the selftest uses these)

    /// Display order: by `order`, name as the tiebreak so two folders created
    /// in the same tick never flicker between launches.
    /// EVERY folder, archived or not — the Settings archive view reads this.
    var allOrdered: [Folder] {
        folders.sorted {
            $0.order == $1.order
                ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                : $0.order < $1.order
        }
    }

    /// What the user works with: `allOrdered` minus the archived. Every active
    /// surface — picker, browser, menus, folder groups — goes through here, so
    /// archiving one thing removes it from all of them at once rather than
    /// leaving it visible in one and hidden in another.
    var ordered: [Folder] { allOrdered.filter { !$0.archived } }

    /// Archived folders, display order.
    var archivedFolders: [Folder] { allOrdered.filter { $0.archived } }

    func isArchived(_ id: UUID) -> Bool { folder(id)?.archived ?? false }

    func isSectionArchived(_ label: String) -> Bool {
        archivedSections.contains { $0.caseInsensitiveCompare(label) == .orderedSame }
    }

    /// Starred, matched case-insensitively like every other section lookup
    /// here, so "Uni" and "uni" are the same section.
    func isSectionFavourite(_ label: String) -> Bool {
        favouriteSections.contains { $0.caseInsensitiveCompare(label) == .orderedSame }
    }

    func folder(_ id: UUID) -> Folder? {
        folders.first { $0.id == id }
    }

    func folderID(for label: String) -> UUID? { membership[label] }

    func folderName(for label: String) -> String? {
        guard let id = membership[label] else { return nil }
        return folder(id)?.name
    }

    /// Every section filed in a folder, including ones with no sessions yet.
    /// Every section a folder holds, archived ones included. `labels(in:)`
    /// filters for display; pruning needs the raw count — a folder whose only
    /// section is archived is parked, not empty.
    func rawLabels(in folderID: UUID) -> [String] {
        let filed = membership.filter { $0.value == folderID }.keys
        let fresh = freshSections.filter { membership[$0] == folderID }
        return Array(Set(filed).union(fresh))
    }

    func labels(in folderID: UUID) -> [String] {
        let filed = membership.filter { $0.value == folderID }.keys
        let fresh = freshSections.filter { membership[$0] == folderID }
        let all = Set(filed).union(fresh).filter { !isSectionArchived($0) }
        return all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Sections filed nowhere.
    func unfiled(all: [String]) -> [String] {
        let known = Set(all).union(freshSections)
        return known.filter { membership[$0] == nil && !isSectionArchived($0) }.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    /// Case-insensitive lookup, so "uni" and "Uni" are one folder rather than
    /// two that look identical in the menu.
    func folder(named name: String) -> Folder? {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        return folders.first { $0.name.lowercased() == t }
    }

    /// Find a LIVE folder by name. `folder(named:)` also matches archived
    /// ones, which is right for a lookup but wrong for creation: a name freed
    /// by archive has to be able to start a fresh folder. Folders carry an id,
    /// so a reused name is a genuinely new folder and the archived one stays
    /// archived — no slot is reclaimed, unlike sections.
    func liveFolder(named name: String) -> Folder? {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        return folders.first { !$0.archived && $0.name.lowercased() == t }
    }

    // MARK: Archive

    /// Hide a folder from the active surfaces. Its sections stay filed in it,
    /// so unarchiving restores the whole thing in one step.
    mutating func setFolderArchived(_ id: UUID, _ archived: Bool) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].archived = archived
    }

    mutating func setSectionArchived(_ label: String, _ archived: Bool) {
        let match = archivedSections.first { $0.caseInsensitiveCompare(label) == .orderedSame }
        if archived {
            if match == nil { archivedSections.append(label) }
        } else if let match {
            archivedSections.removeAll { $0 == match }
        }
    }

    /// Star or unstar a section. Mirrors `setSectionArchived`: the stored
    /// spelling wins on a match, so toggling twice can never leave two entries
    /// for one section.
    mutating func setSectionFavourite(_ label: String, _ favourite: Bool) {
        let match = favouriteSections.first { $0.caseInsensitiveCompare(label) == .orderedSame }
        if favourite {
            if match == nil { favouriteSections.append(label) }
        } else if let match {
            favouriteSections.removeAll { $0 == match }
        }
    }

    /// Forget a section entirely: its filing, its fresh-section entry, its
    /// archive entry and its star. Recorded sessions are NOT touched — they
    /// live in sessions.json and keep their label, so the history still shows
    /// them.
    mutating func forgetSection(_ label: String) {
        let match = archivedSections.first { $0.caseInsensitiveCompare(label) == .orderedSame } ?? label
        membership[match] = nil
        freshSections.removeAll { $0 == match }
        archivedSections.removeAll { $0 == match }
        favouriteSections.removeAll { $0.caseInsensitiveCompare(match) == .orderedSame }
    }

    /// Forget a folder: the folder itself, every section's filing of it, and
    /// any fresh section that lived only inside it. Sections that already have
    /// recorded time are kept — they simply become unfiled, which is what
    /// deleting a container has always done here.
    mutating func forgetFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        let orphans = membership.filter { $0.value == id }.keys
        for label in orphans { membership[label] = nil }
        let freshOrphans = freshSections.filter { membership[$0] == id }
        for label in freshOrphans { forgetSection(label) }
    }

    // MARK: Mutations that only touch filing state
    //
    // Every one of these rewrites `membership`/`freshSections` and nothing
    // else, which is what makes the deletion rules below true by
    // construction: no path from here reaches a session.

    /// Rename a section in the filing state. The caller rewrites the recorded
    /// labels too — see SessionStore.renameSection — so the two stay in step.
    /// The star moves with the section: renaming "Uni" to "Uni EEE" must not
    /// silently unstar it.
    mutating func renameSection(_ old: String, to new: String) {
        guard old != new else { return }
        if let id = membership.removeValue(forKey: old) { membership[new] = id }
        freshSections.removeAll { $0 == old }
        if !freshSections.contains(new) { freshSections.append(new) }
        if let i = favouriteSections.firstIndex(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) {
            favouriteSections[i] = new
        }
        if let i = archivedSections.firstIndex(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) {
            archivedSections[i] = new
        }
    }

    /// File a section into a folder, or pull it back out with `nil`.
    mutating func setFolder(_ label: String, to id: UUID?) {
        if let id { membership[label] = id } else { membership[label] = nil }
    }

    /// Forget a section entirely: out of every folder, out of the fresh list
    /// and out of the starred list. Its recorded sessions keep pointing at the
    /// name and are untouched.
    mutating func removeSection(_ label: String) {
        membership[label] = nil
        freshSections.removeAll { $0 == label }
        favouriteSections.removeAll { $0.caseInsensitiveCompare(label) == .orderedSame }
    }

    /// Every section name known to the filing state, filed or not.
    var allFiledNames: [String] {
        Array(Set(membership.keys).union(freshSections)).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }
}

// MARK: - The rules the spec asked to be told about
//
// 1. DELETING A FOLDER KEEPS ITS SECTIONS AND THEIR SESSIONS. Removing "Uni"
//    moves "EEE Lectures" to Unfiled; every recorded session stays exactly
//    where it was.
//
// 2. DELETING A SECTION KEEPS ITS SESSIONS TOO. It leaves the picker and the
//    folder, and its recorded time stays in the history and the reports —
//    both of which read `sessions`, never the filing state.
//
// 3. RENAMING IS THE EXCEPTION, and the one migration in the app: a section's
//    name is the only link to its sessions, so renaming rewrites that label on
//    its rows. Durations, timestamps, ids and counts are untouched — it is a
//    relabel, not a loss, and the selftest asserts the totals before and
//    after match exactly.
enum FolderRules {
    /// What a deleted folder does to its sections: unfile them.
    static let deleteUnfilesSections = true
    /// What a deleted folder does to its sessions: nothing.
    static let deleteKeepsSessions = true
    /// What a deleted section does to its sessions: nothing.
    static let deleteSectionKeepsSessions = true
    /// Where the pre-existing categories were moved on first run of this
    /// build. A real, deletable folder — not a pseudo-section.
    static let uncategorisedName = "Uncategorised"

    /// §3 — a folder with no sections cannot exist.
    ///
    /// The spec offered a choice: create a folder only when its first section
    /// is added, or delete the folder when its last section goes. This build
    /// does BOTH, because either one alone leaves a hole the other closes:
    /// creation-only still lets deleting the last section orphan an empty
    /// folder, and delete-only still lets a bare "New folder" create one.
    /// `SessionStore.pruneEmptyFolders()` runs after every edit that could
    /// empty a folder, and the browser asks for a folder's first section the
    /// moment it is named. The result is that the empty state is unreachable,
    /// not merely hidden.
    static let folderNeedsSection = true
}

// MARK: - Start Growing picker plan
//
// §4. The pure list behind the picker window: which sections it offers, in
// which groups. It lives here rather than in the view so the selftest can
// assert what the picker offers without opening one — the same reason
// `RightClickRouter` is a geometry helper rather than a view.

@MainActor
enum PickerPlan {
    /// One group of the picker. `id` is nil for the Unfiled pile, which is not
    /// a folder and so has no collapse state.
    struct Group: Identifiable {
        let id: UUID?
        let name: String
        let labels: [String]
    }

    /// Folders that have something matching in them, then Unfiled last.
    static func groups(store: SessionStore, query: String) -> [Group] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func match(_ label: String) -> Bool {
            q.isEmpty || label.lowercased().contains(q)
        }
        var out: [Group] = []
        for folder in store.orderedFolders {
            let labels = store.labels(in: folder.id).filter(match)
            if !labels.isEmpty {
                out.append(Group(id: folder.id, name: folder.name, labels: labels))
            }
        }
        let unfiled = store.unfiledLabels.filter(match)
        if !unfiled.isEmpty {
            out.append(Group(id: nil, name: SessionStore.unfiledName, labels: unfiled))
        }
        return out
    }
}
