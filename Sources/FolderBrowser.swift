import SwiftUI

// MARK: - The folder browser
//
// Folders containing SECTIONS, plus an Unfiled pile. This is the menu's
// "session list" — what you pick a section from. A folder is a container
// ("Uni", "Work"); a section is the thing time is recorded against ("EEE
// Lectures", "ENGR104 Revision").
//
// Design choices worth naming:
//  • Collapse state lives on the Folder itself (folders.json), so a tidy menu
//    stays tidy the next time the panel opens.
//  • "Unfiled" is not a folder and cannot be renamed or deleted — it is
//    wherever a section lives when no folder claims it. Its collapse state is
//    its own Bool rather than a pseudo-folder with a reserved UUID, which
//    would otherwise leak into every folder list and rename menu.
//  • Right-click opens the app's OWN themed menu (see ContextMenu.swift)
//    rather than the system NSMenu, which the pixel palette cannot reach.
//  • Filing actions live on each section's menu, not on a drag, so organising
//    works on a trackpad and without precision.
//  • A query filters in place and force-expands the sections that match, so
//    searching never leaves you staring at a collapsed header.

struct FolderBrowser: View {
    @EnvironmentObject var store: SessionStore
    /// Typed text: filters sections, and offers to start one when nothing
    /// matches. Empty means "show everything".
    var query: String = ""
    var onSelect: (String) -> Void

    @State private var addingFolder = false
    @State private var newFolderDraft = ""
    @State private var renaming: UUID? = nil
    @State private var renameDraft = ""

    // Section authoring
    @State private var addingSectionIn: UUID? = nil
    /// The Unfiled pile's inline field. A pile has no UUID, so it gets its own
    /// flag rather than a sentinel id that could collide with a real folder.
    @State private var pileSectionField = false
    @State private var newSectionDraft = ""
    @State private var renamingSection: String? = nil
    @State private var renameSectionDraft = ""

    // The right-click card
    @State private var ctx: ContextTarget? = nil
    @State private var ctxY: CGFloat = 0

    private var q: String {
        query.trimmingCharacters(in: .whitespaces).lowercased()
    }

    var body: some View {
        let folders = store.orderedFolders
        // Starred sections sort to the top of BOTH lists. Filtering happens
        // first so a query still matches everything, then the survivors are
        // re-ordered — a starred section never disappears because it is
        // starred, it just comes first.
        let unfiled = store.favouritesFirst(filtered(store.unfiledLabels))

        VStack(alignment: .leading, spacing: 4) {
            ForEach(folders) { folder in
                let labels = store.favouritesFirst(filtered(store.labels(in: folder.id)))
                // Hide a folder entirely when neither its name nor any of its
                // sections match the query.
                if !q.isEmpty && labels.isEmpty
                    && !folder.name.lowercased().contains(q) {
                    EmptyView()
                } else {
                    folderSection(folder, labels: labels)
                }
            }

            if !unfiled.isEmpty {
                unfiledSection(unfiled)
            }

            if !q.isEmpty && !exactMatchExists {
                startNewRow
            }

            if folders.isEmpty && unfiled.isEmpty && q.isEmpty {
                Text("No sections yet — type one above and press Start.")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamFaint)
                    .padding(.vertical, 2)
            }

            if addingFolder {
                NewFolderField(
                    draft: $newFolderDraft,
                    create: createFolder,
                    cancel: { addingFolder = false; newFolderDraft = "" }
                )
            } else {
                Button {
                    addingFolder = true
                    newFolderDraft = ""
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.plus")
                            .font(Theme.symbol(10))
                        Text("New folder")
                            .font(Theme.body(10, .medium))
                    }
                    .foregroundStyle(Theme.creamFaint)
                    .padding(.vertical, 1)
                }
                .buttonStyle(.plain)
                .help("Group sections into a folder. Recorded time is never moved or deleted.")
            }
        }
        // The context card rides over the list, anchored to where the right
        // button was pressed and clamped inside the browser's measured height.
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

    /// Keeps the card inside the list no matter where the click landed. The
    /// browser's own height is measured by its parent (BrowserHeightKey in
    /// DropdownView); this is the same 200pt ceiling expressed locally, so a
    /// click near the bottom of a long list cannot push the card off it.
    private let browserMax: CGFloat = 200
    private var cardClamp: CGFloat {
        guard let ctx else { return 0 }
        // The card's own height, so a click near the bottom of a long list can
        // never push its last row past the browser's edge.
        let h = ContextMenuCard.height(for: menuItems(for: ctx))
        return max(0, browserMax - h - 4)
    }

    // MARK: Filtering

    private func filtered(_ labels: [String]) -> [String] {
        guard !q.isEmpty else { return labels }
        return labels.filter { $0.lowercased().contains(q) }
    }

    /// True when the query already names a LIVE section exactly, so the
    /// "start a new one" row would be noise.
    private var exactMatchExists: Bool {
        guard !q.isEmpty else { return false }
        // §3: "exists" means LIVE. `allLabels` still carries deleted and
        // archived names, and a gate that counted those suppressed the Start
        // row for exactly the names a user most wants to recreate — a freed
        // name got no row, so it could never come back. Pressing the row
        // reclaims the name for real (the store fix); history stays put.
        return store.liveSectionNames().contains(q)
    }

    private var startNewRow: some View {
        Button { onSelect(query.trimmingCharacters(in: .whitespaces)) } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(Theme.symbol(9, .bold))
                    .foregroundStyle(Theme.leaf)
                Text("Start “\(query.trimmingCharacters(in: .whitespaces))”")
                    .font(Theme.body(11, .medium))
                    .foregroundStyle(Theme.cream)
                Spacer(minLength: 2)
                Text(TreeSpecies.autoFor(label: query).displayName)
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.leaf.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: Theme.radiusChip))
        }
        .buttonStyle(.plain)
        .help("Nothing matches — start recording this as a new section")
    }

    // MARK: Folder section

    @ViewBuilder
    private func folderSection(_ folder: Folder, labels: [String]) -> some View {
        // A query force-expands, even a folder the user had folded.
        let expanded = !folder.collapsed || !q.isEmpty

        VStack(alignment: .leading, spacing: 2) {
            if renaming == folder.id {
                RenameFolderField(
                    draft: $renameDraft,
                    save: {
                        // Keep the field open on a refused rename, so the text
                        // the user typed is still there to edit rather than
                        // vanishing with no explanation.
                        if store.renameFolder(folder.id, to: renameDraft) { renaming = nil }
                    },
                    cancel: { renaming = nil }
                )
            } else {
                SectionHeader(
                    title: folder.name,
                    count: labels.count,
                    expanded: expanded,
                    toggle: { store.toggleFolderCollapse(folder.id) },
                    countNoun: "sections",
                    trailing: AnyView(
                        FolderMenu(folder: folder, renaming: $renaming, renameDraft: $renameDraft)
                    )
                )
                .rightClick { y in
                    ctx = ContextTarget(kind: .folder(folder.id), title: folder.name)
                    ctxY = y
                }
            }

            if expanded {
                if labels.isEmpty {
                    if addingSectionIn == folder.id {
                        sectionField(folder.id)
                    } else {
                        Text("Empty — right-click the folder to add a section")
                            .font(Theme.body(9))
                            .foregroundStyle(Theme.creamFaint)
                            .padding(.horizontal, 9)
                            .padding(.bottom, 1)
                    }
                } else {
                    ForEach(labels, id: \.self) { label in
                        sectionRow(label)
                    }
                }

                if addingSectionIn == folder.id {
                    sectionField(folder.id)
                }
            }
        }
    }

    @ViewBuilder
    private func unfiledSection(_ labels: [String]) -> some View {
        let expanded = !store.folderMeta.unfiledCollapsed || !q.isEmpty

        VStack(alignment: .leading, spacing: 2) {
            SectionHeader(
                title: SessionStore.unfiledName,
                count: labels.count,
                expanded: expanded,
                toggle: { store.toggleUnfiledCollapse() },
                accent: Theme.creamDim,
                countNoun: "sections"
            )
            .rightClick { y in
                // A pile, not a section: no Start, no Rename, no Delete.
                ctx = ContextTarget(kind: .pile, title: SessionStore.unfiledName)
                ctxY = y
            }
            if expanded {
                ForEach(labels, id: \.self) { label in
                    sectionRow(label)
                }

                if pileSectionField {
                    // Creates the section with no folder, so it lands in the
                    // pile — which is what "New section here" means.
                    NewSectionField(
                        draft: $newSectionDraft,
                        create: {
                            guard let name = store.createSection(newSectionDraft, inFolder: nil) else { return }
                            pileSectionField = false
                            newSectionDraft = ""
                            onSelect(name)
                        },
                        cancel: { pileSectionField = false; newSectionDraft = "" }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func sectionRow(_ label: String) -> some View {
        // Renaming swaps the row for the field in place — the section keeps its
        // position in the folder, so a rename never jumps the list around.
        if renamingSection == label {
            RenameSectionField(
                draft: $renameSectionDraft,
                save: {
                    if !store.renameSection(label, to: renameSectionDraft) {
                        // Refused: that name is taken. Keep the field open so
                        // the user can pick another rather than losing it.
                        return
                    }
                    renamingSection = nil
                    renameSectionDraft = ""
                },
                cancel: { renamingSection = nil; renameSectionDraft = "" }
            )
        } else {
            CategoryRow(
                label: label,
                start: { onSelect(label) },
                detail: store.hiddenLabels.contains(label) ? "hidden" : nil,
                rate: store.rate(for: label),
                hidden: store.hiddenLabels.contains(label),
                fileMenu: AnyView(MoveMenu(
                    label: label,
                    onRename: {
                        renameSectionDraft = label
                        renamingSection = label
                    },
                    onDelete: { store.deleteSection(label) }
                )),
                favourite: store.isSectionFavourite(label)
            )
            .rightClick { y in
                ctx = ContextTarget(kind: .section(label), title: label)
                ctxY = y
            }
        }
    }

    // MARK: The context menu's contents

    private func menuItems(for target: ContextTarget) -> [ContextMenuItem] {
        switch target.kind {
        case .folder(let id):
            return FolderMenus.folder(store, id, FolderMenus.FolderActions(
                // The folder's default section — most recorded time in it.
                onStart: {
                    if let def = store.defaultSection(in: id) { onSelect(def) }
                },
                onNewSection: {
                    addingSectionIn = id
                    newSectionDraft = ""
                    store.setFolderCollapsed(id, false)
                },
                onRename: {
                    // Read the name at the moment the row is chosen, not when
                    // the menu was built.
                    renameDraft = store.orderedFolders.first(where: { $0.id == id })?.name ?? ""
                    renaming = id
                },
                onCollapse: {
                    // Same: the fold state may have changed under us.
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
                                        pileSectionField = true
                                        newSectionDraft = ""
                                        store.setUnfiledCollapsed(false)
                                    },
                                    onCollapse: { store.toggleUnfiledCollapse() })

        case .section(let label):
            return FolderMenus.section(store, label, FolderMenus.SectionActions(
                onStart: { onSelect(label) },
                onRename: {
                    renameSectionDraft = label
                    renamingSection = label
                },
                onMove: { store.moveCategory(label, toFolder: $0) },
                onArchive: { store.setSectionArchived(label, true) },
                onDelete: { store.deleteSection(label) }
            ))

        case .day:
            // A forest day is targeted only from the panel's own forest, which
            // resolves its rows in DropdownView. Nothing in a folder list can
            // produce one, so the arm exists to keep the switch exhaustive
            // rather than to offer anything.
            return []
        }
    }

    // MARK: Section authoring

    @ViewBuilder
    private func sectionField(_ folderID: UUID) -> some View {
        NewSectionField(
            draft: $newSectionDraft,
            create: {
                guard let name = store.createSection(newSectionDraft, inFolder: folderID) else { return }
                addingSectionIn = nil
                newSectionDraft = ""
                store.setFolderCollapsed(folderID, false)
                onSelect(name)
            },
            cancel: {
                addingSectionIn = nil
                newSectionDraft = ""
                // §3: no section means no folder.
                store.pruneEmptyFolders()
            }
        )
    }

    // MARK: Actions

    private func createFolder() {
        guard let f = store.createFolder(named: newFolderDraft) else { return }
        addingFolder = false
        newFolderDraft = ""
        // §3 — a folder with no sections is not a thing. Rather than create an
        // empty folder and hope, the field immediately asks for its first
        // section. Cancelling that field leaves the folder empty, and the
        // prune takes it straight back out.
        addingSectionIn = f.id
        store.setFolderCollapsed(f.id, false)
    }
}