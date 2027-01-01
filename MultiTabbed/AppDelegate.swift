//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//  Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import Cocoa
import os

/// Owns the demo's services, installs the Dock menu, and answers the
/// menu-bar fallbacks when no window can.
@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {

    var tabService: TabService!
    private var dockPanelController: TabDockPanelController!
    var utilityDocking: UtilityDockingController!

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
        applyDockingRegionDefaults()
        utilityDocking.showAllInitially()

        installDockMenu()

        #if DEBUG
        if UserDefaults.standard.string(forKey: "SelfTestDocking") == "YES" {
            DispatchQueue.main.async { self.runDockingSelfTest() }
        }
        #endif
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

    /// The demo's wiring of the programmable docking regions: per-side
    /// defaults keys, applied at launch. Absent keys keep the defaults
    /// (both sides enabled, 220 pt stripes). The checklist drives its
    /// regions cases through these keys.
    private func applyDockingRegionDefaults() {
        let defaults = UserDefaults.standard
        for side in DockSide.allCases {
            let name = side == .left ? "Left" : "Right"
            var region = utilityDocking.region(for: side)
            if defaults.object(forKey: "Docking\(name)Enabled") != nil {
                region.isEnabled = defaults.bool(forKey: "Docking\(name)Enabled")
            }
            if let object = defaults.object(forKey: "Docking\(name)LandingWidth") {
                // Launch arguments land in the argument domain as
                // strings; plist values come back as NSNumber. Accept
                // both; a non-numeric value leaves the region alone.
                if let number = object as? NSNumber {
                    region.landingWidth = number.doubleValue
                } else if let string = object as? String, let value = Double(string) {
                    region.landingWidth = value
                }
            }
            utilityDocking.setRegion(region, for: side)
        }
    }

    /// Dock ▸ Toggle Left Docking (Debug): flips the left region's
    /// enabled flag at runtime — setRegion(_:for:) outside launch, and
    /// the checklist's driver for the mid-run cases.
    @IBAction func toggleLeftDocking(_ sender: Any?) {
        var region = utilityDocking.region(for: .left)
        region.isEnabled.toggle()
        utilityDocking.setRegion(region, for: .left)
    }

    /// Shows the Debug toggle's state in the Dock menu, so a tester
    /// can read which state the next drag will use.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(AppDelegate.toggleLeftDocking(_:)) {
            menuItem.state = utilityDocking.region(for: .left).isEnabled ? .on : .off
        }
        return true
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

        dockMenu.addItem(.separator())
        let toggleLeftItem = NSMenuItem(
            title: "Toggle Left Docking (Debug)",
            action: #selector(AppDelegate.toggleLeftDocking(_:)),
            keyEquivalent: "")
        dockMenu.addItem(toggleLeftItem)

        let dockMenuItem = NSMenuItem(title: "Dock", action: nil, keyEquivalent: "")
        dockMenuItem.submenu = dockMenu
        NSApp.mainMenu?.addItem(dockMenuItem)
    }

    #if DEBUG
    /// Debug-only self-test (run by launching with the SelfTestDocking
    /// launch argument set to YES): docks all three palettes on the
    /// right side and walks the collapse/refit scenarios, logging the
    /// solved geometry to the unified log. Exercises, in order: the
    /// reported uncollapse overflow (a palette extended to the bottom
    /// must give the uncollapsed height back), the extreme case (a
    /// window too short for even the minimum heights keeps its
    /// overflow instead of fighting the layout), the no-restore policy
    /// after the window recovers, a tear-out and redock (the
    /// title-pin handover in both directions), the seam move (the
    /// stack below a dragged seam rides at its sizes, capping at the
    /// floor and restoring live), the bottom-growth policy (the
    /// palettes above give for a bottom palette's uncollapse), a
    /// middle-seam drag (the palettes above the seam stay untouched;
    /// the growth clamps at the floor), and an overflow drag (in a
    /// chain already past the floor the held palette keeps its
    /// height — no snap). The
    /// window frame must never move on its own.
    private let selfTestLog = Logger(
        subsystem: "de.christiantietze.MultiTabbed", category: "selftest")

    private func runDockingSelfTest() {
        func log(_ line: String) {
            selfTestLog.log("\(line, privacy: .public)")
        }
        guard let window = utilityDocking.documentWindows().first else {
            log("SELFTEST no window")
            return
        }
        let snippets = utilityDocking.document(kind: .snippets)
        let inspector = utilityDocking.document(kind: .inspector)
        let toolbox = utilityDocking.document(kind: .toolbox)
        // The column's width after each dock, against the palettes'
        // shaped and solved widths: the column must equal the widest
        // palette exactly — never a few points more.
        func logWidths(_ step: Int) {
            guard let container = window.contentView as? DockingContainerView else { return }
            container.layoutSubtreeIfNeeded()
            log("SELFTEST W\(step) colW=\(container.columnWidth(for: .right)) A_w=\(snippets.panelView.frame.width) B_w=\(inspector.panelView.frame.width) C_w=\(toolbox.panelView.frame.width) A_cw=\(snippets.currentWidth) B_cw=\(inspector.currentWidth) C_cw=\(toolbox.currentWidth)")
        }
        utilityDocking.dock(snippets, inWindow: window, side: .right, at: 0)
        logWidths(1)
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 1)
        logWidths(2)
        utilityDocking.dock(toolbox, inWindow: window, side: .right, at: 2)
        logWidths(3)
        guard let container = window.contentView as? DockingContainerView else {
            log("SELFTEST no container")
            return
        }

        let divider = PaletteDividerView.dividerHeight
        func heights() -> String {
            "A=\(snippets.panelView.heightConstant) B=\(inspector.panelView.heightConstant) C=\(toolbox.panelView.heightConstant)"
        }
        // The bottom handle straddles the last palette's bottom edge.
        func chainBottom() -> CGFloat {
            toolbox.panelView.frame.maxY + divider / 2
        }

        let contentHeight0 = container.bounds.height
        let frameAtStart = window.frame
        log("SELFTEST PH0 contentH=\(contentHeight0) frame=\(frameAtStart) \(heights())")

        // The reported defect: collapse the top palette, extend the
        // bottom one to the window's floor, uncollapse — the palettes
        // below must give the grown height back.
        utilityDocking.toggleCollapse(snippets)
        toolbox.panelView.heightConstant = contentHeight0 - divider
            - snippets.panelView.heightConstant - inspector.panelView.heightConstant
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH1 collapsed+extended \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")

        utilityDocking.toggleCollapse(snippets)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH2 uncollapsed \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height) fits=\(chainBottom() <= container.bounds.height)")

        // The extreme case: a window too short for even the minimum
        // heights. The overflow stays — there is nothing left to give.
        window.setContentSize(NSSize(width: window.frame.width, height: 100))
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH3 short \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height) overflow=\(chainBottom() - container.bounds.height)")
        // The resize path's acceptance check: the constant-derived
        // budget beside the solved side extent (they must match).
        log("SELFTEST EQ PH3 \(container.resizePathEqualityDescription())")

        // The window recovers; the palettes keep their squeezed
        // heights (no restore) and the chain is back inside.
        window.setContentSize(NSSize(width: window.frame.width, height: contentHeight0))
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH4 restored \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")
        log("SELFTEST EQ PH4 \(container.resizePathEqualityDescription())")

        // A tear-out and a redock run the title-pin handover in the
        // undock direction too (the pins flip while the palette is
        // windowless), and adoption once more.
        utilityDocking.tearAway(toolbox)
        utilityDocking.dock(toolbox, inWindow: window, side: .right, at: 2)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH5 torn+redocked \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")

        // The seam move (requirement 10): dragging a seam resizes the
        // palette above and moves the stack below at their sizes,
        // capping bottom-up at the floor.
        let snapshot = container.seamDragStartHeights(above: snippets)
        container.applySeamDrag(above: snippets, toHeight: 300, restoring: snapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH6 seamDown \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")
        container.applySeamDrag(above: snippets, toHeight: 100, restoring: snapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH7 seamBack \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")

        // The bottom-growth policy (requirement 9, "all others give
        // back"): on a tight window, uncollapsing the bottom palette
        // takes the missing height from the palettes above it.
        window.setContentSize(NSSize(width: window.frame.width, height: 250))
        window.contentView?.layoutSubtreeIfNeeded()
        utilityDocking.toggleCollapse(toolbox)
        snippets.panelView.heightConstant = 150
        inspector.panelView.heightConstant = PaletteDividerView.minimumPaletteHeight
        utilityDocking.toggleCollapse(toolbox)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH8 bottomGrowth \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height) fits=\(chainBottom() <= container.bounds.height)")

        // The window recovers once more; the squeezed heights stay.
        window.setContentSize(NSSize(width: window.frame.width, height: contentHeight0))
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH9 restored \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")
        log("SELFTEST EQ PH9 \(container.resizePathEqualityDescription())")

        // The middle-seam regression (round 6): a seam with palettes
        // above it never touches them — the growth clamps at the
        // floor and the stack below caps bottom-up.
        let midSnapshot = container.seamDragStartHeights(above: inspector)
        container.applySeamDrag(above: inspector, toHeight: 500, restoring: midSnapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH10 midSeam \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")

        // The overflow-drag pin (round 7): in a chain already past
        // the floor, a seam drag never snaps the held palette down —
        // the growth pins at its start height and the overflow stays.
        window.setContentSize(NSSize(width: window.frame.width, height: 100))
        window.contentView?.layoutSubtreeIfNeeded()
        inspector.panelView.heightConstant = 300
        let overflowSnapshot = container.seamDragStartHeights(above: inspector)
        container.applySeamDrag(above: inspector, toHeight: 350, restoring: overflowSnapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH11 overflowDrag \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")

        // The window recovers; the extreme state settles back inside.
        window.setContentSize(NSSize(width: window.frame.width, height: contentHeight0))
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH12 restored \(heights()) chainBottom=\(chainBottom()) colH=\(container.bounds.height)")
        log("SELFTEST EQ PH12 \(container.resizePathEqualityDescription())")

        // The live insertion gap (the "make way" reorder preview):
        // opening the slot at an index pushes that palette and the
        // stack below down by exactly the slot height — the palettes
        // above untouched; the slot is stable over its own gap (the
        // live midlines: a point just above the pushed-down palette's
        // live midline keeps index 1); the end slot moves no palette;
        // closing restores the resting layout exactly.
        let restingTops = [snippets, inspector, toolbox].map { $0.panelView.frame.minY }
        let slot = toolbox.panelView.heightConstant + divider
        container.showInsertionGap(at: 1, in: .right, gapHeight: slot)
        window.contentView?.layoutSubtreeIfNeeded()
        let gappedTops = [snippets, inspector, toolbox].map { $0.panelView.frame.minY }
        func liveMidY(of doc: UtilityDocument) -> CGFloat {
            let panel = doc.panelView
            return window.convertToScreen(panel.superview!.convert(panel.frame, to: nil)).midY
        }
        let liveProbe = container.insertionIndex(
            at: NSPoint(x: window.frame.midX, y: liveMidY(of: inspector) + 5), in: .right)
        log("SELFTEST PH13 gapAt1 tops=\(gappedTops) shift1=\(gappedTops[1] - restingTops[1]) shift2=\(gappedTops[2] - restingTops[2]) top0untouched=\(gappedTops[0] == restingTops[0]) slot=\(slot) liveIndex=\(liveProbe) expect=1")
        container.showInsertionGap(at: 3, in: .right, gapHeight: slot)
        window.contentView?.layoutSubtreeIfNeeded()
        let endTops = [snippets, inspector, toolbox].map { $0.panelView.frame.minY }
        log("SELFTEST PH13b gapAtEnd tops=\(endTops) palettesResting=\(endTops == restingTops)")
        container.hideInsertionGap()
        window.contentView?.layoutSubtreeIfNeeded()
        let closedTops = [snippets, inspector, toolbox].map { $0.panelView.frame.minY }
        log("SELFTEST PH13c closed tops=\(closedTops) restored=\(closedTops == restingTops)")

        // The back-to-back dock probe: rapid-fire docks on a fresh
        // container — no layout pass between them — must not squeeze
        // the palettes already docked. The insert path forces one
        // layout before its refit, so every dock budgets against the
        // solved column even on a container whose first palette just
        // landed. Tear everything out (the container disposes when
        // the last palette leaves), dock all three in one breath, and
        // check the heights: the earlier palettes give back only what
        // the newcomers' growth demands — never the 44 pt floor.
        utilityDocking.tearAway(snippets)
        utilityDocking.tearAway(inspector)
        utilityDocking.tearAway(toolbox)
        utilityDocking.dock(snippets, inWindow: window, side: .right, at: 0)
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 1)
        utilityDocking.dock(toolbox, inWindow: window, side: .right, at: 2)
        window.contentView?.layoutSubtreeIfNeeded()
        if let freshContainer = window.contentView as? DockingContainerView {
            log("SELFTEST PH13d backToBack \(heights()) chainBottom=\(chainBottom()) colH=\(freshContainer.bounds.height) fits=\(chainBottom() <= freshContainer.bounds.height)")
        }

        log("SELFTEST frameBefore=\(frameAtStart) frameAfter=\(window.frame)")
        log("SELFTEST DONE")
    }
    #endif

}
