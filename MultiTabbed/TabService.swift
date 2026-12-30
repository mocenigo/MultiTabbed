//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.

import Cocoa

/// Owns the live document windows, creates their tabs, and parks or
/// restores windows in the Tab Dock.
@MainActor
class TabService: TabDelegate {

    struct ManagedWindow {
        /// Keep the controller around to store a strong reference to it
        let windowController: NSWindowController

        /// Keep the window around to identify instances of this type
        let window: NSWindow

        /// React to window closing, auto-unsubscribing on dealloc
        let closingSubscription: NotificationToken
    }

    fileprivate(set) var managedWindows: [ManagedWindow] = []

    /// Windows parked in the Tab Dock are managed here while hidden.
    /// Injected by the app delegate so the store outlives this service.
    let dockStore: TabDockStore

    /// Returns the main window of the managed window stack.
    /// Falls back the first element if no window is main. Note that this would
    /// likely be an internal inconsistency we gracefully handle here.
    var mainWindow: NSWindow? {
        let mainManagedWindow = managedWindows
            .first { $0.window.isMainWindow }

        // In case we run into the inconsistency, let it crash in debug mode so we
        // can fix our window management setup to prevent this from happening.
        assert(mainManagedWindow != nil || managedWindows.isEmpty)

        return (mainManagedWindow ?? managedWindows.first)
            .map { $0.window }
    }

    init(initialWindowController: WindowController, dockStore: TabDockStore) {
        self.dockStore = dockStore
        dockStore.tabService = self
        precondition(addManagedWindow(windowController: initialWindowController) != nil)
    }

    /// Inserts a window controller's window as a new tab of the target.
    func createTab(newWindowController: WindowController,
                   inWindow window: NSWindow,
                   ordered orderingMode: NSWindow.OrderingMode) {

        guard let newWindow = addManagedWindow(windowController: newWindowController)?.window else { preconditionFailure() }

        window.addTabbedWindow(newWindow, ordered: orderingMode)
        newWindow.makeKeyAndOrderFront(nil)
    }

    // MARK: Tab Dock

    /// Hides the window and parks its controller in the Tab Dock,
    /// keeping the controller (and thus the window) alive.
    func collectInDock(windowController: WindowController) {
        guard let window = windowController.window,
              let managedIndex = managedWindows.firstIndex(where: { $0.window === window })
        else { return }

        let thumbnail = window.snapshotImage()

        // Dropping the management entry also ends the willClose subscription.
        managedWindows.remove(at: managedIndex)

        // Detach from its tab group, then hide the parked window.
        // (moveTabToNewWindow misbehaves for ungrouped windows.)
        if (window.tabbedWindows?.count ?? 0) > 1 {
            window.moveTabToNewWindow(nil)
        }
        window.orderOut(nil)

        dockStore.add(windowController: windowController, thumbnail: thumbnail)
    }

    /// Extracts a parked tab from the dock: as a tab of the target window,
    /// or as its own window when there is no target.
    func restoreDockedTab(id: UUID, inWindow targetWindow: NSWindow?) {
        guard let windowController = dockStore.removeTab(id: id) else { return }

        if let targetWindow, targetWindow !== windowController.window {
            createTab(newWindowController: windowController,
                      inWindow: targetWindow,
                      ordered: .above)
        } else {
            _ = addManagedWindow(windowController: windowController)
            windowController.showWindow(nil)
            windowController.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Registers a window controller, subscribing to its window's closing.
    private func addManagedWindow(windowController: WindowController) -> ManagedWindow? {

        guard let window = windowController.window else { return nil }

        let subscription = NotificationCenter.default.observe(name: NSWindow.willCloseNotification, object: window) { [unowned self] notification in
            // NSWindow.willCloseNotification is posted on the main thread.
            let closingWindow = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let closingWindow = closingWindow else { return }
                self.removeManagedWindow(forWindow: closingWindow)
            }
        }
        let management = ManagedWindow(
            windowController: windowController,
            window: window,
            closingSubscription: subscription)
        managedWindows.append(management)

        windowController.tabDelegate = self

        return management
    }

    /// Drops the management entry for a closed window.
    private func removeManagedWindow(forWindow window: NSWindow) {
        managedWindows.removeAll(where: { $0.window === window })
    }

}
