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

/// Creates the utility windows, runs their drag sessions, and manages
/// docking containers for the document windows.
@MainActor
final class UtilityDockingController {

    private(set) var documents: [UtilityKind: UtilityDocument] = [:]
    var documentWindows: () -> [NSWindow] = { [] }

    /// One side's docking configuration. `isEnabled` governs docking on
    /// the side — no drop target, no highlight, and a trap from
    /// dock(_:inWindow:side:) — while palettes already docked there
    /// stay and keep working. `landingWidth` is the landing stripe's
    /// width; the two stripes can never jointly cover a window (see
    /// effectiveLandingWidth), and a docked column accepts drops across
    /// its full width.
    struct DockingRegion {
        var isEnabled = true
        var landingWidth: CGFloat = 220
    }

    /// The stripes never cover the whole window: this much stays
    /// dock-free in the middle.
    private static let minimumMiddleClearance: CGFloat = 40
    /// A landing width below this cannot draw a sane stripe.
    private static let minimumLandingWidth: CGFloat = 20

    private var regions: [DockSide: DockingRegion] = [.left: DockingRegion(), .right: DockingRegion()]

    /// Both sides' landing widths: reads the left side's, writes both.
    var landingWidth: CGFloat {
        get { region(for: .left).landingWidth }
        set {
            for side in DockSide.allCases {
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

    /// The landing zone under the cursor: a document window counts only
    /// while the cursor is inside one of its edge stripes — or over a
    /// column the window already carries on that side — never anywhere
    /// in its middle. Windows are walked front to back
    /// (NSApp.orderedWindows): the first window under the cursor
    /// decides, so a window in front cannot shadow one behind it, and a
    /// window behind cannot win through the front one's middle. The
    /// result also carries the stack index the drop implies (see
    /// DockingContainerView.insertionIndex).
    private func dropTarget(mouse: NSPoint) -> (window: NSWindow, side: DockSide, index: Int)? {
        let managed = Set(documentWindows().map(ObjectIdentifier.init))
        for window in NSApp.orderedWindows where managed.contains(ObjectIdentifier(window)) {
            guard window.frame.contains(mouse),
                  // Tabbed windows share one frame and hidden tabs still
                  // report isVisible, so dock into the tab that is
                  // actually drawn.
                  window.occlusionState.contains(.visible)
            else { continue }
            for side in DockSide.allCases where region(for: side).isEnabled {
                let width = effectiveLandingWidth(for: side, of: window)
                if side == .left ? mouse.x < window.frame.minX + width
                                 : mouse.x > window.frame.maxX - width {
                    let index = containers[window]?.insertionIndex(at: mouse, in: side) ?? 0
                    return (window, side, index)
                }
            }
            return nil
        }
        return nil
    }

    /// The drop-accepting width along a window's side: the side's
    /// docked column when one is docked — the region is the column,
    /// and the highlight matches it; otherwise the configured
    /// stripe, capped at (window width − 40) / 2 so the two stripes
    /// always leave a 40 pt band mid-window. When a column and the
    /// opposite stripe would jointly cover the window, the column's
    /// side keeps its region and the other yields.
    private func effectiveLandingWidth(for side: DockSide, of window: NSWindow) -> CGFloat {
        effectiveLandingWidths(of: window)[side] ?? 0
    }

    private func effectiveLandingWidths(of window: NSWindow) -> [DockSide: CGFloat] {
        let budget = max(window.frame.width - Self.minimumMiddleClearance, 0)
        var raws: [DockSide: CGFloat] = [:]
        for side in DockSide.allCases where region(for: side).isEnabled {
            let columnWidth = containers[window]?.columnWidth(for: side) ?? 0
            if columnWidth > 0 {
                // The user's rule: a side with a docked column is its
                // column — never wider (drops past the column's inner
                // edge stay over the content), never narrower — and
                // capped at the budget, so no single region, however
                // wide its column, can cover the window.
                raws[side] = min(columnWidth, budget)
            } else {
                raws[side] = min(region(for: side).landingWidth, budget / 2)
            }
        }
        let left = raws[.left] ?? 0
        let right = raws[.right] ?? 0
        guard left + right > budget else { return raws }
        let leftColumn = containers[window]?.columnWidth(for: .left) ?? 0
        let rightColumn = containers[window]?.columnWidth(for: .right) ?? 0
        if leftColumn >= rightColumn {
            return [.left: left, .right: max(budget - left, 0)]
        }
        return [.left: max(budget - right, 0), .right: right]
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

        if highlightView.superview !== contentView {
            highlightView.removeFromSuperview()
            highlightView.frame = contentView.bounds
            highlightView.autoresizingMask = [.width, .height]
            contentView.addSubview(highlightView, positioned: .above, relativeTo: nil)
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
    /// column opens a slot at the landing index — the stack below
    /// makes way, native-tab style — and the slot closes when the
    /// drag leaves the column or switches to another window's.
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
        container.showInsertionGap(
            at: target.index,
            in: target.side,
            gapHeight: dragged.panelView.heightConstant + PaletteDividerView.dividerHeight)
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
            assertionFailure("Docking is disabled on the \(side == .left ? "left" : "right") side")
            return
        }
        clearHighlight()

        if document.isDocked {
            // A re-dock keeps the palette's shaped height: the detach
            // restored it through markFloating, and the palette's
            // stale frame must not overwrite it.
            detachFromHost(document)
        } else {
            // The height the palette was shaped to while floating
            // carries into the docked stack.
            document.panelView.heightConstant = document.panelView.bounds.height
        }

        let container = installContainerIfNeeded(in: window)

        document.markDocked()

        document.floatingPanel.orderOut(nil)
        document.floatingPanel.contentView = NSView(frame: .zero)

        container.insert(document, inColumn: side, at: index ?? Int.max)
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
        }
        document.markFloating()
    }

    private func installContainerIfNeeded(in window: NSWindow) -> DockingContainerView {
        if let existing = containers[window] { return existing }
        guard let contentView = window.contentView else {
            preconditionFailure("Expected a document window with content")
        }

        let container = DockingContainerView(mainContentView: contentView)
        window.contentView = container
        containers[window] = container
        return container
    }

    private func hostWindowWillClose(_ window: NSWindow) {
        guard let container = containers[window] else { return }
        for document in container.leftDocuments + container.rightDocuments {
            tearAway(document)
            document.floatingPanel.orderOut(nil)
        }
        containers.removeValue(forKey: window)
    }
}
