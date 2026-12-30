import SwiftUI

// MARK: - Collapsible folder sections
//
// One component, used by both the menu's start form and the history rundown,
// so "Uni" looks and behaves the same in both places.
//
// Everything here is filing only. A section's × hides a *section* from the
// picker; a folder's Delete unfiles its sections. Neither path touches
// `sessions`, which is why the spec's "deleting a folder keeps its recorded
// sessions" holds by construction rather than by care.

// MARK: Section chrome

/// The clickable bar a section hangs off: disclosure chevron, name, count.
struct SectionHeader: View {
    let title: String
    let count: Int
    let expanded: Bool
    let toggle: () -> Void
    var accent: Color = Theme.amber
    /// What `count` counts. The start menu counts categories; the history's
    /// folder lens counts sessions. Hardcoding "categories" there made a
    /// 2-category folder with 3 sessions read as "3 categories".
    var countNoun: String = "sections"
    /// Right-hand trailing controls (folder menu, "new folder", …).
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 5) {
            Button(action: toggle) {
                HStack(spacing: 5) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(Theme.symbol(9, .bold))
                        .foregroundStyle(accent.opacity(0.85))
                    Text(title)
                        .font(Theme.display(11, .semibold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    Text(countText)
                        .font(Theme.body(9))
                        .foregroundStyle(Theme.creamFaint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if let trailing { trailing }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            accent.opacity(0.10),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
    }

    /// "3 categories" / "1 session" / "2 sessions" — the noun comes from the
    /// caller because a section counts different things in different views.
    private var countText: String {
        let noun = count == 1 ? String(countNoun.dropLast()) : countNoun
        return "\(count) \(noun)"
    }
}

// MARK: Category row

/// One category inside a section: name, rate, billable dot, start button,
/// and a menu carrying the filing actions.
struct CategoryRow: View {
    let label: String
    let start: () -> Void
    var detail: String? = nil
    var rate: Double? = nil
    var hidden: Bool = false
    /// Nil when the caller has no filing UI (e.g. a search result list).
    var fileMenu: AnyView? = nil
    /// Starred sections sort to the top of their list and wear this marker.
    var favourite: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: start) {
                HStack(spacing: 5) {
                    if favourite {
                        // The same SF Symbol language the row's other icons
                        // speak (folder, pencil, trash), so a starred section
                        // does not look like it came from another app.
                        Image(systemName: "star.fill")
                            .font(Theme.symbol(8))
                            .foregroundStyle(Theme.amber)
                    }
                    Text(label)
                        .font(Theme.body(11, hidden ? .regular : .medium))
                        .foregroundStyle(hidden ? Theme.creamFaint : Theme.cream)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let detail {
                        Text(detail)
                            .font(Theme.body(9))
                            .foregroundStyle(Theme.creamFaint)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hidden ? "Hidden from the picker — start it anyway"
                         : "Start recording \(label)")

            Spacer(minLength: 4)

            if let rate, rate > 0 {
                Text(Self.money(rate))
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.amber.opacity(0.9))
            }

            if let fileMenu { fileMenu }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // §3a: hover feedback on every section row in the browser. The inset
        // stays at zero on purpose — the row already carries its own padding
        // and the cards were measured at these widths, so growing it here
        // would shift the whole list to give a wash somewhere to breathe.
        .hoverRow()
    }

    static func money(_ v: Double) -> String {
        // No currency symbol: Timber never guesses a locale's currency, and
        // the rate is whatever the user typed. "£"/"$" would be a lie for
        // anyone else.
        String(format: v == v.rounded() ? "%.0f/h" : "%.2f/h", v)
    }
}

// MARK: The folder menu

/// Right-hand menu on a folder header: rename, delete, collapse all.
struct FolderMenu: View {
    @EnvironmentObject var store: SessionStore
    let folder: Folder
    @Binding var renaming: UUID?
    @Binding var renameDraft: String

    var body: some View {
        Menu {
            Button("Rename…") {
                renameDraft = folder.name
                renaming = folder.id
            }
            Button(folder.collapsed ? "Expand" : "Collapse") {
                store.toggleFolderCollapse(folder.id)
            }
            Divider()
            Button("Delete folder") { store.deleteFolder(folder.id) }
        } label: {
            Image(systemName: "ellipsis")
                .font(Theme.symbol(10, .semibold))
                .foregroundStyle(Theme.creamFaint)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Rename or delete this folder — its sessions are kept either way")
    }
}

// MARK: The move-to-folder menu

/// Sits on each category row: star it, rename it, delete it, or file it into
/// a folder.
///
/// This is the SAME surface in the Unfiled pile and inside a folder's
/// contents, because both lists build their rows through one `sectionRow`.
/// That is what keeps the three item actions here rather than duplicated into
/// a second menu somewhere else — one pattern, two places.
struct MoveMenu: View {
    @EnvironmentObject var store: SessionStore
    let label: String
    /// Inline rename and delete belong to the list that owns the row: the
    /// rename field replaces the row in place, and a delete needs the list to
    /// redraw. Nil hides the row, for callers with no filing UI.
    var onRename: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        let current = store.folderID(for: label)
        let faved = store.isSectionFavourite(label)
        Menu {
            Button {
                store.toggleSectionFavourite(label)
            } label: {
                Label(faved ? "Unfavourite" : "Favourite",
                      systemImage: faved ? "star.slash" : "star")
            }
            if let onRename {
                Button { onRename() } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
            if let onDelete {
                Button { onDelete() } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            Divider()
            Button {
                store.moveCategory(label, toFolder: nil)
            } label: {
                Label("Unfiled", systemImage: current == nil ? "checkmark" : "")
            }
            ForEach(store.orderedFolders) { f in
                Button {
                    store.moveCategory(label, toFolder: f.id)
                } label: {
                    Label(f.name, systemImage: f.id == current ? "checkmark" : "")
                }
            }
        } label: {
            Image(systemName: "folder")
                // .semibold, not .regular: the folder header's ellipsis is the
                // other row menu affordance and it is semibold, and at 10pt on
                // a dark surface a regular-weight outline reads as a hairline
                // next to it. Same size, same weight, same job — one pattern.
                .font(Theme.symbol(10, .semibold))
                .foregroundStyle(Theme.creamFaint)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Star, rename, delete or move \(label) — recorded time is untouched")
    }
}

// MARK: New-folder prompt

/// Inline "name your folder" field. Kept in the panel rather than an alert so
/// the panel stays the only surface — a modal over a menu bar popover fights
/// the popover's own dismissal.
struct NewFolderField: View {
    @Binding var draft: String
    let create: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "folder.badge.plus")
                .font(Theme.symbol(11))
                .foregroundStyle(Theme.amber)
            TextField("Folder name — e.g. Uni, Work, Personal", text: $draft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(Theme.body(11))
                .onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    create()
                }
            Button("Add") { create() }
                .controlSize(.small)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { cancel() } label: {
                Image(systemName: "xmark")
                    .font(Theme.symbol(10, .semibold))
                    .foregroundStyle(Theme.creamFaint)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 1)
    }
}

// MARK: Rename prompt

struct RenameFolderField: View {
    @Binding var draft: String
    let save: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "pencil")
                .font(Theme.symbol(10))
                .foregroundStyle(Theme.amber)
            TextField("Folder name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(Theme.body(11))
                .onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    save()
                }
            Button("Save") { save() }
                .controlSize(.small)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { cancel() } label: {
                Image(systemName: "xmark")
                    .font(Theme.symbol(10, .semibold))
                    .foregroundStyle(Theme.creamFaint)
            }
            .buttonStyle(.plain)
        }
    }
}
// MARK: New-section prompt

/// Inline "name your section" field, shown inside the folder it will live in.
/// Same reasoning as NewFolderField: the panel stays the only surface, so a
/// modal over a menu bar popover never gets a chance to fight its dismissal.
struct NewSectionField: View {
    @Binding var draft: String
    let create: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "leaf")
                .font(Theme.symbol(10))
                .foregroundStyle(Theme.leaf)
            TextField("Section name — e.g. EEE Lectures", text: $draft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(Theme.body(11))
                .onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    create()
                }
            Button("Add") { create() }
                .controlSize(.small)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { cancel() } label: {
                Image(systemName: "xmark")
                    .font(Theme.symbol(10, .semibold))
                    .foregroundStyle(Theme.creamFaint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
    }
}

// MARK: Section rename prompt

/// The section counterpart of RenameFolderField. Kept separate rather than
/// parameterised because the two prompt different things and a shared generic
/// would let a folder field say "Section name" by accident.
struct RenameSectionField: View {
    @Binding var draft: String
    let save: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "pencil")
                .font(Theme.symbol(10))
                .foregroundStyle(Theme.amber)
            TextField("Section name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(Theme.body(11))
                .onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    save()
                }
            Button("Save") { save() }
                .controlSize(.small)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { cancel() } label: {
                Image(systemName: "xmark")
                    .font(Theme.symbol(10, .semibold))
                    .foregroundStyle(Theme.creamFaint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
    }
}
