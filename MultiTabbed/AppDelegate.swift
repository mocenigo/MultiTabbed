//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//  Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import Cocoa

/// Owns the demo's services, installs the Dock menu, and answers the
/// menu-bar fallbacks when no window can.
@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {

    var tabService: TabService!
    private var dockPanelController: TabDockPanelController!
    private var utilityDocking: UtilityDockingController!

    /// Owns the parked-tab store so it survives tab-service replacements:
    /// the Tab Dock panel shows this store, whichever service is active.
    private let dockStore = TabDockStore()

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        replaceTabServiceWithInitialWindow()
        dockPanelController = TabDockPanelController(store: dockStore)

        utilityDocking = UtilityDockingController()
        utilityDocking.documentWindows = { [weak self] in
            guard let self, let tabService = self.tabService else { return [] }
            return tabService.managedWindows.map(\.window).filter { $0.isVisible }
        }
        utilityDocking.showAllInitially()

        installDockMenu()
    }

    /// Fallback for the menu bar action when all windows are closed.
    @IBAction func newWindowForTab(_ sender: Any?) {

        if let existingWindow = tabService.mainWindow {
            tabService.createTab(newWindowController: WindowController.create(),
                                 inWindow: existingWindow,
                                 ordered: .above)
        } else if let parkedTab = dockStore.dockedTabs.first {
            // All windows are gone, but parked tabs remain: bring one back.
            dockStore.extractAsWindow(id: parkedTab.id)
        } else {
            replaceTabServiceWithInitialWindow()
        }
    }

    /// Dock ▸ Toggle Tab Dock: shows or hides the parked-tab panel.
    @IBAction func toggleTabDock(_ sender: Any?) {
        dockPanelController.togglePanel()
    }

    /// Dock ▸ Toolbox/Inspector/Snippets: shows or hides a utility window.
    @IBAction func toggleUtility(_ sender: NSMenuItem) {
        guard let kind = UtilityKind(rawValue: sender.tag) else { return }
        utilityDocking.toggle(kind: kind)
    }

    /// Opens the initial window and starts a fresh tab service.
    private func replaceTabServiceWithInitialWindow() {
        let windowController = WindowController.create()
        windowController.showWindow(self)
        tabService = TabService(initialWindowController: windowController, dockStore: dockStore)
    }

    /// Builds the Dock menu at runtime.
    private func installDockMenu() {
        // Responder chain: acts on the key window's window controller.
        let collectItem = NSMenuItem(
            title: "Collect Tab in Dock",
            action: #selector(WindowController.collectTabInDock(_:)),
            keyEquivalent: "d")

        let toggleItem = NSMenuItem(
            title: "Toggle Tab Dock",
            action: #selector(AppDelegate.toggleTabDock(_:)),
            keyEquivalent: "D")

        let dockMenu = NSMenu(title: "Dock")
        dockMenu.addItem(collectItem)
        dockMenu.addItem(toggleItem)
        dockMenu.addItem(.separator())
        for (index, kind) in UtilityKind.allCases.enumerated() {
            let utilityItem = NSMenuItem(
                title: kind.title,
                action: #selector(AppDelegate.toggleUtility(_:)),
                keyEquivalent: String(index + 1))
            utilityItem.tag = kind.rawValue
            dockMenu.addItem(utilityItem)
        }

        let dockMenuItem = NSMenuItem(title: "Dock", action: nil, keyEquivalent: "")
        dockMenuItem.submenu = dockMenu
        NSApp.mainMenu?.addItem(dockMenuItem)
    }

}
