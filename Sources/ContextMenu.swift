import SwiftUI
import AppKit

// MARK: - Right-click context menus
//
// Why this file exists rather than SwiftUI's .contextMenu: the system modifier
// opens a native NSMenu, which macOS draws itself — no panel gradient, no
// Pixelify heading, no leaf accent. The Stardew palette would not survive it.
// So the panel catches the right button and opens its OWN menu in its own
// chrome. That is the same reasoning that keeps the rename and new-folder
// fields in the panel instead of in an alert: one surface, one theme.
//
// Resource note: nothing here runs on a timer. The catcher is an inert NSView
// that only answers the right button, and the card is one view that appears on
// demand and disappears on the next click.

// MARK: What was right-clicked

struct ContextTarget: Identifiable, Equatable {
    enum Kind: Equatable {
        case folder(UUID)
        case section(String)
        /// The Unfiled pile. Its own kind because it is NOT a folder: it can
        /// be neither renamed nor deleted, so a folder's menu would offer two
        /// rows that cannot work on it.
        case pile
        /// One of the seven forest day columns. Its own kind because a day is
        /// not a section either: the rows it offers are the sections THAT day
        /// grew, which no other menu can name.
        case day(Int)
    }
    let kind: Kind
    /// The name shown as the card's heading.
    let title: String

    var id: String {
        switch kind {
        case .folder(let id): return "folder:\(id.uuidString)"
        case .section(let name): return "section:\(name)"
        case .pile: return "pile"
        case .day(let i): return "day:\(i)"
        }
    }
}

// MARK: The catcher

/// A transparent view that claims the RIGHT button and lets every other click
/// fall through to the SwiftUI control underneath.
///
/// `hitTest` returning nil is what makes the passthrough work: for anything
/// that is not a right mouse down the view is simply not there, so the row's
/// own Start button keeps behaving exactly as it did.
struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: (_ yInView: CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = CatcherView()
        v.onRightClick = onRightClick
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatcherView)?.onRightClick = onRightClick
    }

    final class CatcherView: NSView {
        var onRightClick: ((CGFloat) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent else { return nil }
            return e.type == .rightMouseDown ? self : nil
        }

        override func mouseDown(with event: NSEvent) {
            guard event.type == .rightMouseDown else {
                super.mouseDown(with: event)
                return
            }
            // Report in the view's own flipped-ish coordinates, measured from
            // the top, which is what the card's offset is added to.
            let p = convert(event.locationInWindow, from: nil)
            onRightClick?(bounds.height - p.y)
        }
    }
}

/// Resolve a right-click that landed in `content` to the row catcher under the
/// cursor, and fire it.
///
/// The catchers claim the right button from `hitTest`, which only works when
/// the hit test descends through SwiftUI's hosting view into the representable.
/// When it does not, the click is swallowed and no menu opens — the row looks
/// completely inert. Resolving the row by geometry instead works either way,
/// which is why the panel's event monitor routes through here rather than
/// depending on the hit test.
extension View {
    /// Makes any row right-clickable.
    ///
    /// ONE mechanism for the whole app rather than a per-view overlay: the
    /// catcher is pure geometry, `RightClickRouter` finds it by frame, and the
    /// caller decides what the target is and where its card anchors. Every list
    /// in Timber — the folder browser, the history lenses, the forest — uses
    /// this, so a new row becomes right-clickable by adding one line.
    func rightClick(_ onFire: @escaping @Sendable (CGFloat) -> Void) -> some View {
        overlay(RightClickCatcher(onRightClick: onFire))
    }
}

enum RightClickRouter {
    /// Returns true when a catcher was found under the point and fired.
    @discardableResult
    static func route(_ pInContent: NSPoint, in content: NSView) -> Bool {
        // Catchers sit at arbitrary depths, each with its frame in its own
        // superview's coordinates, so convert every one into content space.
        var found: RightClickCatcher.CatcherView?
        func walk(_ v: NSView) {
            if found == nil, let c = v as? RightClickCatcher.CatcherView {
                if c.convert(c.bounds, to: content).contains(pInContent) { found = c }
            }
            v.subviews.forEach(walk)
        }
        walk(content)

        guard let catcher = found, let callback = catcher.onRightClick else { return false }
        let local = catcher.convert(pInContent, from: content)
        // Measured from the top, matching what CatcherView.mouseDown reports.
        callback(catcher.bounds.height - local.y)
        return true
    }
}

// MARK: The card

/// One row inside the context card.
struct ContextMenuItem: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    var accent: Color = Theme.cream
    var destructive: Bool = false
    let action: () -> Void
}

/// The themed menu itself: panel gradient, cream ink, leaf for the positive
/// action, berry for the destructive one, and a divider drawn as a 1px stroke
/// in the app's own line colour rather than the system's grey.
struct ContextMenuCard: View {
    let target: ContextTarget
    let items: [ContextMenuItem]
    let onDismiss: () -> Void

    /// Row height the card is laid out with, so a caller can clamp against the
    /// card's REAL height instead of a guess. A section menu with five folders
    /// to move to is eight rows tall — taller than the browser it rides over —
    /// and a fixed clamp put "Delete section" off the bottom of it. That is
    /// exactly the "only a Move option, no way to delete" report.
    static let rowHeight: CGFloat = 23
    static let headerHeight: CGFloat = 26
    static let maxBody: CGFloat = 208

    /// The card's rendered height for a given menu: header, dividers, rows,
    /// capped at `maxBody` — beyond which the rows scroll rather than overflow.
    static func height(for items: [ContextMenuItem]) -> CGFloat {
        let rows = CGFloat(items.count) * rowHeight
            + CGFloat(max(0, items.count - 1))   // 1px dividers
        return headerHeight + min(rows, maxBody)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: target.kind.kindSymbol)
                    .font(Theme.symbol(10, .semibold))
                    .foregroundStyle(Theme.amber)
                Text(target.title)
                    .font(Theme.display(11, .semibold))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(Theme.symbol(9, .bold))
                        .foregroundStyle(Theme.creamFaint)
                }
                .buttonStyle(PressStyle())
                // §3a: the wash without the lean — a 2 pt slide on a 12 pt
                // glyph reads as a jump, not a nudge.
                .hoverRow(lean: 0)
                .help("Close")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            ScrollView(.vertical, showsIndicators: items.count > 8) {
            VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 {
                    Rectangle()
                        .fill(Theme.stroke.opacity(0.5))
                        .frame(height: 1)
                        .padding(.horizontal, 6)
                }
                Button { onDismiss(); item.action() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(Theme.symbol(10))
                            .foregroundStyle(item.accent)
                            .frame(width: 13)
                        Text(item.title)
                            .font(Theme.body(11))
                            .foregroundStyle(item.accent)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                // §6: press feedback on the row itself. A menu row that does
                // not respond under the finger reads as a dead control — which
                // is the same complaint as the missing Delete row, so the rows
                // get the same care the rows got.
                .buttonStyle(PressStyle())
                // §3a: and hover feedback, because a pointer is not a finger —
                // it can rest on a row before it commits, and eight identical
                // rows need to be able to say which one that is.
                .hoverRow()
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Self.maxBody)
        }
        .background(
            LinearGradient(colors: [Theme.surfaceHi, Theme.surface],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: Theme.radiusCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard)
                .stroke(Theme.stroke, lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard)
                .stroke(Theme.cream.opacity(0.06), lineWidth: 1)
                .blur(radius: 2)
                .padding(1)
        )
        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
        .frame(width: 168)
        // §6: the card rides OVER the panel, so it lands rather than blinks in.
        // A menu that appears with no motion reads as a glitch in the layout;
        // one that scales up from just under full size reads as an object
        // arriving. Cheap: a transform on a view that is already composited.
        .entrance()
    }
}

private extension ContextTarget.Kind {
    var kindSymbol: String {
        switch self {
        case .folder: return "folder"
        case .section: return "leaf"
        case .pile: return "tray"
        case .day: return "tree"
        }
    }
}

// MARK: What each menu offers
//
// The item lists live HERE rather than inside FolderBrowser so they can be
// read and rendered without driving the panel. That is the only reason for
// the indirection: §3's menus are a user-facing contract ("Start tracking,
// Rename, Delete, New section inside, Collapse/expand, Move to another
// folder"), and a contract worth having is worth being able to assert on.
// FolderBrowser supplies the callbacks; everything about the menu's SHAPE is
// here, in one place, next to the card that draws it.
@MainActor
enum FolderMenus {

    /// Callbacks the browser owns. All optional-free: a menu that offers an
    /// action must be given one, so no row can quietly do nothing.
    struct FolderActions {
        var onStart: () -> Void
        var onNewSection: () -> Void
        var onRename: () -> Void
        var onCollapse: () -> Void
        var onArchive: () -> Void
        var onDelete: () -> Void
    }

    struct SectionActions {
        var onStart: () -> Void
        var onRename: () -> Void
        /// One row per OTHER folder, plus one back to Unfiled.
        var onMove: (UUID?) -> Void
        var onArchive: () -> Void
        var onDelete: () -> Void
    }

    /// A forest day's callbacks. Far fewer than a section's, and that is the
    /// point: a day cannot be renamed, moved, archived or deleted, because it
    /// is not a thing you own — it is a thing that happened.
    struct DayActions {
        var onDetail: () -> Void
        var onStart: (String) -> Void
    }

    /// Takes the folder's ID rather than the Folder itself, and re-resolves it
    /// from the store. A caller that holds a Folder value can hand over a
    /// stale one — folded state included — and the menu would then offer
    /// "Collapse" on a folder that is already folded. Resolving here means the
    /// rows always describe the folder as it is RIGHT NOW.
    static func folder(_ store: SessionStore, _ folderID: UUID, _ a: FolderActions) -> [ContextMenuItem]? {
        guard let folder = store.orderedFolders.first(where: { $0.id == folderID }) else { return nil }
        var items: [ContextMenuItem] = []

        // Start tracking starts the folder's DEFAULT section — the one with
        // the most recorded time in it, which is what "default" means when
        // nothing has been configured. An empty folder has no default, so the
        // row opens the new-section field instead of failing quietly.
        items.append(ContextMenuItem(
            title: "Start tracking",
            symbol: "play.fill",
            accent: Theme.leaf
        ) {
            if store.defaultSection(in: folder.id) == nil {
                a.onNewSection()
            } else {
                a.onStart()
            }
        })

        items.append(ContextMenuItem(
            title: "New section inside",
            symbol: "plus",
            accent: Theme.leaf
        ) { a.onNewSection() })

        items.append(ContextMenuItem(
            title: "Rename",
            symbol: "pencil",
            accent: Theme.amber
        ) { a.onRename() })

        // Collapse/expand is one row whose word and glyph follow the state it
        // will produce, so it never reads as "Collapse" while already folded.
        items.append(ContextMenuItem(
            title: folder.collapsed ? "Expand" : "Collapse",
            symbol: folder.collapsed ? "chevron.down" : "chevron.up",
            accent: Theme.cream
        ) { a.onCollapse() })

        // Archive before Delete: the reversible action sits above the
        // irreversible one, so the two never read as one gesture.
        items.append(ContextMenuItem(
            title: "Archive folder",
            symbol: "archivebox",
            accent: Theme.sky
        ) { a.onArchive() })

        items.append(ContextMenuItem(
            title: "Delete folder",
            symbol: "trash",
            accent: Theme.berry,
            destructive: true
        ) { a.onDelete() })

        return items
    }

    /// The Unfiled pile's menu. Shorter than a folder's, deliberately: a pile
    /// cannot be renamed or deleted, so offering those rows would be a lie.
    /// What it CAN do is take a new section (which lands unfiled, by
    /// definition) and get out of the way.
    static func pile(_ store: SessionStore,
                     collapsed: Bool,
                     onNewSection: @escaping () -> Void,
                     onCollapse: @escaping () -> Void) -> [ContextMenuItem] {
        [
            ContextMenuItem(
                title: "New section here",
                symbol: "plus",
                accent: Theme.leaf
            ) { onNewSection() },

            ContextMenuItem(
                title: collapsed ? "Expand" : "Collapse",
                symbol: collapsed ? "chevron.down" : "chevron.up",
                accent: Theme.cream
            ) { onCollapse() },
        ]
    }

    static func section(_ store: SessionStore, _ label: String, _ a: SectionActions) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = [
            ContextMenuItem(
                title: "Start tracking",
                symbol: "play.fill",
                accent: Theme.leaf
            ) { a.onStart() },

            ContextMenuItem(
                title: "Rename",
                symbol: "pencil",
                accent: Theme.amber
            ) { a.onRename() },
        ]

        // Move to another folder — the nice-to-have, and cheap once the card
        // exists: one row per other folder, plus the way back to Unfiled.
        let others = store.orderedFolders.filter { store.folderID(for: label) != $0.id }
        for f in others {
            items.append(ContextMenuItem(
                title: "Move to \(f.name)",
                symbol: "arrow.right.to.line",
                accent: Theme.sky
            ) { a.onMove(f.id) })
        }
        if others.contains(where: { $0.id == store.folderID(for: label) }) || store.folderID(for: label) != nil {
            items.append(ContextMenuItem(
                title: "Move to Unfiled",
                symbol: "arrow.right.to.line",
                accent: Theme.creamDim
            ) { a.onMove(nil) })
        }

        items.append(ContextMenuItem(
            title: "Archive section",
            symbol: "archivebox",
            accent: Theme.sky
        ) { a.onArchive() })

        items.append(ContextMenuItem(
            title: "Delete section",
            symbol: "trash",
            accent: Theme.berry,
            destructive: true
        ) { a.onDelete() })

        return items
    }

    /// One of the seven forest day columns.
    ///
    /// Re-resolved from the store by index, for the same reason `folder` takes
    /// an id: the panel holds a snapshot of the week, and a row built from it
    /// could offer a section that day has since stopped containing.
    ///
    /// The rows are the day's own story rather than a CRUD set — open the tree
    /// it grew, or restart any of the sections that day was made of. An empty
    /// day has no tree and no sections, so it offers the section you track
    /// most: a right-click that opened nothing would read as a broken menu.
    static func day(_ store: SessionStore, _ index: Int, _ a: DayActions) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        let tree = store.dayTree(index)

        if tree != nil {
            items.append(ContextMenuItem(
                title: "Tree detail",
                symbol: "tree",
                accent: Theme.sky
            ) { a.onDetail() })
        }

        let labels: [String]
        if let tree {
            // Capped so the card stays inside `maxBody`: one detail row plus
            // five starts is six rows, 168pt, with the cap at 208 to spare.
            labels = tree.sections.prefix(5).map { $0.label }
        } else {
            labels = Array(store.allLabels.prefix(1))
        }

        for label in labels {
            items.append(ContextMenuItem(
                title: "Start \(label)",
                symbol: "play.fill",
                accent: Theme.leaf
            ) { a.onStart(label) })
        }

        return items
    }
}