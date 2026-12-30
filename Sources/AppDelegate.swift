import AppKit
import UserNotifications
import SwiftUI
import Combine

// MARK: - AppDelegate / orchestration
// NSStatusItem (pixel-tree icon) + transient NSPopover hosting the SwiftUI
// dropdown. Same pattern as SymbolMenuBar: proven on this machine.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let store = SessionStore.shared

    private let panelWidth: CGFloat = 340

    // MARK: Icon animation state
    //
    // The icon is re-rasterised only when the (stage, sway) pair actually
    // changes, and the store's ticker only runs while a session is live — so
    // an idle menu bar does no work at all. No busy-wait, no redraw storm.
    private var cancellables = Set<AnyCancellable>()
    private var lastIconKey = ""
    private var rightClickMonitor: Any?

    /// 18 pt on a 9-wide grid = 2 device pixels per grid pixel at 1x, and the
    /// 4x representation maps 1:1 at 2x. Pixel-perfect on both displays, and
    /// narrower than the old 12-wide icon.
    private let iconPointWidth: CGFloat = 18

    func setup() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = TreeSpecies.menuIcon(stage: 0, pointWidth: iconPointWidth)
            button.imagePosition = .imageOnly
            button.toolTip = "Timber — focus tracker"
            button.action = #selector(togglePopover(_:))
            button.target = self
            // Left click toggles the panel. Right click is handled by a local
            // monitor below — setting statusItem.menu would steal the left
            // click and kill the popover toggle.
            button.sendAction(on: [.leftMouseUp])
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        // §6: the popover's lifecycle owns the ambient pulse. The panel is the
        // only place ambient motion is visible, so showing it starts the one
        // clock the app has and closing it stops that clock — which is what
        // makes "nothing spins a timer when the app is idle" true by
        // construction rather than by discipline.
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: DropdownView().environmentObject(store)
        )

        installMainMenu()
        bindIcon()
        installRightClickMenu()
        installIdleWatcher()
        // §3c: arm the weekly summary — Sunday evening the forest counts
        // itself. Re-armed after every start and stop, so the numbers are
        // never more than a session stale.
        WeeklySummaryScheduler.rearm(from: store)

        // Verification hook: TIMBER_AUTOOPEN=1 opens the panel shortly after launch.
        if ProcessInfo.processInfo.environment["TIMBER_AUTOOPEN"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showPopover()
            }
        }
    }

    // MARK: Menu bar icon — stage-aware, gently swaying

    private func bindIcon() {
        // `store.now` only ticks while a session is running, so it is the one
        // thing that can drive an animation — and it stops by itself when the
        // session ends or is paused.
        Publishers.Merge3(
            store.$now.map { _ in () },
            store.$activeStart.map { _ in () },
            store.$pausedAt.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.refreshIcon() }
        .store(in: &cancellables)

        refreshIcon()
    }

    private func refreshIcon() {
        guard let button = statusItem?.button else { return }

        // The menu bar shows the SAME tree the panel does, so it grows on the
        // day's cumulative time too — not on this one run. Stopping and
        // starting again therefore does not shrink the icon back to a sprout.
        // Still zero work when idle: `isRunning` gates it, and `lastIconKey`
        // below means a redraw only happens when the stage or sway changes.
        let stage = store.isRunning ? Growth.stage(forMinutes: store.todayMinutes) : 0

        // Sway in the SAME vocabulary the forest uses — rest, right, rest,
        // left — so the menu-bar tree and the panel tree move like one tree
        // seen from two distances. Driven by the store's own clock, which only
        // ticks while a session is running, so this costs nothing when idle.
        // Frozen while paused: the tree is resting.
        let sway: Int
        if store.isRunning && !store.isPaused {
            let beat = Int(store.now.timeIntervalSinceReferenceDate / 0.9)
            sway = Motion.sway(beat: beat, lane: 0)
        } else {
            sway = 0
        }

        let key = "\(stage)|\(sway)"
        guard key != lastIconKey else { return }   // unchanged → no redraw
        lastIconKey = key
        button.image = TreeSpecies.menuIcon(stage: stage, sway: sway,
                                            pointWidth: iconPointWidth)
    }

    // MARK: Quit paths (no visible Quit button in the panel)

    /// Cmd+Q. The app is an accessory (LSUIElement) with no menu bar of its
    /// own, so a minimal main menu is what gives the shortcut a home.
    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Timber",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    /// Right-click (or Ctrl-click) the menu bar icon for the same escape hatch.
    ///
    /// The same monitor also serves right-clicks INSIDE the open panel. The
    /// rows carry their own `CatcherView`, which claims the right button from
    /// `hitTest` — but that only works if the hit test descends through
    /// SwiftUI's hosting view into the representable, and when it does not the
    /// click is silently swallowed and the menu never opens. A local monitor
    /// runs before the window dispatches anything, so resolving the row here
    /// works whether or not the hit test cooperates.
    /// §2: hand the idle watcher the live store and start its 20-second poll.
    ///
    /// The category has to be registered before the first notification is
    /// posted, or the Rewind/Ignore buttons arrive without their actions.
    private func installIdleWatcher() {
        let centre = UNUserNotificationCenter.current()
        centre.setNotificationCategories([RewindActions.category])
        IdleWatcher.shared.store = store
        IdleWatcher.shared.start()
    }

    private func installRightClickMenu() {
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self else { return event }

            // The status-bar icon: the escape-hatch menu.
            if let button = self.statusItem?.button, let window = button.window {
                let frameInScreen = window.convertToScreen(
                    button.convert(button.bounds, to: nil))
                if frameInScreen.contains(NSEvent.mouseLocation) {
                    self.showStatusMenu()
                    return nil
                }
            }

            // Inside the panel: hand the click to whichever row catcher is
            // under the cursor, and consume it so nothing else reacts.
            return handleRightClickInPanel(event)
        }
    }

    /// Returns the event unchanged when no catcher was under the cursor, so it
    /// carries on to normal dispatch; nil once the panel's menu has opened.
    private func handleRightClickInPanel(_ event: NSEvent) -> NSEvent? {
        guard popover.isShown,
              let content = popover.contentViewController?.view else { return event }
        let pInContent = content.convert(NSEvent.mouseLocation, from: nil)
        guard RightClickRouter.route(pInContent, in: content) else { return event }
        return nil
    }

    private func showStatusMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()

        let title = store.isRunning
            ? "Growing — \(DropdownView.clock(store.elapsed))"
            : "Timber"
        let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let show = NSMenuItem(title: "Show panel",
                              action: #selector(menuTogglePanel),
                              keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())

        // Target nil → the responder chain carries it to NSApplication.
        menu.addItem(NSMenuItem(title: "Quit Timber",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))

        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }

    @objc private func menuTogglePanel() { showPopover() }

    // MARK: Panel

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        if let vc = popover.contentViewController {
            vc.view.layoutSubtreeIfNeeded()
            let fit = vc.view.fittingSize
            let h = (fit.height.isFinite && fit.height > 120) ? min(fit.height, 640) : 520
            popover.contentSize = NSSize(width: panelWidth, height: h)
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: - §6 Popover lifecycle → the ambient pulse

    /// The panel opening is the moment ambient motion becomes visible, so this
    /// is the moment the single clock starts.
    func popoverDidShow(_ notification: Notification) {
        MotionPulse.shared.start()
    }

    /// And the panel closing is the moment it stops. Nothing else in the app
    /// owns a repeating timer while the panel is shut: the menu-bar icon is
    /// driven by the store's own clock, which only ticks while a session is
    /// actually running.
    func popoverDidClose(_ notification: Notification) {
        MotionPulse.shared.stop()
    }
}