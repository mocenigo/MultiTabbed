//
//  UtilityDockingController.swift
//  MultiTabbed
//
//  The docking controller: creates the utility documents, runs their
//  drag sessions, decides where a drop lands, and moves palettes
//  between their floating panels and the document windows' docking
//  containers.
//
//  The dock and tear-away transitions follow a fixed protocol (see
//  dock and tearAway): ownership is handed over before adoption, the
//  palette is re-parented with translatesAutoresizingMaskIntoConstraints
//  off, and the shaped sizes travel in the constraints' constants.
//
//  Copyright 2026 Roberto Avanzi. All rights reserved.
//  Distributed under the MIT License.
//

import AppKit

extension NSWindow {
    /// The docking surface's frame in screen coordinates — the space
    /// the vertical stripes test against (the title bar is never a
    /// landing zone) and the highlight's own bounds. A wrapped
    /// window's surface is the root's content area — everything
    /// above the status bar; the bar itself is chrome exactly like
    /// the title bar, never a landing zone, or the bottom side's
    /// measures would run 24 pt into it.
    var contentScreenFrame: NSRect {
        guard let contentView,
              contentView.bounds.width > 0, contentView.bounds.height > 0
        else { return .zero }
        if let root = contentView as? WindowRootView {
            let area = root.contentArea
            return convertToScreen(area.convert(area.bounds, to: nil))
        }
        return convertToScreen(contentView.convert(contentView.bounds, to: nil))
    }
}

/// Creates the utility windows, runs their drag sessions, and manages
/// docking containers for the document windows.
///
/// The integration sequence, in order:
///
/// 1. Set `documentWindows` — the closure the controller asks for the
///    host windows (stripe measurement, container installation, the
///    tab-bar and status-bar rides all key off it). Set it before the
///    first dock; it is read live, so a later-opened window simply
///    appears.
/// 2. Create the palettes — `document(kind:)` per utility, then
///    `showAllInitially()` or `toggle(kind:)` to surface them as
///    floating panels.
/// 3. The interactive path is pre-wired: `document(kind:)` connects
///    the document's `requestDrag` (fired by the palette header's
///    mouse-down) to the controller's drag session, which does the
///    rest (stripe highlighting, the live gap preview, the drop).
///    A programmatic dock needs no drag:
///    `dock(_:inWindow:side:at:)` (its doc carries the five-step
///    protocol) and `tearAway(_:)` are the full API. To add your own
///    utility, extend `UtilityKind` (its title and content titles)
///    — the palette machinery is kind-driven and needs nothing
///    else.
/// 4. Set the global knobs any time — `setRegion`, the
///    `setCarvingOrder`, `setDividerBore`, `setDividerStyle`,
///    `setDividerSpacing`, `setDividerLineWidth`,
///    `setDividerHandlesVisible`. Each stores immediately and hands
///    itself to every installed container, and a fresh container
///    inherits the stored values at install — so launch-time setup
///    before any window exists is as valid as a later flip. The
///    status bar is per window: `setStatusBarVisible(_:in:)`, its
///    text from `dockingSummary(in:)`.
///
/// The controller owns its containers; their knobs are the same
/// setters routed. Write a container's own properties only for a
/// container you built outside the controller.
@MainActor
final class UtilityDockingController {

    private(set) var documents: [UtilityKind: UtilityDocument] = [:]
    /// The host windows the controller may dock into — read live for
    /// the stripe measurement and the container installation (and the
    /// tab-bar and status-bar rides), so set it before the first dock;
    /// a window opened later simply appears. Every docking question
    /// ("does a stripe fit this window?", "which window is under the
    /// cursor?") goes through this closure.
    var documentWindows: () -> [NSWindow] = { [] }

    /// One side's docking configuration. `isEnabled` governs docking on
    /// the side — no drop target, no highlight, and a trap from
    /// dock(_:inWindow:side:) — while palettes already docked there
    /// stay and keep working. `landingWidth` is the landing stripe's
    /// depth perpendicular to its edge; the two stripes of an axis
    /// can never jointly cover that axis (see
    /// effectiveLandingWidths), and a docked band accepts drops
    /// across its full thickness.
    struct DockingRegion {
        var isEnabled = true
        var landingWidth: CGFloat = 220
    }

    /// The stripes never cover the whole window: this much stays
    /// dock-free in the middle of each axis.
    private static let minimumMiddleClearance: CGFloat = 40
    /// A landing width below this cannot draw a sane stripe.
    private static let minimumLandingWidth: CGFloat = 20

    private var regions: [DockSide: DockingRegion] = [
        .left: DockingRegion(), .right: DockingRegion(),
        .top: DockingRegion(), .bottom: DockingRegion(),
    ]

    /// Both COLUMN sides' landing widths: reads the left side's,
    /// writes left and right only — the top and bottom regions are
    /// per-side (their depths differ by design) and are set through
    /// setRegion(_:for:).
    var landingWidth: CGFloat {
        get { region(for: .left).landingWidth }
        set {
            for side in [DockSide.left, .right] {
                var region = region(for: side)
                region.landingWidth = validatedLandingWidth(newValue)
                regions[side] = region
            }
            clearHighlight()
        }
    }

    func region(for side: DockSide) -> DockingRegion {
        regions[side] ?? DockingRegion()
    }

    func setRegion(_ newRegion: DockingRegion, for side: DockSide) {
        var region = newRegion
        region.landingWidth = validatedLandingWidth(region.landingWidth)
        regions[side] = region
        // A live highlight would show the old geometry until the next
        // mouse move; the drag loop itself is event-isolated, so this
        // only matters for changes made between events.
        clearHighlight()
    }

    /// A usable landing width: finite, and floored so the stripe stays
    /// grabbable and drawable.
    private func validatedLandingWidth(_ width: CGFloat) -> CGFloat {
        width.isFinite ? max(width, Self.minimumLandingWidth) : Self.minimumLandingWidth
    }

    private var containers: [NSWindow: DockingContainerView] = [:]
    /// The container whose column currently shows the live insertion
    /// gap; only one gap exists at a time (the drag hovers one
    /// column), and it closes when the drag leaves that column or the
    /// session ends.
    private var gappedContainer: DockingContainerView?
    private let highlightView = ZoneHighlightView()
    private var windowCloseSubscription: NotificationToken?
    /// The current carving policy — handed to every installed
    /// container at once through the restructure, and to fresh
    /// containers at install (the inheritance rule).
    private(set) var carvingOrder: DockingCarvingOrder = .sidesFirst

    /// The band dividers' channel — the color of the area between
    /// each pair of hairlines that divide the docks from the main
    /// viewport (and, at the junctions, the pipe elbows' separation)
    /// and the pair's spread. Handed to every installed container by
    /// setDividerBore(color:width:), and to fresh containers at
    /// install (the inheritance rule).
    private(set) var dividerBoreColor: NSColor = .windowBackgroundColor
    private(set) var dividerBoreWidth: CGFloat = 1
    /// The band dividers' style (D3b): the double style's rule pair
    /// with the bore channel (the default), or the single style's
    /// one hairline with the members inset by the spacing. Stored
    /// immediately and handed to every installed container — the
    /// style change relayouts each one, preserving the docked
    /// members' thicknesses — and inherited by fresh ones at install.
    private(set) var dividerStyle: DockingDividerStyle = .doubleLine
    /// The single style's spacing s — the members' distance from
    /// the window's borders, the line, and each other. Stored,
    /// handed, and inherited like the style; the double style reads
    /// nothing of it.
    private(set) var dividerSpacing: CGFloat = 8
    /// The single style's line width w — the extent the hairline
    /// occupies on the bands' inner-edge rows. Stored, handed, and
    /// inherited like the spacing; the double style reads nothing of
    /// it (its pair's hairlines stay 1 pt).
    private(set) var dividerLineWidth: CGFloat = 1
    /// Whether a palette drag session is live — the restructure's
    /// deferral trigger (D8): a policy set mid-session stores and
    /// lands at the session's end. The reachable mid-session callers
    /// are programmatic (an lldb setter call, the self-test's
    /// session-flag seam); a menu click cannot arrive mid-drag.
    private(set) var isDragSessionActive = false
    private var pendingCarvingApply = false

    init() {
        // Detach docked utilities before their host window goes away.
        windowCloseSubscription = NotificationCenter.default.observe(
            name: NSWindow.willCloseNotification, object: nil
        ) { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                self?.hostWindowWillClose(window)
            }
        }
    }

    // MARK: Documents

    func document(kind: UtilityKind) -> UtilityDocument {
        if let existing = documents[kind] { return existing }

        let document = UtilityDocument(kind: kind)
        document.requestDrag = { [weak self] document in
            self?.beginDraggingUtility(document)
        }
        document.requestClose = { [weak self] document in
            self?.hide(document)
        }
        document.requestToggleCollapse = { [weak self] document in
            self?.toggleCollapse(document)
        }
        documents[kind] = document
        return document
    }

    func toggle(kind: UtilityKind) {
        let document = document(kind: kind)

        if document.isDocked {
            tearAway(document)
            document.floatingPanel.orderOut(nil)
        } else if document.floatingPanel.isVisible {
            document.floatingPanel.orderOut(nil)
        } else {
            let panel = document.floatingPanel
            if let mainFrame = documentWindows().first?.frame {
                panel.setFrameOrigin(NSPoint(
                    x: mainFrame.maxX + 24,
                    y: mainFrame.midY - panel.frame.height / 2))
            } else {
                panel.center()
            }
            panel.orderFrontRegardless()
        }
    }

    /// Shows all utility windows at launch, cascaded at the top right of
    /// the main screen. (Anchoring to the document window instead would
    /// race with macOS state restoration of its frame.)
    func showAllInitially() {
        guard let visibleFrame = NSScreen.main?.visibleFrame else { return }
        for (index, kind) in UtilityKind.allCases.enumerated() {
            let document = document(kind: kind)
            guard !document.isDocked, !document.floatingPanel.isVisible else { continue }

            let panel = document.floatingPanel
            let size = panel.frame.size
            let x = visibleFrame.maxX - size.width - 40 - CGFloat(index) * 28
            let y = visibleFrame.maxY - 40 - CGFloat(index) * 48
            panel.setFrameOrigin(NSPoint(
                x: max(visibleFrame.minX, x),
                y: max(visibleFrame.minY, y - size.height)))
            panel.orderFrontRegardless()
        }
    }

    private func hide(_ document: UtilityDocument) {
        tearAway(document)
        document.floatingPanel.orderOut(nil)
    }

    /// Chevron click: collapses a docked palette to its header or
    /// expands it back. The palette's height constraint carries the
    /// change, the column restacks itself, and the refit takes back
    /// what the growth pushed past the window's bottom.
    func toggleCollapse(_ document: UtilityDocument) {
        guard document.isDocked,
              let host = document.panelView.window,
              let container = containers[host],
              let side = container.side(of: document)
        else { return }
        document.setCollapsed(!document.isCollapsed)
        container.fitColumn(for: side, excluding: document)
    }

    // MARK: Drag session

    /// Custom drag loop: moves the utility while the mouse is down,
    /// tears docked panels away after a movement threshold, highlights
    /// the landing stripe of any document window under the cursor, and
    /// docks on mouse up.
    func beginDraggingUtility(_ document: UtilityDocument) {
        isDragSessionActive = true
        defer { endDragSession() }
        let mouseStart = NSEvent.mouseLocation
        let panelFrame = screenFrame(of: document)
        let offset = NSPoint(
            x: mouseStart.x - panelFrame.minX,
            y: mouseStart.y - panelFrame.minY)

        let startedDocked = document.isDocked
        var toreAway = false
        /// A drop counts only after a real drag: a plain click on a
        /// floating palette that happens to sit over a landing stripe
        /// must not dock it.
        var moved = false

        var dragging = true
        while dragging {
            guard let event = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch event.type {
            case .leftMouseDragged:
                let mouse = eventMouseLocation(event)

                if max(abs(mouse.x - mouseStart.x), abs(mouse.y - mouseStart.y)) > 10 {
                    moved = true
                }

                if startedDocked && !toreAway {
                    guard moved else { continue }
                    // A collapsed palette first expands; the chevron
                    // disappears once the floating layout takes over.
                    document.setCollapsed(false)
                    tearAway(document)
                    toreAway = true
                }

                document.floatingPanel.setFrameOrigin(NSPoint(
                    x: mouse.x - offset.x,
                    y: mouse.y - offset.y))
                if !startedDocked || toreAway {
                    document.floatingPanel.orderFrontRegardless()
                }
                let target = dropTarget(mouse: mouse)
                updateHighlight(target: target)
                updateInsertionGap(target: target, dragged: document)

            case .leftMouseUp:
                dragging = false
                // The index is computed while the preview gap is still
                // open — against the same live midlines the preview
                // used — so the drop lands in the slot the cursor
                // pointed at; the gap closes before the dock runs.
                let target = moved ? dropTarget(mouse: eventMouseLocation(event)) : nil
                closeInsertionGap()
                if let target, !startedDocked || toreAway {
                    dock(document, inWindow: target.window, side: target.side, at: target.index)
                }
                clearHighlight()

            case .leftMouseDown:
                // The previous release never arrived (it was delivered
                // to another app). End this drag and let the fresh press
                // go through normal dispatch.
                dragging = false
                closeInsertionGap()
                clearHighlight()
                NSApp.sendEvent(event)

            default:
                break
            }
        }
    }

    // MARK: Carving order

    /// Sets the carving policy. Stores immediately; the restructure
    /// (D8) runs now, or — while a drag session is live — at the
    /// session's end (the deferral).
    func setCarvingOrder(_ order: DockingCarvingOrder) {
        guard order != carvingOrder else { return }
        carvingOrder = order
        if isDragSessionActive {
            pendingCarvingApply = true
            return
        }
        applyCarvingOrderNow()
    }

    /// The restructure: close every insertion gap first (a gap pin
    /// survives a structural rebuild; an open gap against
    /// pre-restructure geometry is meaningless) — on every container,
    /// not only the tracked one — then hand the policy to every
    /// installed container: the deactivate-first re-pin of both pin
    /// sets, the all-sides re-clamp, one forced layout pass, the
    /// all-chains refit.
    private func applyCarvingOrderNow() {
        closeInsertionGap()
        for container in containers.values {
            container.hideInsertionGap()
        }
        for container in containers.values {
            container.setCarvingOrder(carvingOrder)
        }
    }

    /// The drag session's end — the deferred restructure's landing
    /// spot: the flag lowers, and a policy set mid-session applies.
    private func endDragSession() {
        isDragSessionActive = false
        guard pendingCarvingApply else { return }
        pendingCarvingApply = false
        applyCarvingOrderNow()
    }

    // MARK: Divider bore

    /// Sets the band dividers' channel — the color of the area
    /// between each pair of hairlines that divide the docks from the
    /// main viewport (and, at the junctions, the pipe elbows'
    /// separation) and the pair's spread. Stores immediately and
    /// hands both knobs to every installed container; fresh
    /// containers inherit them at install. Display-only — the
    /// containers' didSets re-draw the dividers — so, unlike the
    /// carving order, no drag-session deferral is needed. A
    /// non-finite width keeps the current one.
    func setDividerBore(color: NSColor, width: CGFloat) {
        dividerBoreColor = color
        dividerBoreWidth = width.isFinite ? max(0, width) : dividerBoreWidth
        for container in containers.values {
            container.dividerBoreColor = dividerBoreColor
            container.dividerBoreWidth = dividerBoreWidth
        }
    }

    /// The bore knobs' hand-off at install — the inheritance rule: a
    /// fresh container picks up the controller's stored channel.
    private func applyDividerBore(to container: DockingContainerView) {
        container.dividerBoreColor = dividerBoreColor
        container.dividerBoreWidth = dividerBoreWidth
    }

    // MARK: Divider style

    /// Sets the band dividers' style (D3b). Stored immediately and
    /// handed to every installed container — each one relayouts,
    /// preserving its docked members' thicknesses (the bands
    /// shift by the single style's overhead, then the pins, the
    /// chains, and the refits rebuild); fresh containers inherit the
    /// style at install. The relayouts rebuild the chains, and an
    /// open insertion gap's pin belongs to the old chain — every
    /// gap closes first (the restructure's discipline). Like the
    /// carving order, and unlike the display-only bore knobs, this
    /// is a structural change; the reachable mid-session callers
    /// remain programmatic only.
    func setDividerStyle(_ style: DockingDividerStyle) {
        guard style != dividerStyle else { return }
        dividerStyle = style
        closeInsertionGap()
        for container in containers.values {
            container.hideInsertionGap()
        }
        for container in containers.values {
            container.dividerStyle = dividerStyle
        }
    }

    /// Sets the single style's spacing s. Stored immediately and
    /// handed to every installed container — a change relayouts the
    /// single-style containers the same way the style change does,
    /// WITHOUT the thickness shift (the spacing is a spacing knob;
    /// the members' thicknesses ride their bands' fixed extents) —
    /// and the double-style containers read nothing of it: the knob
    /// is inert while they are active, and the choice pre-configures
    /// the switch back. A non-finite value keeps the current one;
    /// negatives clamp to 0.
    func setDividerSpacing(_ spacing: CGFloat) {
        let clamped = spacing.isFinite ? max(0, spacing) : dividerSpacing
        guard clamped != dividerSpacing else { return }
        dividerSpacing = clamped
        closeInsertionGap()
        for container in containers.values {
            container.hideInsertionGap()
        }
        for container in containers.values {
            container.dividerSpacing = dividerSpacing
        }
    }

    /// Sets the single style's line width w. Stored immediately and
    /// handed to every installed container — a change relayouts the
    /// single-style containers the same way a spacing change does,
    /// WITHOUT the thickness shift (the spacing change's precedent:
    /// the members' thicknesses ride their bands' fixed extents,
    /// changing by Δw) — and the double-style containers read nothing
    /// of it: the knob is inert while they are active, and the choice
    /// pre-configures the switch back. A non-finite value keeps the
    /// current one; negatives clamp to 0. A 0-width line is legal —
    /// no visible line, pure spacing, the strip's grab unaffected.
    func setDividerLineWidth(_ lineWidth: CGFloat) {
        let clamped = lineWidth.isFinite ? max(0, lineWidth) : dividerLineWidth
        guard clamped != dividerLineWidth else { return }
        dividerLineWidth = clamped
        closeInsertionGap()
        for container in containers.values {
            container.hideInsertionGap()
        }
        for container in containers.values {
            container.dividerLineWidth = dividerLineWidth
        }
    }

    /// The divider style knobs' hand-off at install — the inheritance
    /// rule: a fresh container picks up the stored spacing, style,
    /// and line width, in that order — the spacing-then-style-then-
    /// width order. The spacing write is inert on a fresh container
    /// (it starts in the double style, which reads nothing of it),
    /// the style write relayouts it into the single style, and the
    /// width write completes the single style's geometry through its
    /// own relayout (the width is part of the single-mode relayout);
    /// on an empty container each pass is a trivial rebuild.
    private func applyDividerStyle(to container: DockingContainerView) {
        container.dividerSpacing = dividerSpacing
        container.dividerStyle = dividerStyle
        container.dividerLineWidth = dividerLineWidth
    }

    /// Whether the seams' and the trailing handle's grip pills draw —
    /// the application-level knob behind the demo's View-menu toggle.
    /// Stored immediately, handed to every installed container, and
    /// inherited by fresh ones at install; the strips themselves stay
    /// (they are the grab).
    private(set) var dividerHandlesVisible = true

    func setDividerHandlesVisible(_ visible: Bool) {
        dividerHandlesVisible = visible
        for container in containers.values {
            container.dividerHandlesVisible = visible
        }
    }

    // MARK: Status bar

    /// Shows or hides the window's status bar — the View menu's
    /// per-window toggle. The first show wraps the window's content
    /// in the root view (the bar plus the content area); the wrap
    /// moves the current content — docked container or plain —
    /// unchanged, so the docking bands ride the bar from the first
    /// toggle on. The root stays once installed; hiding only
    /// collapses the bar. A hide on a never-wrapped window is a
    /// no-op — the lazy contract keeps the classic structure until
    /// the bar's first show — and the toggle only acts on document
    /// windows: the Tab Dock panel can become key (titled,
    /// non-activating), and it must never gain a bar.
    func setStatusBarVisible(_ visible: Bool, in window: NSWindow) {
        guard isDocumentWindow(window) else { return }
        let root: WindowRootView
        if let existing = window.contentView as? WindowRootView {
            root = existing
        } else if visible, let content = window.contentView {
            root = WindowRootView.wrapping(content)
            window.contentView = root
            root.statusBar.setSummary(dockingSummary(in: window))
        } else {
            return
        }
        root.setStatusBarVisible(visible)
    }

    /// Whether the window's status bar is showing — false when the
    /// window was never wrapped (the launch default) or is not a
    /// document window at all.
    func statusBarVisible(in window: NSWindow) -> Bool {
        guard isDocumentWindow(window),
              let root = window.contentView as? WindowRootView
        else { return false }
        return root.statusBarVisible
    }

    /// Whether the window is one of the app's document windows —
    /// the only windows the status bar may wrap. The Tab Dock panel
    /// can become the key window (titled, non-activating) and is the
    /// one non-document surface the View-menu action could reach.
    private func isDocumentWindow(_ window: NSWindow) -> Bool {
        documentWindows().contains { $0 === window }
    }

    /// The window's docking summary — the status bar's text. The
    /// sides holding docked palettes with their counts, joined;
    /// "No docked palettes" when the window hosts nothing.
    func dockingSummary(in window: NSWindow) -> String {
        guard let container = containers[window] else {
            return "No docked palettes"
        }
        let parts = DockSide.allCases
            .map { (side: $0, count: container.dockedCount(for: $0)) }
            .filter { $0.count > 0 }
            .map { "\($0.side.name) \($0.count)" }
        return parts.isEmpty ? "No docked palettes" : parts.joined(separator: " · ")
    }

    /// Pushes the summary to the window's bar on every membership
    /// change — a wrapped window's label stays current whether the
    /// bar is visible or not; an unwrapped window has no label to
    /// write.
    private func updateStatusBarSummary(in window: NSWindow) {
        guard let root = window.contentView as? WindowRootView else { return }
        root.statusBar.setSummary(dockingSummary(in: window))
    }

    /// The landing zone under the cursor, resolved by the corner
    /// procedure (deterministic and complete):
    ///
    /// 1. Windows are walked front to back (NSApp.orderedWindows): the
    ///    first managed, visible window containing the cursor decides;
    ///    a window in front cannot shadow one behind it, and a window
    ///    behind cannot win through the front one's middle.
    /// 2. Candidates are the ENABLED sides whose region (its docked
    ///    band when docked, its stripe otherwise) contains the cursor.
    ///    A disabled side's docked band is occupied, never a
    ///    candidate: a cursor inside it falls through to the next
    ///    candidate, and a candidate region loses there too — the
    ///    enabled sides' regions must not swallow a disabled band.
    /// 3. One candidate wins outright. Two (always on different axes)
    ///    resolve by the NEAREST WINDOW EDGE: the cursor's distance to
    ///    the candidate's own edge — smaller wins, so the canonical
    ///    drag-along-the-left-edge gesture inside the top stripe's
    ///    reach aims at the left. Ties (within 0.5 pt) break in the
    ///    fixed order left, right, top, bottom.
    ///
    /// The result carries the stack index computed against the
    /// winner's side (see DockingContainerView.insertionIndex).
    private func dropTarget(mouse: NSPoint) -> (window: NSWindow, side: DockSide, index: Int)? {
        let managed = Set(documentWindows().map(ObjectIdentifier.init))
        for window in NSApp.orderedWindows where managed.contains(ObjectIdentifier(window)) {
            guard window.frame.contains(mouse),
                  // Tabbed windows share one frame and hidden tabs still
                  // report isVisible, so dock into the tab that is
                  // actually drawn.
                  window.occlusionState.contains(.visible)
            else { continue }
            let contentFrame = window.contentScreenFrame
            guard contentFrame.width > 0, contentFrame.height > 0 else { return nil }
            // The docking surface is the content frame itself — the
            // premise every stripe gate below measures from. A point
            // inside the window but outside the surface is chrome
            // (the title bar above it; the status bar below it once
            // the window is wrapped) and resolves nothing: the
            // bottom gate alone would catch it, handing the bar's
            // strip to the bottom side.
            guard contentFrame.contains(mouse) else { return nil }

            // A cursor inside a disabled side's docked band is over
            // occupied space: no candidate wins there, whatever else
            // contains the point.
            let overDisabledBand = DockSide.allCases.contains { side in
                !region(for: side).isEnabled
                    && dockedBandFrame(of: side, in: window, contentFrame: contentFrame)?.contains(mouse) == true
            }

            let widths = effectiveLandingWidths(of: window)
            var candidates: [(side: DockSide, distance: CGFloat)] = []
            for side in DockSide.allCases where region(for: side).isEnabled {
                let width = widths[side] ?? 0
                guard width > 0 else { continue }
                switch side {
                case .left:
                    guard mouse.x < window.frame.minX + width else { continue }
                    candidates.append((side, mouse.x - window.frame.minX))
                case .right:
                    guard mouse.x > window.frame.maxX - width else { continue }
                    candidates.append((side, window.frame.maxX - mouse.x))
                case .top:
                    guard mouse.y > contentFrame.maxY - width else { continue }
                    candidates.append((side, contentFrame.maxY - mouse.y))
                case .bottom:
                    guard mouse.y < contentFrame.minY + width else { continue }
                    candidates.append((side, mouse.y - contentFrame.minY))
                }
            }
            guard !overDisabledBand else { return nil }
            guard let winner = candidates.min(by: { lhs, rhs in
                // The nearest edge wins; ties (within 0.5 pt) break in
                // the enum's fixed order: left, right, top, bottom.
                if abs(lhs.distance - rhs.distance) > 0.5 {
                    return lhs.distance < rhs.distance
                }
                return lhs.side.rawValue < rhs.side.rawValue
            }) else { return nil }
            let index = containers[window]?.insertionIndex(at: mouse, in: winner.side) ?? 0
            return (window, winner.side, index)
        }
        return nil
    }

    /// A side's docked band as a screen rect (nil while empty or —
    /// degenerate — without a usable extent): the band hugs its
    /// window edge along the full extent of the content rect on the
    /// perpendicular axis.
    private func dockedBandFrame(of side: DockSide, in window: NSWindow, contentFrame: NSRect) -> NSRect? {
        let thickness = containers[window]?.sideThickness(for: side) ?? 0
        guard thickness > 0 else { return nil }
        switch side {
        case .left:
            return NSRect(x: window.frame.minX, y: contentFrame.minY,
                           width: thickness, height: contentFrame.height)
        case .right:
            return NSRect(x: window.frame.maxX - thickness, y: contentFrame.minY,
                           width: thickness, height: contentFrame.height)
        case .top:
            return NSRect(x: contentFrame.minX, y: contentFrame.maxY - thickness,
                           width: contentFrame.width, height: thickness)
        case .bottom:
            return NSRect(x: contentFrame.minX, y: contentFrame.minY,
                           width: contentFrame.width, height: thickness)
        }
    }

    /// The drop-accepting depth along a window's side: the side's
    /// docked band when one is docked — the region is the band, and
    /// the highlight matches it; otherwise the configured stripe,
    /// capped per axis at (axis extent − 40) / 2 so the two stripes of
    /// an axis always leave a 40 pt band mid-window. Horizontal sides
    /// read the window frame's x-extent (the title bar does not affect
    /// x); vertical sides read the CONTENT rect's y-extent — the title
    /// bar is never a landing zone. When the two sides of an axis
    /// would jointly cover it, the side with the wider docked band
    /// keeps its region and the other yields — per axis
    /// independently. A disabled side's docked extent still occupies
    /// its space: every enabled side's region is capped at
    /// axis budget − the disabled sides' docked extents, so it can
    /// never extend over a disabled band.
    private func effectiveLandingWidth(for side: DockSide, of window: NSWindow) -> CGFloat {
        effectiveLandingWidths(of: window)[side] ?? 0
    }

    private func effectiveLandingWidths(of window: NSWindow) -> [DockSide: CGFloat] {
        var widths: [DockSide: CGFloat] = [:]
        let contentFrame = window.contentScreenFrame
        for axis in [DockSide.left, .top] {
            let sides: [DockSide]
            let budget: CGFloat
            switch axis {
            case .left:
                sides = [.left, .right]
                budget = max(window.frame.width - Self.minimumMiddleClearance, 0)
            default:
                sides = [.top, .bottom]
                budget = max(contentFrame.height - Self.minimumMiddleClearance, 0)
            }

            let disabledDocked = sides
                .filter { !region(for: $0).isEnabled }
                .reduce(CGFloat(0)) { $0 + (containers[window]?.sideThickness(for: $1) ?? 0) }
            let enabledCap = max(budget - disabledDocked, 0)

            var raws: [DockSide: CGFloat] = [:]
            for side in sides where region(for: side).isEnabled {
                let dockedThickness = containers[window]?.sideThickness(for: side) ?? 0
                if dockedThickness > 0 {
                    // The user's rule: a side with a docked band is its
                    // band — never wider (drops past the band's inner
                    // edge stay over the content), never narrower — and
                    // capped, so no single region can cover the axis.
                    raws[side] = min(dockedThickness, enabledCap)
                } else {
                    raws[side] = min(region(for: side).landingWidth, budget / 2, enabledCap)
                }
            }

            let first = raws[sides[0]] ?? 0
            let second = raws[sides[1]] ?? 0
            guard first + second > budget else {
                widths.merge(raws) { _, new in new }
                continue
            }
            // The yield rule: the side with the wider docked band
            // keeps its region — docked-vs-stripe and
            // docked-vs-docked alike; ties keep the axis's first side
            // (left, top), matching the two-sided behavior.
            let firstDocked = containers[window]?.sideThickness(for: sides[0]) ?? 0
            let secondDocked = containers[window]?.sideThickness(for: sides[1]) ?? 0
            if firstDocked >= secondDocked {
                widths[sides[0]] = first
                widths[sides[1]] = max(budget - first, 0)
            } else {
                widths[sides[0]] = max(budget - second, 0)
                widths[sides[1]] = second
            }
        }
        return widths
    }

    private func screenFrame(of document: UtilityDocument) -> NSRect {
        let view = document.panelView
        if let window = view.window {
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }
        return document.floatingPanel.frame
    }

    // MARK: Highlight

    private func updateHighlight(target: (window: NSWindow, side: DockSide, index: Int)?) {
        guard let target,
              let contentView = target.window.contentView
        else {
            clearHighlight()
            return
        }

        // The badge's host is the docking surface — the root's
        // content area above the status bar on a wrapped window, the
        // plain content view otherwise — so the stripe it draws
        // lands edge to edge with the actual band.
        let surface = (contentView as? WindowRootView)?.contentArea ?? contentView
        if highlightView.superview !== surface {
            highlightView.removeFromSuperview()
            highlightView.frame = surface.bounds
            highlightView.autoresizingMask = [.width, .height]
            surface.addSubview(highlightView, positioned: .above, relativeTo: nil)
        }
        highlightView.landingWidth = effectiveLandingWidth(for: target.side, of: target.window)
        highlightView.side = target.side
        highlightView.isHidden = false
        highlightView.needsDisplay = true
    }

    private func clearHighlight() {
        highlightView.isHidden = true
        highlightView.removeFromSuperview()
    }

    // MARK: Insertion gap

    /// Keeps the live insertion gap in step with the drag: the hovered
    /// side opens a slot at the landing index — the stack below
    /// makes way, native-tab style — and the slot closes when the
    /// drag leaves the side or switches to another window's. The
    /// slot's size is the dragged palette's extent along the side's
    /// LENGTH axis plus the seam divider (its height for a column,
    /// its width for a row).
    private func updateInsertionGap(
        target: (window: NSWindow, side: DockSide, index: Int)?,
        dragged: UtilityDocument
    ) {
        guard let target,
              let container = containers[target.window]
        else {
            closeInsertionGap()
            return
        }
        if container !== gappedContainer {
            closeInsertionGap()
        }
        // The slot reserves the seam the drop will leave: the double
        // style's divider extent, or the single style's s gap.
        let seamExtent = container.dividerStyle == .singleLine
            ? container.dividerSpacing
            : PaletteDividerView.dividerHeight
        let slotLength = target.side.orientation.lengthConstant(of: dragged.panelView)
            + seamExtent
        container.showInsertionGap(
            at: target.index,
            in: target.side,
            gapHeight: slotLength)
        gappedContainer = container
    }

    private func closeInsertionGap() {
        gappedContainer?.hideInsertionGap()
        gappedContainer = nil
    }

    // MARK: Dock and tear away

    /// Docks a utility on a side of a document window. A disabled side
    /// is refused (DockingRegion.isEnabled): a debug trap, and a
    /// silent refusal in release builds. The `at` index is the stack
    /// position (nil appends at the end); the drag path derives it from
    /// the drop point. The protocol, in order:
    ///
    /// 1. detach, if this is a re-dock (keeping the shaped height);
    ///    otherwise carry the floating height into the height constant;
    /// 2. install the container, if the window has none;
    /// 3. hand ownership over (markDocked) — the palette must enter
    ///    the column already yielding its width to it;
    /// 4. park the floating panel with an empty content view;
    /// 5. adopt the palette into the column (which also clears its
    ///    translatesAutoresizingMaskIntoConstraints — see DockingContainerView.insert).
    func dock(_ document: UtilityDocument, inWindow window: NSWindow, side: DockSide, at index: Int? = nil) {
        guard region(for: side).isEnabled else {
            // The same condition a drop refuses silently; programmatic
            // misuse additionally traps in debug builds.
            assertionFailure("Docking is disabled on the \(side.name.lowercased()) side")
            return
        }
        clearHighlight()

        if document.isDocked {
            // A re-dock keeps the palette's shaped extent along the
            // OLD side's length axis: the detach restored it through
            // markFloating, and the palette's stale frame must not
            // overwrite it.
            detachFromHost(document)
        } else {
            // The height the palette was shaped to while floating
            // carries into the docked stack — the same carry serves a
            // column (it becomes the palette's docked height) and a
            // row (the row's thickness grows to fit it).
            document.panelView.heightConstant = document.panelView.bounds.height
        }

        let container = installContainerIfNeeded(in: window)

        document.markDocked(in: side)

        document.floatingPanel.orderOut(nil)
        document.floatingPanel.contentView = NSView(frame: .zero)

        container.insert(document, in: side, at: index ?? Int.max)
        updateStatusBarSummary(in: window)
    }

    /// Tears a docked utility out of its host window and shows it
    /// floating again — at a deliberate size: at least the content
    /// width and the natural height, keeping the sizes the user shaped.
    /// Never at a stale saved frame.
    func tearAway(_ document: UtilityDocument) {
        guard document.isDocked else { return }
        detachFromHost(document)

        document.floatingPanel.contentView = document.panelView
        // Adoption hygiene: the panel's contentView assignment must not
        // leave an autoresizing-mask translation behind (see
        // DockingContainerView.insert for why that collapses hosts).
        document.panelView.translatesAutoresizingMaskIntoConstraints = false

        let width = max(document.panelView.contentWidth, document.currentWidth)
        let height = max(document.panelView.heightConstant, document.panelHeight)
        document.panelView.widthConstant = width
        document.floatingPanel.setContentSize(NSSize(width: width, height: height))
        document.markFloating()
    }

    private func detachFromHost(_ document: UtilityDocument) {
        guard let host = document.panelView.window,
              let container = containers[host]
        else { return }

        container.remove(document)

        // Restore the plain content view when the last panel leaves.
        if container.isEmpty, host.contentView === container {
            // The engine keeps active constraints alive for views that
            // left the hierarchy; the container's pins must go before
            // it is discarded, or they would tie the restored content
            // to its orphaned zero-size columns.
            container.deactivateConstraints()
            host.contentView = container.mainContentView
            containers.removeValue(forKey: host)
        } else if container.isEmpty, let root = host.contentView as? WindowRootView {
            // The window was wrapped while palettes were docked: the
            // same dispose, aimed at the root's content area.
            container.deactivateConstraints()
            root.adoptContent(container.mainContentView)
            containers.removeValue(forKey: host)
        }
        document.markFloating()
        updateStatusBarSummary(in: host)
    }

    private func installContainerIfNeeded(in window: NSWindow) -> DockingContainerView {
        if let existing = containers[window] { return existing }
        guard let contentView = window.contentView else {
            preconditionFailure("Expected a document window with content")
        }

        // A wrapped window hosts the container inside the root's
        // content area; the classic window swaps its content view
        // directly. The container's bounds — and with them the
        // bands' edges — are the same either way: the content area
        // is everything the status bar leaves.
        if let root = contentView as? WindowRootView {
            let container = DockingContainerView(
                mainContentView: root.content, carvingOrder: carvingOrder)
            root.adoptContent(container)
            // The adoption's pins must solve before the caller's
            // first budget read: the classic path hands the container
            // the window's content rect synchronously, the adoption
            // does not — a fresh container here still carries a zero
            // frame, and the first dock's thickness write would
            // budget against zero (the plan's forced-pass discipline
            // for any budget that follows structural change).
            root.layoutSubtreeIfNeeded()
            applyDividerBore(to: container)
            applyDividerStyle(to: container)
            container.dividerHandlesVisible = dividerHandlesVisible
            containers[window] = container
            return container
        }

        let container = DockingContainerView(
            mainContentView: contentView, carvingOrder: carvingOrder)
        applyDividerBore(to: container)
        applyDividerStyle(to: container)
        container.dividerHandlesVisible = dividerHandlesVisible
        window.contentView = container
        containers[window] = container
        return container
    }

    private func hostWindowWillClose(_ window: NSWindow) {
        guard let container = containers[window] else { return }
        for document in container.allDocuments {
            tearAway(document)
            document.floatingPanel.orderOut(nil)
        }
        containers.removeValue(forKey: window)
    }

    #if DEBUG
    /// The PH20 deferral seam: raises and lowers the drag-session
    /// flag through the same end-of-session path a real drag runs —
    /// a policy set while the seam's flag is up defers, and lowering
    /// the flag applies it. The self-test cannot run modal drags, so
    /// it drives the flag directly (D8).
    func selfTestSetDragSessionActive(_ active: Bool) {
        if active {
            isDragSessionActive = true
        } else {
            endDragSession()
        }
    }

    /// The self-test's corner-probe entry (PH17): the target the drag
    /// path would resolve at the given point, or nil where a drop
    /// refuses.
    func probeDropTarget(mouse: NSPoint) -> (window: NSWindow, side: DockSide, index: Int)? {
        dropTarget(mouse: mouse)
    }

    /// The self-test's PH17 diagnostic: the inputs dropTarget reads,
    /// for debugging a probe that refuses.
    func debugDropDiagnostics(mouse: NSPoint) -> String {
        guard let window = documentWindows().first else { return "no window" }
        let widths = effectiveLandingWidths(of: window)
        return "widths=\(widths) managed=\(documentWindows().count) content=\(window.contentScreenFrame) occlusion=\(window.occlusionState.contains(.visible)) contains=\(window.frame.contains(mouse)) container=\(containers[window] != nil) leftT=\(containers[window]?.sideThickness(for: .left) ?? -1) bottomT=\(containers[window]?.sideThickness(for: .bottom) ?? -1) leftEnabled=\(region(for: .left).isEnabled) bottomEnabled=\(region(for: .bottom).isEnabled)"
    }
    #endif
}
