//
//  UtilityDockingLayout.swift
//  MultiTabbed
//
//  The layout machinery of utility docking: the container that hosts
//  docked columns beside the document content, the columns and their
//  resize dividers, the landing-zone highlight, and the event helper
//  the manual drag loops share.
//
//  Two invariants hold everywhere in this file:
//
//  1. Nothing may ever demand a change of the document window's
//     frame. The container is the window's content view with
//     translatesAutoresizingMaskIntoConstraints on — it follows the window; nothing
//     pins the window to it; a column's palette chain hangs from the
//     column's top and is never pinned to its bottom. If any required
//     constraint in this tree could only be satisfied by resizing the
//     window, the engine would do exactly that (and the window would
//     collapse to its chrome) — this layout is built so that it cannot.
//
//  2. A palette adopted into a column always gets
//     translatesAutoresizingMaskIntoConstraints = false first (see insert). AppKit
//     leaves it on after panel contentView assignments, and the
//     autoresizing constraints it would then synthesize against the
//     empty column are stale, required, and force the column's height
//     to zero — the window-collapse bug this rewrite is built around.
//
//  Copyright 2026 Roberto Avanzi. All rights reserved.
//  Distributed under the MIT License.
//

import AppKit

/// The event's own global mouse location, in AppKit coordinates.
/// Drag loops must follow the events they dequeue: the live cursor
/// (NSEvent.mouseLocation) may already be elsewhere when a queued
/// event is processed.
@MainActor
func eventMouseLocation(_ event: NSEvent) -> NSPoint {
    guard let cgEvent = event.cgEvent,
          let mainScreen = NSScreen.screens.first
    else { return NSEvent.mouseLocation }
    let cg = cgEvent.location
    return NSPoint(x: cg.x, y: mainScreen.frame.maxY - cg.y)
}

// MARK: - Zone highlight

/// Overlay that marks the landing stripe — the vertical band along
/// the side of a document window that accepts a utility being dragged
/// above it.
@MainActor
final class ZoneHighlightView: NSView {

    var side: DockSide = .left {
        didSet { needsDisplay = true }
    }
    /// The drop region's width along the window's side: the effective
    /// width the controller computed (the side's stripe, or its docked
    /// column when wider). The controller caps and feeds it; the only
    /// stripe default lives in DockingRegion.
    var landingWidth: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ rect: NSRect) {
        // A degenerate width draws nothing rather than an inverted rect.
        guard landingWidth > 10 else { return }
        let stripeWidth = landingWidth
        // The badge is the drop region inset 5 pt on every side: the
        // width already carries both horizontal insets (− 10), so the
        // right side's x starts at the region's inner edge plus the
        // inset — width − stripe + 5 — or the badge lands 10 pt too
        // far left, outside a docked column's bounds.
        let zoneRect = NSRect(
            x: side == .left ? 5 : bounds.width - stripeWidth + 5,
            y: 5,
            width: stripeWidth - 10,
            height: bounds.height - 10)

        let path = NSBezierPath(roundedRect: zoneRect, xRadius: 8, yRadius: 8)
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

// MARK: - Palette divider

/// The draggable divider between two stacked docked palettes, and —
/// with a nil `below` — the resize handle below a column's bottom-most
/// palette. Dragging a seam resizes the palette above it and moves the
/// stack below at their gesture-start sizes, capping them bottom-up at
/// the window's floor; the bottom handle grows the last palette into
/// the empty space below it. A seam whose palette above is collapsed
/// is inert (a collapsed header cannot be resized); a seam whose
/// palette below is collapsed still drags, the collapsed palette
/// riding along at its header height.
@MainActor
final class PaletteDividerView: NSView {

    static let dividerHeight: CGFloat = 7
    /// An expanded palette can be squeezed to a sliver, but no further.
    static let minimumPaletteHeight: CGFloat = 44

    let above: UtilityDocument
    let below: UtilityDocument?

    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    /// A seam whose palette above is collapsed is inert: a collapsed
    /// header has a fixed height and cannot be resized. A seam whose
    /// palette *below* is collapsed still drags — the collapsed
    /// palette rides along as a passenger at its header height
    /// (the drag restores its snapshot and the refit accounts for
    /// the header as its minimum).
    var isEnabled: Bool {
        !above.isCollapsed
    }

    /// The drag loop's event tracking suspends the tracking machinery,
    /// so the mouse-exited event for a cursor that left mid-drag never
    /// arrives; the hover state re-derives from the ending event's own
    /// position (the live cursor may already be elsewhere — see
    /// eventMouseLocation).
    private func mouseIsInside(_ point: NSPoint) -> Bool {
        guard let window else { return false }
        let locationInWindow = window.convertPoint(fromScreen: point)
        return bounds.contains(convert(locationInWindow, from: nil))
    }

    init(above: UtilityDocument, below: UtilityDocument?) {
        self.above = above
        self.below = below
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PaletteDividerView is created in code only")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isEnabled {
            isHovered = true
            NSCursor.resizeUpDown.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    /// Manual drag loop: writes the palettes' height constraints; the
    /// column's constraint chain applies them.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let column = superview,
              let container = column.superview as? DockingContainerView
        else { return }

        let startMouse = eventMouseLocation(event)
        let startAboveHeight = above.panelView.heightConstant
        // The last palette's headroom: from the column's top to the
        // palette's top, in the column's flipped coordinates.
        let paletteTop = above.panelView.frame.minY
        let columnHeight = column.bounds.height
        let minimum = Self.minimumPaletteHeight
        // A seam drag moves the stack below the seam: their
        // gesture-start sizes ride along, restored live (see
        // DockingContainerView.applySeamDrag).
        var startBelowHeights: [UtilityDocument: CGFloat] = [:]
        if below != nil {
            startBelowHeights = container.seamDragStartHeights(above: above)
        }

        var dragging = true
        while dragging {
            guard let dragEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch dragEvent.type {
            case .leftMouseDragged:
                // Screen coordinates grow upward; the column's flipped
                // coordinates grow downward. Dragging down (dy < 0)
                // grows the palette above the divider.
                let dy = eventMouseLocation(dragEvent).y - startMouse.y
                let delta = -dy

                if below != nil {
                    // A seam: the palette above resizes; the stack
                    // below rides along at its sizes, capping
                    // bottom-up at the window's floor.
                    container.applySeamDrag(
                        above: above,
                        toHeight: startAboveHeight + delta,
                        restoring: startBelowHeights)
                } else {
                    // The bottom handle: the palette grows into the
                    // empty space below, never past the column's floor
                    // — reserving the handle's own extent so it stays
                    // fully inside the column.
                    let maxHeight = max(minimum, columnHeight - paletteTop - PaletteDividerView.dividerHeight)
                    let newAbove = min(max(startAboveHeight + delta, minimum), maxHeight)
                    above.panelView.heightConstant = newAbove
                }

            case .leftMouseUp:
                dragging = false
                // The exited event for leaving mid-drag was swallowed by
                // the tracking-mode loop; re-derive the hover state so
                // the divider returns to normal.
                isHovered = isEnabled && mouseIsInside(eventMouseLocation(dragEvent))
                if !isHovered { NSCursor.arrow.set() }

            case .leftMouseDown:
                // The previous release never arrived (it was delivered
                // to another app); end this drag and redispatch.
                dragging = false
                isHovered = isEnabled && mouseIsInside(eventMouseLocation(dragEvent))
                if !isHovered { NSCursor.arrow.set() }
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // A small centered grip pill marks the divider.
        let grip = NSRect(
            x: bounds.midX - 14,
            y: bounds.midY - 1.5,
            width: 28,
            height: 3)
        (isHovered ? NSColor.secondaryLabelColor : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

// MARK: - Column divider

/// The draggable divider between a docked column and the document
/// content: dragging it resizes the column. The separator line is
/// 1 pt; the view is wider so the line is an easy grab, and a grip
/// pill appears on hover.
@MainActor
final class ColumnDividerView: NSView {

    /// The divider's grab strip on the content side of the line.
    static let hitWidth: CGFloat = 8

    let side: DockSide
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    /// The drag loop's event tracking suspends the tracking machinery,
    /// so the mouse-exited event for a cursor that left mid-drag never
    /// arrives; the hover state re-derives from the ending event's own
    /// position (the live cursor may already be elsewhere — see
    /// eventMouseLocation).
    private func mouseIsInside(_ point: NSPoint) -> Bool {
        guard let window else { return false }
        let locationInWindow = window.convertPoint(fromScreen: point)
        return bounds.contains(convert(locationInWindow, from: nil))
    }

    init(side: DockSide) {
        self.side = side
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        preconditionFailure("ColumnDividerView is created in code only")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.resizeLeftRight.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    /// Manual drag loop: writes the column's width constraint; the
    /// container's constraint chain applies it.
    override func mouseDown(with event: NSEvent) {
        guard let container = superview as? DockingContainerView else { return }
        let startMouse = eventMouseLocation(event)
        let startWidth = container.columnWidth(for: side)

        var dragging = true
        while dragging {
            guard let dragEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch dragEvent.type {
            case .leftMouseDragged:
                let dx = eventMouseLocation(dragEvent).x - startMouse.x
                // Dragging toward the document content widens the
                // column; dragging back squeezes it.
                let desired = side == .left ? startWidth + dx : startWidth - dx
                container.setColumnWidth(desired, for: side)

            case .leftMouseUp:
                dragging = false
                // The exited event for leaving mid-drag was swallowed by
                // the tracking-mode loop; re-derive the hover state so
                // the divider returns to normal.
                isHovered = mouseIsInside(eventMouseLocation(dragEvent))
                if !isHovered { NSCursor.arrow.set() }

            case .leftMouseDown:
                dragging = false
                isHovered = mouseIsInside(eventMouseLocation(dragEvent))
                if !isHovered { NSCursor.arrow.set() }
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // The line sits on the column's edge: the view's leading edge
        // for a left column, its trailing edge for a right column.
        let lineX = side == .left ? 0 : bounds.width - 1
        (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
        NSRect(x: lineX, y: 0, width: 1, height: bounds.height).fill()
        if isHovered {
            // A vertical grip pill marks the divider as draggable.
            let grip = NSRect(
                x: bounds.midX - 1.5,
                y: bounds.midY - 14,
                width: 3,
                height: 28)
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

// MARK: - Docking container

/// A docked column: palettes pinned top-down with dividers between
/// them and a bottom handle below the last. Flipped, so frames read
/// top-down.
@MainActor
final class PaletteColumnView: NSView {

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PaletteColumnView is created in code only")
    }
}

/// The document window's content while utilities are docked: panel
/// columns on the left and right of the original content view, with
/// draggable dividers between the columns and the content. The whole
/// layout is a constraint chain — no manual frames, no layout-pass
/// bookkeeping; membership changes rebuild a column's chain from
/// event contexts only.
@MainActor
final class DockingContainerView: NSView {

    let mainContentView: NSView
    private let leftColumn = PaletteColumnView()
    private let rightColumn = PaletteColumnView()
    private let leftDivider: ColumnDividerView
    private let rightDivider: ColumnDividerView
    private(set) var leftDocuments: [UtilityDocument] = []
    private(set) var rightDocuments: [UtilityDocument] = []

    private var leftWidthConstraint: NSLayoutConstraint!
    private var rightWidthConstraint: NSLayoutConstraint!
    /// The container's own structural pins (columns, content,
    /// dividers), stored so the controller can deactivate them when
    /// it discards the container (see deactivateConstraints).
    private var structuralPins: [NSLayoutConstraint] = []
    /// One column's palette pins and divider pins, rebuilt whenever
    /// that column's membership changes.
    private var leftChain: [NSLayoutConstraint] = []
    private var rightChain: [NSLayoutConstraint] = []
    private var leftDividers: [PaletteDividerView] = []
    private var rightDividers: [PaletteDividerView] = []
    /// The document content keeps at least this much room between the
    /// docked columns.
    private static let minimumMainWidth: CGFloat = 200

    init(mainContentView: NSView) {
        self.mainContentView = mainContentView
        leftDivider = ColumnDividerView(side: .left)
        rightDivider = ColumnDividerView(side: .right)
        super.init(frame: .zero)
        // As the window's content view, the container follows the
        // window's content rect; its constraint chain lays out the
        // columns and the document content within. TAMIC must stay
        // true here, or the window's frame would follow the content's
        // fitting size instead of the other way around.
        translatesAutoresizingMaskIntoConstraints = true

        [mainContentView, leftColumn, rightColumn, leftDivider, rightDivider].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        structuralPins = [
            // The columns hug the container's edges; their widths are
            // constraints that dockings and divider drags adjust.
            leftColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftColumn.topAnchor.constraint(equalTo: topAnchor),
            leftColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
            rightColumn.trailingAnchor.constraint(equalTo: trailingAnchor),
            rightColumn.topAnchor.constraint(equalTo: topAnchor),
            rightColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
            // The document content fills the space between the columns.
            mainContentView.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            mainContentView.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            mainContentView.topAnchor.constraint(equalTo: topAnchor),
            mainContentView.bottomAnchor.constraint(equalTo: bottomAnchor),
            // The column dividers sit on the content side of their
            // column's edge, like native split view dividers.
            leftDivider.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            leftDivider.topAnchor.constraint(equalTo: topAnchor),
            leftDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth),
            rightDivider.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            rightDivider.topAnchor.constraint(equalTo: topAnchor),
            rightDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            rightDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth),
        ]
        NSLayoutConstraint.activate(structuralPins)

        leftWidthConstraint = leftColumn.widthAnchor.constraint(equalToConstant: 0)
        rightWidthConstraint = rightColumn.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([leftWidthConstraint, rightWidthConstraint])

        updateColumnVisibility()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("DockingContainerView is created in code only")
    }

    var isEmpty: Bool { leftDocuments.isEmpty && rightDocuments.isEmpty }

    /// A window resize re-clamps the column width constants: they are
    /// required, and stale wide constants on a shrunken window would
    /// conflict — the window-collapse class. The palette heights are
    /// refitted for the same reason: a shorter window must pull the
    /// columns' bottoms back inside the viewport. Constants only, and
    /// resize contexts are event-driven. Empty sides are skipped —
    /// their zero width belongs to updateColumnVisibility, and a
    /// re-clamp would resurrect a hidden 120 pt column that steals
    /// the content's space.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            setColumnWidth(columnWidth(for: side), for: side)
            fitColumn(for: side, excluding: nil)
        }
    }

    /// Deactivates every constraint this container installed. The
    /// controller calls this before discarding the container: the
    /// layout engine keeps active constraints alive even when their
    /// views leave the hierarchy, and stale required pins binding the
    /// restored content view to the orphaned (zero-size) columns
    /// could force a zero-size solve of the host window — the same
    /// collapse class the adoption hygiene in insert guards against.
    func deactivateConstraints() {
        NSLayoutConstraint.deactivate(structuralPins + leftChain + rightChain)
        NSLayoutConstraint.deactivate([leftWidthConstraint, rightWidthConstraint])
    }

    // MARK: Membership

    func insert(_ document: UtilityDocument, inColumn side: DockSide, at index: Int) {
        remove(document)
        var documents = side == .left ? leftDocuments : rightDocuments
        documents.insert(document, at: min(max(index, 0), documents.count))
        switch side {
        case .left: leftDocuments = documents
        case .right: rightDocuments = documents
        }
        // Adoption hygiene: AppKit leaves translatesAutoresizingMask
        // (translatesAutoresizingMaskIntoConstraints) on after a panel
        // contentView assignment. If the palette entered the column
        // with it on, AppKit would synthesize
        // required autoresizing constraints against the column's
        // current (empty) frame — stale offsets that the engine can
        // only satisfy by collapsing the column, and with it the
        // host window. The palette is fully constraint-driven from
        // here on.
        document.panelView.translatesAutoresizingMaskIntoConstraints = false
        column(for: side).addSubview(document.panelView)
        // The column reaches its final width before the palette's
        // chain pins activate: a solve in between would catch the
        // palette pinned into a zero-width column.
        growColumn(for: side, toFit: document)
        rebuildChain(for: side)
        fitColumn(for: side, excluding: document)
        updateColumnVisibility()
    }

    func remove(_ document: UtilityDocument) {
        guard let side = membership(of: document) else { return }
        switch side {
        case .left: leftDocuments.removeAll { $0 === document }
        case .right: rightDocuments.removeAll { $0 === document }
        }
        document.panelView.removeFromSuperview()
        rebuildChain(for: side)
        updateColumnVisibility()
    }

    private func membership(of document: UtilityDocument) -> DockSide? {
        if leftDocuments.contains(where: { $0 === document }) { return .left }
        if rightDocuments.contains(where: { $0 === document }) { return .right }
        return nil
    }

    /// The stack index for a palette dropped at the given screen point:
    /// above the first docked palette whose vertical midline lies below
    /// the point (a drop in a palette's upper half inserts above it),
    /// and at the end once the point is below every midline.
    ///
    /// The midlines are read live — including while an insertion gap
    /// is open (see showInsertionGap). The open gap sits right above
    /// the pushed-down palette, so a cursor over the gap stays above
    /// that palette's live midline: the index, and with it the gap,
    /// are stable. Resting midlines would instead leapfrog the palette
    /// the cursor is actually hovering.
    func insertionIndex(at screenPoint: NSPoint, in side: DockSide) -> Int {
        for (index, document) in documents(for: side).enumerated() {
            if screenPoint.y > screenFrame(of: document.panelView).midY {
                return index
            }
        }
        return documents(for: side).count
    }

    // MARK: Insertion gap

    /// The live "make way" preview while a palette is dragged over a
    /// column: one chain pin — a palette's top pin, or the bottom
    /// handle's pin for the end slot — whose constant grows by the
    /// dragged palette's slot height, pushing that view and everything
    /// below it down. Constant arithmetic only, no structural change,
    /// written only from a drag's event context; the gap is closed
    /// before any dock, undock, or membership-affecting call runs.
    /// The layout may overflow the column's bottom while open — a
    /// transient preview, nothing demands a window-frame change.
    private var insertionGap: (pin: NSLayoutConstraint,
                               restingConstant: CGFloat,
                               index: Int,
                               side: DockSide,
                               height: CGFloat)?

    /// Opens (or moves) the insertion gap for a palette about to land
    /// at `index` in `side`'s column. The slot is sized to the palette
    /// plus its seam divider, so the drop lands flush. An empty column
    /// has nothing to push — its slot is the whole column.
    func showInsertionGap(at index: Int, in side: DockSide, gapHeight: CGFloat) {
        if let gap = insertionGap,
           gap.side == side, gap.index == index, abs(gap.height - gapHeight) < 0.5 {
            return
        }
        hideInsertionGap()
        guard let pin = insertionPin(at: index, in: side) else { return }
        insertionGap = (pin, pin.constant, index, side, gapHeight)
        pin.constant += gapHeight
    }

    /// Closes the open insertion gap, if any; the stack returns to its
    /// resting layout exactly.
    func hideInsertionGap() {
        guard let gap = insertionGap else { return }
        gap.pin.constant = gap.restingConstant
        insertionGap = nil
    }

    /// The pin whose constant opens the slot at `index`: the top pin of
    /// the palette that would sit below the dropped palette, or the
    /// bottom handle's pin for the end slot.
    private func insertionPin(at index: Int, in side: DockSide) -> NSLayoutConstraint? {
        let docs = documents(for: side)
        if index < docs.count {
            let panel = docs[index].panelView
            return chain(for: side).first {
                ($0.firstItem as? NSView) === panel && $0.firstAttribute == .top
            }
        }
        guard let handle = dividers(for: side).last else { return nil }
        return chain(for: side).first {
            ($0.firstItem as? NSView) === handle && $0.firstAttribute == .top
        }
    }

    private func screenFrame(of view: NSView) -> NSRect {
        guard let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    // MARK: Column widths

    func columnWidth(for side: DockSide) -> CGFloat {
        side == .left ? leftWidthConstraint.constant : rightWidthConstraint.constant
    }

    /// Divider drag: sets a column's width directly. A column is never
    /// squeezed below its widest palette's shaped width, so content
    /// never clips; the document content keeps at least a strip of its
    /// own when the window has room — and the column never demands
    /// more than the window holds.
    func setColumnWidth(_ width: CGFloat, for side: DockSide) {
        let documents = self.documents(for: side)
        let minimum = max(documents.map(\.currentWidth).max() ?? 0, 120)
        let otherWidth = columnWidth(for: side == .left ? .right : .left)
        let total = max(bounds.width - otherWidth, 0)
        let available = min(max(total - Self.minimumMainWidth, minimum), total)
        let clamped = min(max(width, minimum), available)
        widthConstraint(for: side).constant = clamped
    }

    // MARK: Layout chain

    /// Rebuilds one column's pins: palettes pinned top-down to each
    /// other, dividers centered on every boundary, and the bottom
    /// handle below the last palette. Views are created and destroyed
    /// here — from event contexts only (dock, undock), never from a
    /// layout pass.
    private func rebuildChain(for side: DockSide) {
        NSLayoutConstraint.deactivate(chain(for: side))
        setChain([], for: side)
        dividers(for: side).forEach { $0.removeFromSuperview() }
        setDividers([], for: side)

        let column = self.column(for: side)
        let documents = self.documents(for: side)
        var pins: [NSLayoutConstraint] = []
        var dividers: [PaletteDividerView] = []

        var previous: UtilityDocument?
        for document in documents {
            let panel = document.panelView
            if let previous {
                pins.append(panel.topAnchor.constraint(equalTo: previous.panelView.bottomAnchor))

                let divider = PaletteDividerView(above: previous, below: document)
                column.addSubview(divider)
                dividers.append(divider)
                pins.append(contentsOf: dividerPins(of: divider, below: previous.panelView, in: column))
            } else {
                pins.append(panel.topAnchor.constraint(equalTo: column.topAnchor))
            }
            pins.append(panel.leadingAnchor.constraint(equalTo: column.leadingAnchor))
            pins.append(panel.trailingAnchor.constraint(equalTo: column.trailingAnchor))
            previous = document
        }

        // The resize handle below the column's last palette.
        if let last = previous {
            let handle = PaletteDividerView(above: last, below: nil)
            column.addSubview(handle)
            dividers.append(handle)
            pins.append(contentsOf: dividerPins(of: handle, below: last.panelView, in: column))
        }

        NSLayoutConstraint.activate(pins)
        setChain(pins, for: side)
        setDividers(dividers, for: side)
    }

    /// A divider centered on the boundary below the given palette.
    private func dividerPins(of divider: PaletteDividerView, below palette: UtilityPanelView, in column: PaletteColumnView) -> [NSLayoutConstraint] {
        [
            divider.topAnchor.constraint(equalTo: palette.bottomAnchor, constant: -PaletteDividerView.dividerHeight / 2),
            divider.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: PaletteDividerView.dividerHeight),
        ]
    }

    /// Refits a column's palette heights after one of them changed
    /// (collapse, uncollapse, insertion) or the window resized: the
    /// palettes except the anchor give back height from the bottom up
    /// among themselves, each only down to its minimum, so the bottom
    /// handle stays inside the window's viewport — whichever palette
    /// grew, the ones below it run out first, then the ones above (the
    /// user's "all others give back"). A collapsed palette has nothing
    /// to give. When even the minimums overflow, the chain keeps its
    /// heights — the bottom stays past the viewport, the extreme case
    /// where nothing is left to give.
    func fitColumn(for side: DockSide, excluding anchor: UtilityDocument?) {
        let documents = self.documents(for: side)
        guard !documents.isEmpty else { return }
        // The budget the bottom handle's drag honors too: the
        // column's height less the handle's own extent.
        let budget = bounds.height - PaletteDividerView.dividerHeight
        var excess = documents.reduce(CGFloat(0)) { $0 + $1.panelView.heightConstant } - budget
        guard excess > 0 else { return }

        // Candidates: every palette except the anchor; a window
        // resize (nil anchor) asks all of them. An anchor that is not
        // a member of this column is a caller bug — a debug trap, not
        // a silent refit of palettes the change never touched.
        var excludedIndex: Int?
        if let anchor {
            guard let index = documents.firstIndex(where: { $0 === anchor }) else {
                assertionFailure("fitColumn anchor is not docked in this column")
                return
            }
            excludedIndex = index
        }
        for index in stride(from: documents.count - 1, through: 0, by: -1) {
            guard excess > 0 else { break }
            guard index != excludedIndex else { continue }
            let document = documents[index]
            let minimum = document.isCollapsed
                ? document.panelView.headerExtent
                : PaletteDividerView.minimumPaletteHeight
            let take = min(max(document.panelView.heightConstant - minimum, 0), excess)
            guard take > 0 else { continue }
            document.panelView.heightConstant -= take
            excess -= take
        }
    }

    /// The column a document is docked in, if any.
    func side(of document: UtilityDocument) -> DockSide? {
        membership(of: document)
    }

    /// The palette heights a seam drag starts from: the anchor's own
    /// and every palette below it, so the gesture can restore them
    /// live while the seam moves (see applySeamDrag).
    func seamDragStartHeights(above anchor: UtilityDocument) -> [UtilityDocument: CGFloat] {
        guard let side = membership(of: anchor),
              let index = documents(for: side).firstIndex(where: { $0 === anchor })
        else { return [:] }
        var heights: [UtilityDocument: CGFloat] = [anchor: anchor.panelView.heightConstant]
        for document in documents(for: side)[(index + 1)...] {
            heights[document] = document.panelView.heightConstant
        }
        return heights
    }

    /// Seam drag: the palette above the seam resizes; the palettes
    /// below ride along at their gesture-start sizes — moving toward
    /// the bottom, their sizes capped only when they hit the window's
    /// floor, capping bottom-up (the last palette first) and
    /// restoring live while the seam moves back. The growth clamps
    /// where even the below minimums could not fit, and never pulls
    /// the anchor below its gesture-start height: in a chain already
    /// past the floor the growth simply pins there. While the chain
    /// fits, the palettes above the seam are never asked to give —
    /// in the already-overflowing extreme the refit follows the
    /// all-others-give-back policy and takes what it can, from
    /// wherever it can.
    func applySeamDrag(above anchor: UtilityDocument, toHeight height: CGFloat, restoring startHeights: [UtilityDocument: CGFloat]) {
        guard let side = membership(of: anchor),
              let anchorIndex = documents(for: side).firstIndex(where: { $0 === anchor })
        else {
            assertionFailure("applySeamDrag anchor is not docked in this column")
            return
        }
        let minimum = PaletteDividerView.minimumPaletteHeight
        let budget = bounds.height - PaletteDividerView.dividerHeight
        let documents = self.documents(for: side)
        let below = documents[(anchorIndex + 1)...]
        let aboveExtent = documents[..<anchorIndex].reduce(CGFloat(0)) {
            $0 + $1.panelView.heightConstant
        }

        var belowMinimums: CGFloat = 0
        for document in below {
            belowMinimums += document.isCollapsed
                ? document.panelView.headerExtent
                : minimum
        }
        let maximum = max(budget - aboveExtent - belowMinimums, minimum)
        // The clamp is growth-only and anchored to the gesture's
        // start: in a chain already past the floor the cap can sit
        // below the anchor's start height, and the drag must not
        // snap the held palette down to it — growth pins at the
        // start height and the refit keeps absorbing what it can.
        let cap = max(maximum, startHeights[anchor] ?? anchor.panelView.heightConstant)
        anchor.panelView.heightConstant = min(max(height, minimum), cap)

        for document in below {
            document.panelView.heightConstant = startHeights[document] ?? document.panelView.heightConstant
        }
        fitColumn(for: side, excluding: anchor)
    }

    private func growColumn(for side: DockSide, toFit document: UtilityDocument) {
        let constraint = widthConstraint(for: side)
        let desired = max(constraint.constant, document.currentWidth)
        // Invariant 1: a column never demands more than the window
        // holds. An over-widened palette squeezes into the available
        // space instead of forcing an unsatisfiable solve — the
        // window-collapse class.
        let other = columnWidth(for: side == .left ? .right : .left)
        constraint.constant = min(desired, max(bounds.width - other, 0))
    }

    private func updateColumnVisibility() {
        let leftEmpty = leftDocuments.isEmpty
        let rightEmpty = rightDocuments.isEmpty
        leftColumn.isHidden = leftEmpty
        rightColumn.isHidden = rightEmpty
        leftDivider.isHidden = leftEmpty
        rightDivider.isHidden = rightEmpty
        // An emptied column takes no space; the content fills it.
        if leftEmpty { leftWidthConstraint.constant = 0 }
        if rightEmpty { rightWidthConstraint.constant = 0 }
    }

    // MARK: Accessors

    private func documents(for side: DockSide) -> [UtilityDocument] {
        side == .left ? leftDocuments : rightDocuments
    }

    private func column(for side: DockSide) -> PaletteColumnView {
        side == .left ? leftColumn : rightColumn
    }

    private func widthConstraint(for side: DockSide) -> NSLayoutConstraint {
        side == .left ? leftWidthConstraint : rightWidthConstraint
    }

    private func chain(for side: DockSide) -> [NSLayoutConstraint] {
        side == .left ? leftChain : rightChain
    }

    private func setChain(_ chain: [NSLayoutConstraint], for side: DockSide) {
        if side == .left { leftChain = chain } else { rightChain = chain }
    }

    private func dividers(for side: DockSide) -> [PaletteDividerView] {
        side == .left ? leftDividers : rightDividers
    }

    private func setDividers(_ dividers: [PaletteDividerView], for side: DockSide) {
        if side == .left { leftDividers = dividers } else { rightDividers = dividers }
    }
}
