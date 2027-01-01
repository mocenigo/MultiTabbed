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
        installStatusBarMenuItem()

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
            var region = utilityDocking.region(for: side)
            if defaults.object(forKey: "Docking\(side.name)Enabled") != nil {
                region.isEnabled = defaults.bool(forKey: "Docking\(side.name)Enabled")
            }
            if let object = defaults.object(forKey: "Docking\(side.name)LandingWidth") {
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
        // The carving order through the same argument-domain route:
        // `sides` (the default) or `topBottom`.
        if let raw = defaults.string(forKey: "DockingCarvingOrder") {
            switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
            case "topbottom", "topbottomfirst":
                utilityDocking.setCarvingOrder(.topBottomFirst)
            case "sides", "sidesfirst":
                utilityDocking.setCarvingOrder(.sidesFirst)
            default:
                break
            }
        }
        // The band dividers' channel through the same route:
        // DockingDividerBoreWidth as a number, DockingDividerBoreColor
        // as "r,g,b" components in 0...1 or a hex RRGGBB string.
        // Absent keys keep the defaults — the window background's
        // 1 pt bore.
        var boreWidth: CGFloat?
        if let object = defaults.object(forKey: "DockingDividerBoreWidth") {
            if let number = object as? NSNumber {
                boreWidth = number.doubleValue
            } else if let string = object as? String, let value = Double(string) {
                boreWidth = value
            }
        }
        if boreWidth != nil || defaults.object(forKey: "DockingDividerBoreColor") != nil {
            var color = utilityDocking.dividerBoreColor
            if let raw = defaults.string(forKey: "DockingDividerBoreColor"),
               let parsed = parseDividerBoreColor(raw) {
                color = parsed
            }
            utilityDocking.setDividerBore(
                color: color,
                width: boreWidth ?? utilityDocking.dividerBoreWidth)
        }
        // The seam and trailing-handle pills through the same route:
        // DockingDividerHandles NO hides them (the strips stay).
        if defaults.object(forKey: "DockingDividerHandles") != nil {
            utilityDocking.setDividerHandlesVisible(
                defaults.bool(forKey: "DockingDividerHandles"))
        }
        // The band dividers' style through the same route:
        // DockingDividerStyle as "Single" or "Double"
        // (case-insensitive; anything else keeps the double
        // default), and DockingDividerSpacing as a number — the
        // single style's gaps (negatives clamp to 0).
        if let raw = defaults.string(forKey: "DockingDividerStyle") {
            switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
            case "single", "singleline":
                utilityDocking.setDividerStyle(.singleLine)
            case "double", "doubleline":
                utilityDocking.setDividerStyle(.doubleLine)
            default:
                break
            }
        }
        if let object = defaults.object(forKey: "DockingDividerSpacing") {
            var spacing: CGFloat?
            if let number = object as? NSNumber {
                spacing = number.doubleValue
            } else if let string = object as? String, let value = Double(string) {
                spacing = value
            }
            if let spacing {
                utilityDocking.setDividerSpacing(spacing)
            }
        }
        // The single style's line width through the same route:
        // DockingDividerLineWidth as a number (inert while the double
        // style is active; negatives clamp to 0 — a 0-width line is
        // legal, no visible line).
        if let object = defaults.object(forKey: "DockingDividerLineWidth") {
            var lineWidth: CGFloat?
            if let number = object as? NSNumber {
                lineWidth = number.doubleValue
            } else if let string = object as? String, let value = Double(string) {
                lineWidth = value
            }
            if let lineWidth {
                utilityDocking.setDividerLineWidth(lineWidth)
            }
        }
    }

    /// The demo's parsing for DockingDividerBoreColor: "r,g,b"
    /// components in 0...1, or a hex RRGGBB string (with or without a
    /// leading #). A value that parses to neither leaves the bore's
    /// color alone.
    private func parseDividerBoreColor(_ raw: String) -> NSColor? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.contains(",") {
            let parts = text.split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3 else { return nil }
            return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
        }
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255,
                       alpha: 1)
    }

    /// Dock ▸ Toggle Left Docking (Debug): flips the left region's
    /// enabled flag at runtime — setRegion(_:for:) outside launch, and
    /// the checklist's driver for the mid-run cases.
    @IBAction func toggleLeftDocking(_ sender: Any?) {
        var region = utilityDocking.region(for: .left)
        region.isEnabled.toggle()
        utilityDocking.setRegion(region, for: .left)
    }

    /// Dock ▸ Toggle Carving Order (Debug): flips the carving policy
    /// at runtime — the mid-run restructure path's driver. Deferred
    /// while a drag session is live; the session's end applies it. No
    /// key equivalent by design: menu key equivalents are performed
    /// from `sendEvent` on dequeued events, so a key press during a
    /// drag lands after the session ends — an immediate apply the
    /// deferral never engaged in.
    @IBAction func toggleCarvingOrder(_ sender: Any?) {
        utilityDocking.setCarvingOrder(
            utilityDocking.carvingOrder == .sidesFirst ? .topBottomFirst : .sidesFirst)
    }

    /// Shows the Debug toggles' state in the Dock menu, so a tester
    /// can read which state the next drag will use.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(AppDelegate.toggleLeftDocking(_:)) {
            menuItem.state = utilityDocking.region(for: .left).isEnabled ? .on : .off
        }
        if menuItem.action == #selector(AppDelegate.toggleCarvingOrder(_:)) {
            menuItem.state = utilityDocking.carvingOrder == .sidesFirst ? .on : .off
        }
        if menuItem.action == #selector(AppDelegate.toggleStatusBar(_:)) {
            if let window = NSApp.keyWindow {
                let visible = utilityDocking.statusBarVisible(in: window)
                menuItem.title = visible ? "Hide Status Bar" : "Show Status Bar"
            } else {
                menuItem.title = "Show Status Bar"
            }
        }
        if menuItem.action == #selector(toggleDividerHandles(_:)) {
            menuItem.state = utilityDocking.dividerHandlesVisible ? .on : .off
        }
        if menuItem.action == #selector(toggleDividerStyle(_:)) {
            menuItem.state = utilityDocking.dividerStyle == .singleLine ? .on : .off
        }
        // The preset submenus' radio marks: exactly the item whose
        // value equals the controller's current knob (none when a
        // launch argument or an API write set a value outside the
        // presets) — the same controller-reading discipline as the
        // handles and style items above.
        if menuItem.action == #selector(setDividerBoreWidthPreset(_:)) {
            menuItem.state = CGFloat(menuItem.tag) == utilityDocking.dividerBoreWidth ? .on : .off
        }
        if menuItem.action == #selector(setDividerSpacingPreset(_:)) {
            menuItem.state = CGFloat(menuItem.tag) == utilityDocking.dividerSpacing ? .on : .off
        }
        if menuItem.action == #selector(setDividerLineWidthPreset(_:)) {
            menuItem.state = CGFloat(menuItem.tag) == utilityDocking.dividerLineWidth ? .on : .off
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
        let toggleCarvingItem = NSMenuItem(
            title: "Toggle Carving Order (Debug)",
            action: #selector(AppDelegate.toggleCarvingOrder(_:)),
            keyEquivalent: "")
        dockMenu.addItem(toggleCarvingItem)

        let dockMenuItem = NSMenuItem(title: "Dock", action: nil, keyEquivalent: "")
        dockMenuItem.submenu = dockMenu
        NSApp.mainMenu?.addItem(dockMenuItem)
    }

    /// View ▸ Show/Hide Status Bar: the per-window toggle's menu
    /// item, inserted after the sidebar item when present, before
    /// the full-screen item otherwise. Target-less like the storyboard's
    /// own View items: the action resolves through the responder chain
    /// and acts on the key window.
    private func installStatusBarMenuItem() {
        guard let viewMenu = NSApp.mainMenu?
            .items.first(where: { $0.title == "View" })?.submenu else {
            NSLog("Status bar menu item not installed: no View menu found")
            return
        }
        let item = NSMenuItem(
            title: "Show Status Bar",
            action: #selector(AppDelegate.toggleStatusBar(_:)),
            keyEquivalent: "")
        let titles = viewMenu.items.map({ $0.title })
        if let sidebar = titles.firstIndex(of: "Show Sidebar") {
            viewMenu.insertItem(item, at: sidebar + 1)
        } else if let fullScreen = titles.firstIndex(of: "Enter Full Screen") {
            viewMenu.insertItem(item, at: fullScreen)
        } else {
            viewMenu.addItem(item)
        }
        let handlesItem = NSMenuItem(
            title: "Show Divider Handles",
            action: #selector(AppDelegate.toggleDividerHandles(_:)),
            keyEquivalent: "")
        handlesItem.target = self
        handlesItem.state = utilityDocking.dividerHandlesVisible ? .on : .off
        let index = viewMenu.items.firstIndex(where: { $0.title == "Show Status Bar" })
            ?? viewMenu.items.count
        viewMenu.insertItem(handlesItem, at: index + 1)
        let singleLineItem = NSMenuItem(
            title: "Use Single-Line Dividers",
            action: #selector(AppDelegate.toggleDividerStyle(_:)),
            keyEquivalent: "")
        singleLineItem.target = self
        singleLineItem.state = utilityDocking.dividerStyle == .singleLine ? .on : .off
        if let handlesIndex = viewMenu.items.firstIndex(where: { $0.title == "Show Divider Handles" }) {
            viewMenu.insertItem(singleLineItem, at: handlesIndex + 1)
        } else {
            viewMenu.addItem(singleLineItem)
        }
        // The three numeric knobs' preset submenus (D3b; the bore
        // submenu exposes D3a's knob): the fixed values as radio
        // items, each carrying its value in its tag and routing
        // through the knob's existing controller setter. The knobs
        // may be set while the other style is active — they are
        // inert until their style applies, which is fine and useful
        // pre-configuration; validation marks exactly the item
        // matching the controller's current value on every menu
        // open (see validateMenuItem), so the checkmark follows
        // launch arguments and API writes too.
        let presetMenus = [
            dividerPresetMenu(
                title: "Double-Line Separation",
                values: [1, 2, 4, 8],
                action: #selector(AppDelegate.setDividerBoreWidthPreset(_:)),
                current: utilityDocking.dividerBoreWidth),
            dividerPresetMenu(
                title: "Single-Line Spacing",
                values: [4, 8, 12, 16],
                action: #selector(AppDelegate.setDividerSpacingPreset(_:)),
                current: utilityDocking.dividerSpacing),
            dividerPresetMenu(
                title: "Single-Line Line Width",
                values: [1, 2, 3],
                action: #selector(AppDelegate.setDividerLineWidthPreset(_:)),
                current: utilityDocking.dividerLineWidth),
        ]
        if let singleLineIndex = viewMenu.items.firstIndex(where: { $0.title == "Use Single-Line Dividers" }) {
            for (offset, menu) in presetMenus.enumerated() {
                let presetItem = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
                presetItem.submenu = menu
                viewMenu.insertItem(presetItem, at: singleLineIndex + 1 + offset)
            }
        } else {
            for menu in presetMenus {
                let presetItem = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
                presetItem.submenu = menu
                viewMenu.addItem(presetItem)
            }
        }
    }

    /// Builds one numeric divider knob's preset submenu: the fixed
    /// values as items, each carrying its value in its tag, with the
    /// controller's current value's item checked (validation re-marks
    /// it on every menu open, so the build-time mark is only the
    /// first paint).
    private func dividerPresetMenu(title: String, values: [Int], action: Selector, current: CGFloat) -> NSMenu {
        let menu = NSMenu(title: title)
        for value in values {
            let item = NSMenuItem(title: "\(value) pt", action: action, keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = CGFloat(value) == current ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// View ▸ Show/Hide Divider Handles: toggles the grip pills on
    /// the seams and the trailing handles — global, unlike the
    /// status bar's per-window toggle: the controller's stored knob
    /// applies to every window's container, and the strips stay
    /// grabbable either way. Inert in the single style: the pills
    /// never draw there, whatever the knob says.
    @IBAction func toggleDividerHandles(_ sender: Any?) {
        let visible = !utilityDocking.dividerHandlesVisible
        utilityDocking.setDividerHandlesVisible(visible)
        if let item = sender as? NSMenuItem {
            item.state = visible ? .on : .off
        }
    }

    /// View ▸ Use Single-Line Dividers: toggles the band dividers'
    /// style — global like the handles knob: every installed
    /// container relayouts, preserving the docked members' thicknesses
    /// (the bands' thicknesses shift by the single style's
    /// overhead), and fresh containers inherit the style at
    /// install. The double style is the default.
    @IBAction func toggleDividerStyle(_ sender: Any?) {
        let single = utilityDocking.dividerStyle == .doubleLine
        utilityDocking.setDividerStyle(single ? .singleLine : .doubleLine)
        if let item = sender as? NSMenuItem {
            item.state = single ? .on : .off
        }
    }

    /// View ▸ Double-Line Separation ▸ n pt: the bore pair's spread
    /// preset (D3a's knob), keeping the bore's color. The knob is
    /// inert while the single style is active — the choice
    /// pre-configures the switch back.
    @IBAction func setDividerBoreWidthPreset(_ sender: NSMenuItem) {
        utilityDocking.setDividerBore(
            color: utilityDocking.dividerBoreColor,
            width: CGFloat(sender.tag))
    }

    /// View ▸ Single-Line Spacing ▸ n pt: the single style's spacing
    /// s preset. The knob is inert while the double style is active.
    @IBAction func setDividerSpacingPreset(_ sender: NSMenuItem) {
        utilityDocking.setDividerSpacing(CGFloat(sender.tag))
    }

    /// View ▸ Single-Line Line Width ▸ n pt: the single style's line
    /// width w preset. The knob is inert while the double style is
    /// active.
    @IBAction func setDividerLineWidthPreset(_ sender: NSMenuItem) {
        utilityDocking.setDividerLineWidth(CGFloat(sender.tag))
    }


    /// View ▸ Show/Hide Status Bar: toggles the key window's status
    /// bar. Per window by design: the action and its validation read
    /// the key window; every window starts unwrapped (the bar hidden).
    @IBAction func toggleStatusBar(_ sender: Any?) {
        guard let window = NSApp.keyWindow else { return }
        let visible = utilityDocking.statusBarVisible(in: window)
        utilityDocking.setStatusBarVisible(!visible, in: window)
    }

    #if DEBUG
    /// Debug-only self-test (run by launching with the SelfTestDocking
    /// launch argument set to YES): docks all three palettes on the
    /// right side and walks the collapse/refit scenarios, logging the
    /// solved geometry to the unified log. PH0-PH13d exercise, in
    /// order: the reported uncollapse overflow (a palette extended to
    /// the bottom must give the uncollapsed height back), the extreme
    /// case (a window too short for even the minimum heights keeps its
    /// overflow instead of fighting the layout), the no-restore policy
    /// after the window recovers, a tear-out and redock (the
    /// title-pin handover in both directions), the seam move (the
    /// stack below a dragged seam rides at its sizes, capping at the
    /// floor and restoring live), the bottom-growth policy (the
    /// palettes above give for a bottom palette's uncollapse), a
    /// middle-seam drag (the palettes above the seam stay untouched;
    /// the growth clamps at the floor), an overflow drag (in a chain
    /// already past the floor the held palette keeps its height — no
    /// snap), the live insertion gap, and the back-to-back dock probe.
    /// PH14-PH18 (Phase B, rows) exercise: the first row dock on a
    /// fresh container (the band flush with the window's edges, the
    /// thickness growing to the newcomer's floating height), the
    /// end-variant handover pair (flush->inset before a flanking
    /// column's thickness write, the perpendicular refit shrinking
    /// the row's members; inset->flush on the column's emptying, the
    /// members keeping their squeezed widths), the row's insertion gap
    /// and live-midline index stability, the seam drag and its clamp
    /// in a row, the corner-resolution probes (nearest edge, tie
    /// order, disabled-side fallthrough), and the cross-axis re-dock
    /// carries (the shaped height into a row, the synced width into a
    /// column, a squeezed member's squeezed width on tear-away). The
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
        // The probes below assume the canonical geometry (window 656
        // wide, content 442 tall): pin it, so a frame left behind
        // by state restoration — a manual resize, a probe's
        // over-demand — cannot shift the width-dependent
        // expectations. The window also ignores the mouse for the
        // run's duration (the self-test is fully programmatic): a
        // concurrent agent's synthetic drag must not move the frame
        // the stability assertion reads.
        window.setFrame(
            NSRect(origin: window.frame.origin, size: NSSize(width: 656, height: 510)),
            display: true)
        window.ignoresMouseEvents = true
        defer { window.ignoresMouseEvents = false }
        // The suite asserts the double style's geometry baselines
        // (its budgets, refits, and frame arithmetic), so it pins
        // the style at its default regardless of the
        // -DockingDividerStyle launch argument — one write, before
        // anything docks, while no container exists to relayout;
        // the D3b arms below switch to the single style themselves.
        // The spacing and line-width arms read the knobs before
        // they set their own values, so the suite pins all three:
        // the payloads stay byte-identical under any of the three
        // D3b launch arguments. The bore-width arms already read
        // the live knob.
        utilityDocking.setDividerSpacing(8)
        utilityDocking.setDividerLineWidth(1)
        utilityDocking.setDividerStyle(.doubleLine)
        // The column's width after each dock, against the palettes'
        // shaped and solved widths: the column must equal the widest
        // palette exactly — never a few points more.
        func logWidths(_ step: Int) {
            guard let container = window.contentView as? DockingContainerView else { return }
            container.layoutSubtreeIfNeeded()
            log("SELFTEST W\(step) colW=\(container.sideThickness(for: .right)) A_w=\(snippets.panelView.frame.width) B_w=\(inspector.panelView.frame.width) C_w=\(toolbox.panelView.frame.width) A_cw=\(snippets.currentWidth) B_cw=\(inspector.currentWidth) C_cw=\(toolbox.currentWidth)")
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

        // ---- Phase B: rows ----

        // PH14: the first row dock on a fresh container, both flanking
        // columns empty: the band hugs the window's edges exactly —
        // no dead margins — and the row's thickness grows to the
        // newcomer's carried floating height. Then the end-variant
        // handover pair: docking a palette into a flanking column
        // flips the row's near end flush->inset before the thickness
        // write, the forced pass solves both changes, and the
        // perpendicular refit shrinks the row's overflowing member to
        // the post-inset extent; tearing the column palette out flips
        // inset->flush, and the members keep their squeezed widths
        // (the zeroing write's refit is shrink-only, the row's extent
        // only growing).
        utilityDocking.tearAway(snippets)
        inspector.panelView.heightConstant = 150
        utilityDocking.tearAway(inspector)
        utilityDocking.tearAway(toolbox)
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph14 = window.contentView as? DockingContainerView else {
            log("SELFTEST PH14 no container")
            return
        }
        let ph14ContainerWidth = ph14.bounds.width
        let ph14Flush = ph14.debugSideFrame(for: .top)
        log("SELFTEST PH14 rowFirst minX=\(ph14Flush.minX) width=\(ph14Flush.width) containerW=\(ph14ContainerWidth) height=\(ph14.sideThickness(for: .top)) hugs=\(ph14Flush.minX == 0 && ph14Flush.width == ph14ContainerWidth) growsTo150=\(ph14.sideThickness(for: .top) == 150)")
        // Grow the row's single member past what the inset row will
        // hold, the way a trailing-handle drag does.
        DockOrientation.horizontal.setLengthConstant(600, of: inspector.panelView)
        window.contentView?.layoutSubtreeIfNeeded()
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph14Inset = ph14.debugSideFrame(for: .top)
        let ph14ColumnWidth = ph14.sideThickness(for: .left)
        let ph14MemberWidth = inspector.panelView.widthConstant
        let ph14BandInset = utilityDocking.dividerBoreWidth
        log("SELFTEST PH14b columnDocked colW=\(ph14ColumnWidth) minX=\(ph14Inset.minX) width=\(ph14Inset.width) inset=\(ph14Inset.minX == ph14ColumnWidth + ph14BandInset) member=\(ph14MemberWidth) refitToExtent=\(ph14MemberWidth == ph14Inset.width - PaletteDividerView.dividerHeight) synced=\(inspector.currentWidth == ph14MemberWidth)")
        // The resize-path equality check in a row-docked state — the
        // horizontal arm of the length arithmetic (the row's derived
        // extent subtracts the inset strips) never runs in the
        // column-only phases above.
        log("SELFTEST EQ PH14b \(ph14.resizePathEqualityDescription())")
        utilityDocking.tearAway(snippets)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph14FlushAgain = ph14.debugSideFrame(for: .top)
        log("SELFTEST PH14c columnTorn minX=\(ph14FlushAgain.minX) width=\(ph14FlushAgain.width) flush=\(ph14FlushAgain.minX == 0 && ph14FlushAgain.width == ph14ContainerWidth) memberKept=\(inspector.panelView.widthConstant == ph14MemberWidth) extentGrew=\(ph14FlushAgain.width > ph14Inset.width)")

        // PH14d: the window-holds cap reserves the rows' inset
        // strips (round 1, finding 2): an over-wide palette — a
        // floating grip drag has no upper clamp — docks capped at the
        // window's width less its own grab strip, and the inset row's
        // extent never goes negative. The squeezed member and the
        // over-wide newcomer are then restored, so the later phases
        // start from PH14c's state.
        let ph14SnippetsWidth = snippets.panelView.widthConstant
        snippets.panelView.widthConstant = 700
        snippets.currentWidth = 700
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph14CappedColumn = ph14.sideThickness(for: .left)
        let ph14CappedRow = ph14.debugSideFrame(for: .top)
        log("SELFTEST PH14d capReservesStrips capped=\(ph14CappedColumn) cappedAtWindowLessStrip=\(ph14CappedColumn == ph14ContainerWidth - 8) rowWidth=\(ph14CappedRow.width) rowNonNegative=\(ph14CappedRow.width >= 0)")
        utilityDocking.tearAway(snippets)
        snippets.panelView.widthConstant = ph14SnippetsWidth
        snippets.currentWidth = ph14SnippetsWidth
        window.contentView?.layoutSubtreeIfNeeded()
        DockOrientation.horizontal.setLengthConstant(ph14MemberWidth, of: inspector.panelView)
        window.contentView?.layoutSubtreeIfNeeded()

        // PH15: reorder and the insertion gap in a row: the slot is
        // the dragged palette's width plus the seam divider; opening
        // it at an index pushes that member and everything after it
        // by exactly the slot length, the leading member untouched;
        // the index is stable over the pushed member's live mid-X;
        // the end slot moves no member; closing restores exactly.
        utilityDocking.dock(snippets, inWindow: window, side: .top, at: 1)
        utilityDocking.dock(toolbox, inWindow: window, side: .top, at: 2)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph15RowHeight = ph14.sideThickness(for: .top)
        let ph15Widths = [inspector, snippets, toolbox].map { $0.panelView.widthConstant }
        log("SELFTEST PH15 rowGrew height=\(ph15RowHeight) growsToToolbox=\(ph15RowHeight == 171) widths=\(ph15Widths)")
        let ph15RestingStarts = [inspector, snippets, toolbox].map { $0.panelView.frame.minX }
        let ph15Slot = toolbox.panelView.widthConstant + PaletteDividerView.dividerHeight
        ph14.showInsertionGap(at: 1, in: .top, gapHeight: ph15Slot)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph15GappedStarts = [inspector, snippets, toolbox].map { $0.panelView.frame.minX }
        func liveMidX(of doc: UtilityDocument) -> CGFloat {
            let panel = doc.panelView
            return window.convertToScreen(panel.superview!.convert(panel.frame, to: nil)).midX
        }
        let ph15LiveIndex = ph14.insertionIndex(
            at: NSPoint(x: liveMidX(of: snippets) - 5, y: window.frame.midY), in: .top)
        log("SELFTEST PH15b gapAt1 starts=\(ph15GappedStarts) shift1=\(ph15GappedStarts[1] - ph15RestingStarts[1]) shift2=\(ph15GappedStarts[2] - ph15RestingStarts[2]) lead0untouched=\(ph15GappedStarts[0] == ph15RestingStarts[0]) slot=\(ph15Slot) liveIndex=\(ph15LiveIndex) expect=1")
        ph14.showInsertionGap(at: 3, in: .top, gapHeight: ph15Slot)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph15EndStarts = [inspector, snippets, toolbox].map { $0.panelView.frame.minX }
        log("SELFTEST PH15c gapAtEnd starts=\(ph15EndStarts) membersResting=\(ph15EndStarts == ph15RestingStarts)")
        ph14.hideInsertionGap()
        window.contentView?.layoutSubtreeIfNeeded()
        let ph15ClosedStarts = [inspector, snippets, toolbox].map { $0.panelView.frame.minX }
        log("SELFTEST PH15d closed starts=\(ph15ClosedStarts) restored=\(ph15ClosedStarts == ph15RestingStarts)")

        // PH16: the seam drag and its refit in a row: the member left
        // of the seam resizes, the members after it ride at their
        // gesture-start widths — and the anchor's growth clamps where
        // the trailing minimums would not fit, never pinning past its
        // start (here the chain already sits at the row's extent, so
        // the growth pins at the start width).
        let ph16Snapshot = ph14.seamDragStartHeights(above: inspector)
        ph14.applySeamDrag(above: inspector, toHeight: 500, restoring: ph16Snapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph16GrowWidths = [inspector, snippets, toolbox].map { $0.panelView.widthConstant }
        log("SELFTEST PH16 seamGrow widths=\(ph16GrowWidths) anchoredAtStart=\(ph16GrowWidths[0] == ph15Widths[0]) trailingRide=\(ph16GrowWidths[1] == ph15Widths[1] && ph16GrowWidths[2] == ph15Widths[2])")
        ph14.applySeamDrag(above: inspector, toHeight: 200, restoring: ph16Snapshot)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph16ShrinkWidths = [inspector, snippets, toolbox].map { $0.panelView.widthConstant }
        log("SELFTEST PH16b seamShrink widths=\(ph16ShrinkWidths) shrunk=\(ph16ShrinkWidths[0] == 200) trailingRide=\(ph16ShrinkWidths[1] == ph15Widths[1] && ph16ShrinkWidths[2] == ph15Widths[2])")

        // PH17: corner resolution. The drop target at a corner lies
        // in up to two regions; the nearest window edge wins, ties
        // break in the fixed order left, right, top, bottom, and a
        // cursor over a disabled side's docked band falls through.
        utilityDocking.tearAway(inspector)
        utilityDocking.tearAway(snippets)
        utilityDocking.tearAway(toolbox)
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        utilityDocking.dock(toolbox, inWindow: window, side: .bottom, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        func probe(_ point: NSPoint) -> String {
            utilityDocking.probeDropTarget(mouse: point)?.side.name ?? "none"
        }
        // The occlusion state — dropTarget's drawn-tab gate — is
        // delivered by the window server through the event loop;
        // pump it before probing.
        let ph17OcclusionDeadline = Date(timeIntervalSinceNow: 2)
        while !window.occlusionState.contains(.visible), Date() < ph17OcclusionDeadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        let ph17Frame = window.frame
        let ph17Content = window.contentScreenFrame
        log("SELFTEST PH17 frame=\(ph17Frame) content=\(ph17Content)")
        log("SELFTEST PH17 diag=\(utilityDocking.debugDropDiagnostics(mouse: NSPoint(x: ph17Frame.minX + 50, y: ph17Content.minY + 30)))")
        let pDeepLeft = NSPoint(x: ph17Frame.minX + 50, y: ph17Content.minY + 30)
        let pLeftEdge = NSPoint(x: ph17Frame.minX + 15, y: ph17Content.minY + 150)
        log("SELFTEST PH17 dockedVsDocked deepLeft=\(probe(pDeepLeft)) expect=Bottom leftEdge=\(probe(pLeftEdge)) expect=Left")
        utilityDocking.tearAway(toolbox)
        window.contentView?.layoutSubtreeIfNeeded()
        log("SELFTEST PH17b dockedVsStripe deepLeft=\(probe(pDeepLeft)) expect=Bottom")
        utilityDocking.tearAway(snippets)
        window.contentView?.layoutSubtreeIfNeeded()
        let pTie = NSPoint(x: ph17Frame.minX + 100, y: ph17Content.minY + 100)
        let pLeftHug = NSPoint(x: ph17Frame.minX + 30, y: ph17Content.minY + 200)
        let pBottomHug = NSPoint(x: ph17Frame.minX + 200, y: ph17Content.minY + 30)
        log("SELFTEST PH17c stripeVsStripe tie=\(probe(pTie)) expect=Left leftHug=\(probe(pLeftHug)) expect=Left bottomHug=\(probe(pBottomHug)) expect=Bottom")
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        var leftRegion = utilityDocking.region(for: .left)
        leftRegion.isEnabled = false
        utilityDocking.setRegion(leftRegion, for: .left)
        let pOverDisabled = NSPoint(x: ph17Frame.minX + 50, y: ph17Content.minY + 50)
        let pTopOutside = NSPoint(x: ph17Frame.minX + 300, y: ph17Content.maxY - 50)
        log("SELFTEST PH17d disabledFallthrough overBand=\(probe(pOverDisabled)) expect=none topOutside=\(probe(pTopOutside)) expect=Top")
        leftRegion.isEnabled = true
        utilityDocking.setRegion(leftRegion, for: .left)

        // PH18: cross-axis re-dock. Column->row: the palette carries
        // its column-shaped height, and the row's thickness grows to
        // it. Row->column: the synced currentWidth grows the column,
        // and a squeezed member carries its squeezed width on
        // tear-away. The container is discarded and rebuilt across the
        // tear/dock cycles, so each read re-binds it.
        utilityDocking.tearAway(snippets)
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        inspector.panelView.heightConstant = 200
        window.contentView?.layoutSubtreeIfNeeded()
        utilityDocking.tearAway(inspector)
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph18RowContainer = window.contentView as? DockingContainerView else {
            log("SELFTEST PH18 no container")
            return
        }
        let ph18RowHeight = ph18RowContainer.sideThickness(for: .top)
        log("SELFTEST PH18 columnToRow rowHeight=\(ph18RowHeight) carriedHeight=\(ph18RowHeight == 200)")
        DockOrientation.horizontal.setLengthConstant(130, of: inspector.panelView)
        window.contentView?.layoutSubtreeIfNeeded()
        utilityDocking.tearAway(inspector)
        let ph18FloatingWidth = inspector.panelView.widthConstant
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph18ColumnContainer = window.contentView as? DockingContainerView else {
            log("SELFTEST PH18b no container")
            return
        }
        let ph18ColumnWidth = ph18ColumnContainer.sideThickness(for: .right)
        log("SELFTEST PH18b rowToColumn squeezedFloatW=\(ph18FloatingWidth) colW=\(ph18ColumnWidth) synced=\(inspector.currentWidth) growsToSynced=\(ph18ColumnWidth == 130 && ph18FloatingWidth == 130)")

        // PH19: the pair rebalance (round 2's residual over-demand):
        // a column docked over-wide against an empty opposite is
        // legal on its own; the next dock into that opposite
        // rebalances the pair — the newcomer claims its width first,
        // the over-committed opposite gives back (never below the
        // member-viable floor), and the row's inset ends never
        // demand a negative extent. PH18b leaves the container
        // empty; the over-wide dock rebuilds it, and the probe tears
        // both columns away at the end.
        utilityDocking.tearAway(inspector)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph19InspectorWidth = inspector.panelView.widthConstant
        let ph19SnippetsWidth = snippets.panelView.widthConstant
        inspector.panelView.widthConstant = 700
        inspector.currentWidth = 700
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph19 = window.contentView as? DockingContainerView else {
            log("SELFTEST PH19 no container")
            return
        }
        let ph19OverWide = ph19.sideThickness(for: .right)
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph19Left = ph19.sideThickness(for: .left)
        let ph19Right = ph19.sideThickness(for: .right)
        let ph19Row = ph19.debugSideFrame(for: .top)
        log("SELFTEST PH19 pairRebalance overWide=\(ph19OverWide) left=\(ph19Left) right=\(ph19Right) overWideCapped=\(ph19OverWide == ph19.bounds.width - 8) newcomerKept=\(ph19Left == ph19SnippetsWidth) oppositeGaveBack=\(ph19Right == ph19.bounds.width - 16 - ph19SnippetsWidth) oppositeAboveFloor=\(ph19Right >= 120) rowNonNegative=\(ph19Row.width >= 0)")
        utilityDocking.tearAway(inspector)
        utilityDocking.tearAway(snippets)
        inspector.panelView.widthConstant = ph19InspectorWidth
        inspector.currentWidth = ph19InspectorWidth
        snippets.panelView.widthConstant = ph19SnippetsWidth
        snippets.currentWidth = ph19SnippetsWidth
        window.contentView?.layoutSubtreeIfNeeded()

        // PH20: the carving restructure (Phase C). With a column and a
        // row docked — both orientations occupied — an open insertion
        // gap is closed first, and the deferral seam holds the
        // restructure while the session flag is up; lowering the flag
        // runs it: every old pin (structural and end-variant)
        // deactivate-first, the transposed pins activated per live
        // membership, the occupied sides' thicknesses re-clamped, one
        // forced pass, every occupied chain refit. The return trip
        // restores the sides-first geometry. PH19's tail left every
        // side empty, so both docks rebuild the container; re-bind it.
        // The snippets' width is pinned above the 120 static column
        // floor first: the re-clamp is bidirectional (it raises to the
        // minimum as well as capping), and a member below the floor
        // would mask the kept-thickness assertion with the floor's
        // own correction of an inconsistent pre-state.
        let ph20SnippetsWidthBefore = snippets.panelView.widthConstant
        snippets.panelView.widthConstant = 121
        snippets.currentWidth = 121
        utilityDocking.dock(snippets, inWindow: window, side: .left, at: 0)
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph20 = window.contentView as? DockingContainerView else {
            log("SELFTEST PH20 no container")
            return
        }
        let ph20FrameAtStart = window.frame
        let ph20RowBefore = ph20.debugSideFrame(for: .top)
        let ph20ColumnBefore = ph20.debugSideFrame(for: .left)
        let ph20RowHeightBefore = ph20.sideThickness(for: .top)
        let ph20ColumnWidthBefore = ph20.sideThickness(for: .left)
        let ph20SnippetsRestingY = snippets.panelView.frame.minY
        let ph20GapSlot = snippets.panelView.heightConstant + PaletteDividerView.dividerHeight
        ph20.showInsertionGap(at: 0, in: .left, gapHeight: ph20GapSlot)
        window.contentView?.layoutSubtreeIfNeeded()
        // The gap's own witness: the member must sit shifted off its
        // resting slot before the deferral starts — otherwise the
        // close assertion below could pass on a gap that never opened.
        let ph20GappedY = snippets.panelView.frame.minY
        let ph20GapOpened = ph20GappedY != ph20SnippetsRestingY
        // The deferral: the flag up, the policy set — nothing moves,
        // and the gap stays open with it (an early close would move
        // the member back to its resting slot).
        utilityDocking.selfTestSetDragSessionActive(true)
        utilityDocking.setCarvingOrder(.topBottomFirst)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph20DeferredRow = ph20.debugSideFrame(for: .top)
        log("SELFTEST PH20 deferred rowMinX=\(ph20DeferredRow.minX) rowWidth=\(ph20DeferredRow.width) untouched=\(ph20DeferredRow == ph20RowBefore) gapOpened=\(ph20GapOpened) gapHeld=\(snippets.panelView.frame.minY == ph20GappedY)")
        // The flag lowers: the gap closes, the restructure runs. The
        // container is unflipped (y grows up), so the column's top
        // edge reads as its frame's maxY.
        utilityDocking.selfTestSetDragSessionActive(false)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph20RowAfter = ph20.debugSideFrame(for: .top)
        let ph20ColumnAfter = ph20.debugSideFrame(for: .left)
        let ph20GapClosed = snippets.panelView.frame.minY == ph20SnippetsRestingY
        let ph20BandInset = utilityDocking.dividerBoreWidth
        log("SELFTEST PH20b restructured rowFullWidth=\(ph20RowAfter.minX == 0 && ph20RowAfter.width == ph20.bounds.width) columnTopInset=\(ph20ColumnAfter.maxY == ph20.bounds.height - ph20RowHeightBefore - ph20BandInset) columnHeightSolves=\(ph20ColumnAfter.height == ph20.bounds.height - ph20RowHeightBefore - ph20BandInset) gapClosed=\(ph20GapClosed) frameStable=\(window.frame == ph20FrameAtStart) rowH=\(ph20.sideThickness(for: .top)) colW=\(ph20.sideThickness(for: .left)) thicknessKept=\(ph20.sideThickness(for: .top) == ph20RowHeightBefore && ph20.sideThickness(for: .left) == ph20ColumnWidthBefore)")
        log("SELFTEST EQ PH20 \(ph20.resizePathEqualityDescription())")
        // The return trip.
        utilityDocking.setCarvingOrder(.sidesFirst)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph20RowBack = ph20.debugSideFrame(for: .top)
        let ph20ColumnBack = ph20.debugSideFrame(for: .left)
        log("SELFTEST PH20c restored row=\(ph20RowBack == ph20RowBefore) column=\(ph20ColumnBack == ph20ColumnBefore) frameStable=\(window.frame == ph20FrameAtStart)")
        utilityDocking.tearAway(snippets)
        utilityDocking.tearAway(inspector)
        snippets.panelView.widthConstant = ph20SnippetsWidthBefore
        snippets.currentWidth = ph20SnippetsWidthBefore
        window.contentView?.layoutSubtreeIfNeeded()

        // PH22: the status bar (the window-chrome feature). Hidden
        // at launch — a window stays unwrapped until the bar's first
        // show, and the self-test window starts that way. Dock a
        // palette bottom, show the bar (the same wrap path the View
        // menu drives): the container — docked palettes and all —
        // moves into the root's content area, and the band rides the
        // bar: the bottom row's bottom edge = the bar's top, the
        // container's height = the content height less the bar. The
        // summary names the docked side. Hiding restores the band to
        // the window's bottom edge, and the root-aware dispose and
        // install keep the geometry through a teardown and re-dock.
        let ph22UnwrappedAtStart = window.contentView is WindowRootView == false
        utilityDocking.dock(snippets, inWindow: window, side: .bottom, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph22Container = window.contentView as? DockingContainerView else {
            log("SELFTEST PH22 no container")
            return
        }
        let ph22RowUnbarred = ph22Container.debugSideFrame(for: .bottom)
        utilityDocking.setStatusBarVisible(true, in: window)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph22Root = window.contentView as? WindowRootView else {
            log("SELFTEST PH22 no root")
            return
        }
        let ph22Bar = ph22Root.statusBar.frame
        let ph22Content = ph22Root.contentArea.frame
        let ph22Row = ph22Container.debugSideFrame(for: .bottom)
        let ph22ContentHeight = window.contentView?.bounds.height ?? 0
        log("SELFTEST PH22 barShown unwrappedAtStart=\(ph22UnwrappedAtStart) bar=\(ph22Bar) contentMinY=\(ph22Content.minY) contentH=\(ph22Content.height) rowMinY=\(ph22Row.minY) bandRidesBar=\(ph22Content.minY == ph22Bar.height && ph22Content.height == ph22ContentHeight - ph22Bar.height && ph22Row.minY == 0) summaryOk=\(ph22Root.statusBar.summary == "Bottom 1")")
        // The drop surface follows the bar (review round 1's MAJOR):
        // the bar itself is chrome — a probe on it resolves nothing —
        // and a probe on the band's top strip, which a root-frame
        // region would read as outside the bottom's territory,
        // resolves the bottom side.
        func ph22ScreenPoint(_ point: NSPoint, in view: NSView) -> NSPoint {
            window.convertToScreen(
                NSRect(origin: view.convert(point, to: nil), size: .zero)).origin
        }
        let ph22BarProbe = utilityDocking.probeDropTarget(
            mouse: ph22ScreenPoint(
                NSPoint(x: ph22Root.bounds.midX, y: StatusBarView.barHeight / 2), in: ph22Root))
        let ph22BandTopProbe = utilityDocking.probeDropTarget(
            mouse: ph22ScreenPoint(
                NSPoint(x: ph22Container.bounds.midX, y: ph22Row.maxY - 12), in: ph22Container))
        log("SELFTEST PH22d dropSurface barIsChrome=\(ph22BarProbe == nil) bandTopResolvesBottom=\(ph22BandTopProbe?.side == .bottom)")
        // The column promise read from the band itself: a right dock
        // with the bar shown spans the container's full height — the
        // shortened surface, ending at the bar's top ("the left and
        // right docks are similarly longer/shorter").
        utilityDocking.dock(inspector, inWindow: window, side: .right, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph22Column = ph22Container.debugSideFrame(for: .right)
        log("SELFTEST PH22e columnRidesBar columnH=\(ph22Column.height) containerH=\(ph22Container.bounds.height) spans=\(ph22Column.height == ph22Container.bounds.height && ph22Column.maxY == ph22Container.bounds.height)")
        utilityDocking.tearAway(inspector)
        window.contentView?.layoutSubtreeIfNeeded()
        // Hiding: the content area reaches the window's bottom edge
        // again, the row's frame back to its unbarred position.
        utilityDocking.setStatusBarVisible(false, in: window)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph22ContentAfter = ph22Root.contentArea.frame
        let ph22RowAfter = ph22Container.debugSideFrame(for: .bottom)
        log("SELFTEST PH22b barHidden contentMinY=\(ph22ContentAfter.minY) contentH=\(ph22ContentAfter.height) rowMinY=\(ph22RowAfter.minY) restored=\(ph22ContentAfter.minY == 0 && ph22ContentAfter.height == ph22ContentHeight && ph22RowAfter == ph22RowUnbarred)")
        // The root-aware dispose and install: tear out (the plain
        // content view returns into the content area), dock again
        // (a fresh container installs into the content area), the
        // row lands as before.
        utilityDocking.tearAway(snippets)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph22PlainRestored = ph22Root.content is DockingContainerView == false
        utilityDocking.dock(snippets, inWindow: window, side: .bottom, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph22Reinstalled = ph22Root.content as? DockingContainerView else {
            log("SELFTEST PH22c no reinstalled container")
            return
        }
        let ph22RowReinstalled = ph22Reinstalled.debugSideFrame(for: .bottom)
        log("SELFTEST PH22c reinstalled plainRestored=\(ph22PlainRestored) containerInRoot=\(ph22Root.content === ph22Reinstalled) rowMinY=\(ph22RowReinstalled.minY) rowAtRest=\(ph22RowReinstalled == ph22RowUnbarred) rowNow=\(ph22RowReinstalled) rowThen=\(ph22RowUnbarred) summaryOk=\(ph22Root.statusBar.summary == "Bottom 1")")
        utilityDocking.tearAway(snippets)
        window.contentView?.layoutSubtreeIfNeeded()

        // ---- Phase D3b: the single-line style ----

        // PH23: the style switch preserves the docked members'
        // thicknesses. PH22's tail leaves every side empty and the
        // window wrapped; the top dock rebuilds the container in the
        // double style (the pre-switch thickness read there), and the
        // switch relayouts the same container: the band's thickness
        // grows by the single style's overhead (w + 2s), the
        // member's frame sits s from the band's leading edge, and
        // its thickness is the band's less the line's w rows and
        // both paddings — its double-style thickness exactly (the
        // length budgets absorb the paddings and seam gaps, so a
        // tight side refits shorter members; this side has room).
        func ph23Container() -> DockingContainerView? {
            (window.contentView as? WindowRootView)?.content as? DockingContainerView
                ?? window.contentView as? DockingContainerView
        }
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph23 = ph23Container() else {
            log("SELFTEST PH23 no container")
            return
        }
        let ph23Spacing = utilityDocking.dividerSpacing
        let ph23LineWidth = utilityDocking.dividerLineWidth
        let ph23ThicknessBefore = ph23.sideThickness(for: .top)
        utilityDocking.setDividerStyle(.singleLine)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph23Band = ph23.debugSideFrame(for: .top)
        let ph23Member = inspector.panelView.frame
        log("SELFTEST PH23 singleBasic s=\(ph23Spacing) before=\(ph23ThicknessBefore) after=\(ph23.sideThickness(for: .top)) bandGrew=\(ph23.sideThickness(for: .top) == ph23ThicknessBefore + ph23LineWidth + 2 * ph23Spacing) originS=\(ph23Member.minX == ph23Spacing) thickness=\(ph23Member.height) expect=\(ph23Band.height - ph23LineWidth - 2 * ph23Spacing) sizeKept=\(ph23Member.height == ph23ThicknessBefore)")

        // PH24: the single-line seam: a second member docks after
        // the first — its origin sits exactly s past the first
        // member's end (the chain pin's constant), the seam view
        // filling the gap between them (and drawing nothing — the
        // gap itself is the grab).
        utilityDocking.dock(snippets, inWindow: window, side: .top, at: 1)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph24First = inspector.panelView.frame
        let ph24Second = snippets.panelView.frame
        log("SELFTEST PH24 singleSeam first=[\(Int(ph24First.minX)), \(Int(ph24First.width))] second=[\(Int(ph24Second.minX)), \(Int(ph24Second.width))] gap=\(ph24Second.minX - ph24First.maxX) seamS=\(ph24Second.minX == ph24First.maxX + ph23Spacing)")

        // PH25: the single-line junction: a left column docks — the
        // row band's leading end hands over to the inset variant at
        // constant 0 (the column band's inner edge; the double style
        // would add the bore width), and the row divider strip
        // stops at the same edge, so the row's line lands flush
        // against the column's full-height line — the crossing square
        // stays the column's line alone, single-weight (an extension
        // into the column band would stack the two separator fills
        // there and render a darker blend).
        utilityDocking.dock(toolbox, inWindow: window, side: .left, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph25Column = ph23.debugSideFrame(for: .left)
        let ph25Row = ph23.debugSideFrame(for: .top)
        let ph25Strip = ph23.debugDividerFrame(for: .top)
        log("SELFTEST PH25 singleJunction colW=\(ph25Column.width) rowMinX=\(ph25Row.minX) inset0=\(ph25Row.minX == ph25Column.width) stripMinX=\(ph25Strip.minX) lineAdjacent=\(ph25Strip.minX == ph25Column.width)")

        // The PH23-PH25 teardown: every side empties (the last one's
        // remove disposes the container); the single style stays up
        // for PH26's width arm below, and the teardown after it
        // restores the knobs' and the style's defaults — the state
        // the later manual probes expect.
        utilityDocking.tearAway(inspector)
        utilityDocking.tearAway(snippets)
        utilityDocking.tearAway(toolbox)
        window.contentView?.layoutSubtreeIfNeeded()

        // PH26: the single style's line width knob (D3b): the line
        // occupies w rows at the band's inner edge, so a member's
        // thickness is T − w − 2s and the band divider strip's
        // extent is s + w + 8. A fresh dock grows the band by the
        // overhead w + 2s over the palette's pre-dock floating
        // height — the size-preserving grow; a live width change
        // would instead ride the band's fixed extent. The arm reads
        // frames only, like its siblings.
        utilityDocking.setDividerSpacing(8)
        utilityDocking.setDividerLineWidth(3)
        let ph26FloatingHeight = inspector.panelView.bounds.height
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph26 = ph23Container() else {
            log("SELFTEST PH26 no container")
            return
        }
        let ph26BandThickness = ph26.sideThickness(for: .top)
        let ph26MemberHeight = inspector.panelView.frame.height
        let ph26StripExtent = ph26.debugDividerFrame(for: .top).height
        log("SELFTEST PH26 singleLineWidth w=3.0 s=8.0 floatH=\(ph26FloatingHeight) band=\(ph26BandThickness) member=\(ph26MemberHeight) thickOk=\(ph26MemberHeight == ph26BandThickness - 3 - 16) stripExtent=\(ph26StripExtent) extentOk=\(ph26StripExtent == 3 + 8 + 8) bandGrew=\(ph26BandThickness == ph26FloatingHeight + 3 + 16)")

        // PH26's teardown: its container goes (the last member's
        // remove disposes it) and the line width returns to its
        // default, so PH27 docks at the defaults. The style stays
        // single — PH27 rides the knobs in it.
        utilityDocking.tearAway(inspector)
        utilityDocking.setDividerLineWidth(1)
        window.contentView?.layoutSubtreeIfNeeded()

        // PH27: the ride semantics on a populated container (D3b):
        // the spacing and the line width are spacing knobs — a live
        // change relayouts WITHOUT the thickness shift. The band
        // keeps its thickness and its flush end; the member's
        // thickness rides the band's fixed extent, changing by the
        // insets' own deltas (2Δs for a spacing change, Δw for a
        // width change), and the first member's origin moves with
        // the band-end padding — the firstPin's constant is s, so
        // an 8 -> 12 spacing move shifts it by exactly 4 (the honest
        // read of the pins, not "unchanged"). The arm docks one
        // palette at the defaults, reads the resting geometry, then
        // rides each knob and reads again.
        utilityDocking.dock(inspector, inWindow: window, side: .top, at: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let ph27 = ph23Container() else {
            log("SELFTEST PH27 no container")
            return
        }
        let ph27BandBefore = ph27.debugSideFrame(for: .top)
        let ph27MemberBefore = inspector.panelView.frame
        utilityDocking.setDividerSpacing(12)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph27BandAfterSpacing = ph27.debugSideFrame(for: .top)
        let ph27MemberAfterSpacing = inspector.panelView.frame
        utilityDocking.setDividerLineWidth(3)
        window.contentView?.layoutSubtreeIfNeeded()
        let ph27BandAfterWidth = ph27.debugSideFrame(for: .top)
        let ph27MemberAfterWidth = inspector.panelView.frame
        log("SELFTEST PH27 singleRide sThickKept=\(ph27BandAfterSpacing.height == ph27BandBefore.height) sEndInsetKept=\(ph27BandAfterSpacing.minX == ph27BandBefore.minX && ph27BandAfterSpacing.width == ph27BandBefore.width) sMemberShrunk8=\(ph27MemberBefore.height - ph27MemberAfterSpacing.height == 8) sOriginMoved4=\(ph27MemberAfterSpacing.minX - ph27MemberBefore.minX == 4) wThickKept=\(ph27BandAfterWidth.height == ph27BandBefore.height) wMemberShrunk2=\(ph27MemberAfterSpacing.height - ph27MemberAfterWidth.height == 2)")

        // The arms' teardown: the spacing, the line width, and the
        // style return to their defaults, every side empty again.
        utilityDocking.tearAway(inspector)
        utilityDocking.setDividerSpacing(8)
        utilityDocking.setDividerLineWidth(1)
        utilityDocking.setDividerStyle(.doubleLine)
        window.contentView?.layoutSubtreeIfNeeded()

        log("SELFTEST frameBefore=\(frameAtStart) frameAfter=\(window.frame)")
        log("SELFTEST DONE")
    }
    #endif

}
