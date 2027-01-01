//
//  UtilityDockingLayout.swift
//  MultiTabbed
//
//  The layout machinery of utility docking: the container that hosts
//  docked columns beside the document content, the columns and their
//  resize dividers, the landing-zone highlight, and the event helper
//  the manual drag loops share.
//
//  The layout is axis-parameterized (DockOrientation, next to DockSide in
//  UtilityDockingDocument.swift): a side's palettes chain along its
//  length axis and fill its thickness axis, and every budget reads
//  either the side view's own extent (event contexts) or constant
//  arithmetic over the container's fresh bounds (layout passes) —
//  never a stale subview frame. Columns are the vertical case; rows
//  (top/bottom sides) plug into the same descriptors.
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

// MARK: - Axis descriptors

/// The axis-driven pieces of the layout: the extents a budget reads,
/// the pins a chain builds, the attribute a stacking pin carries, and
/// the member constants the refit and the seam drags move. Each helper
/// picks per axis; the arithmetic around the picked values is the
/// same for columns and rows.
///
/// The one trapping rule: a side's orientation always matches its
/// axis (see DockSide.orientation), and a helper that dispatches on
/// that pairing traps on an impossible one rather than guessing
/// geometry nothing can exercise — the rule `insetThicknessPins`
/// enforces.
@MainActor
extension DockOrientation {

    /// The view's extent along the length axis: a column's height, a
    /// row's width. Every event-context length budget reads the side
    /// view's own extent through this (never the container's bounds —
    /// they coincide only while the side spans the container, and
    /// perpendicular bands break that).
    func length(of view: NSView) -> CGFloat {
        switch self {
        case .vertical: view.bounds.height
        case .horizontal: view.bounds.width
        }
    }

    /// The view's extent along the thickness axis: a column's width, a
    /// row's height. Thickness caps read the container's extent
    /// through this — never the side's own solved extent (clamping
    /// against your own extent is not idempotent: a second pass would
    /// clamp the clamp).
    func thickness(of view: NSView) -> CGFloat {
        switch self {
        case .vertical: view.bounds.width
        case .horizontal: view.bounds.height
        }
    }

    /// The chain pin stacking a palette directly after its
    /// predecessor along the length axis. The constant is the
    /// members' separation: 0 in the double style — they touch edge
    /// to edge, their own borders reading as the seam's line — or
    /// the divider spacing s in the single style, the seam's gap
    /// (the seam view fills it exactly).
    func chainPin(stacking view: NSView, after previous: NSView, spacing: CGFloat) -> NSLayoutConstraint {
        switch self {
        case .vertical: view.topAnchor.constraint(equalTo: previous.bottomAnchor, constant: spacing)
        case .horizontal: view.leadingAnchor.constraint(equalTo: previous.trailingAnchor, constant: spacing)
        }
    }

    /// The pin anchoring a side's first palette to the length axis's
    /// start edge — the column's top, a row's leading edge. The
    /// constant is the band-end padding: 0 in the double style, the
    /// divider spacing s in the single style (the first member sits
    /// s from the band's end).
    func firstPin(of view: NSView, in side: NSView, spacing: CGFloat) -> NSLayoutConstraint {
        switch self {
        case .vertical: view.topAnchor.constraint(equalTo: side.topAnchor, constant: spacing)
        case .horizontal: view.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: spacing)
        }
    }

    /// The pair of pins filling the side's thickness with a palette.
    func thicknessPins(of view: NSView, filling side: NSView) -> [NSLayoutConstraint] {
        switch self {
        case .vertical: [
            view.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: side.trailingAnchor),
        ]
        case .horizontal: [
            view.topAnchor.constraint(equalTo: side.topAnchor),
            view.bottomAnchor.constraint(equalTo: side.bottomAnchor),
        ]
        }
    }

    /// The single style's counterpart of `thicknessPins`: the member
    /// is inset across the band — s from the window's border (the
    /// outer padding) and w + s from the band's inner edge (the
    /// line's own w rows plus the inner padding) — so its thickness
    /// is T − w − 2s and the line's rows stay clear of the member's
    /// content. The member's own edge is the visible frame beside
    /// the line, and the band divider's strip lands on the member's
    /// inner edge exactly (adjacent, no overlap).
    func insetThicknessPins(of view: NSView, filling sideView: NSView, side: DockSide, spacing: CGFloat, lineWidth: CGFloat) -> [NSLayoutConstraint] {
        switch (self, side) {
        case (.vertical, .left):
            [
                view.leadingAnchor.constraint(equalTo: sideView.leadingAnchor, constant: spacing),
                view.trailingAnchor.constraint(equalTo: sideView.trailingAnchor, constant: -(lineWidth + spacing)),
            ]
        case (.vertical, .right):
            [
                view.leadingAnchor.constraint(equalTo: sideView.leadingAnchor, constant: lineWidth + spacing),
                view.trailingAnchor.constraint(equalTo: sideView.trailingAnchor, constant: -spacing),
            ]
        case (.horizontal, .top):
            [
                view.topAnchor.constraint(equalTo: sideView.topAnchor, constant: spacing),
                view.bottomAnchor.constraint(equalTo: sideView.bottomAnchor, constant: -(lineWidth + spacing)),
            ]
        case (.horizontal, .bottom):
            [
                view.topAnchor.constraint(equalTo: sideView.topAnchor, constant: lineWidth + spacing),
                view.bottomAnchor.constraint(equalTo: sideView.bottomAnchor, constant: -spacing),
            ]
        case (.vertical, .top), (.vertical, .bottom), (.horizontal, .left), (.horizontal, .right):
            // A side's orientation always matches its axis (see
            // DockSide.orientation): the four pairings above are the
            // reachable ones, and the rest trap rather than guess
            // geometry nothing can exercise (the descriptor's
            // convention for its unreachable arms).
            preconditionFailure("Orientation/side pairing is impossible")
        }
    }

    /// A divider's pins: centered on the boundary below the given
    /// palette along the length axis, spanning the side's thickness,
    /// with its own extent on the length axis.
    func dividerPins(of divider: PaletteDividerView, below palette: NSView, in side: NSView) -> [NSLayoutConstraint] {
        switch self {
        case .vertical: [
            divider.topAnchor.constraint(
                equalTo: palette.bottomAnchor, constant: -PaletteDividerView.dividerHeight / 2),
            divider.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: PaletteDividerView.dividerHeight),
        ]
        case .horizontal: [
            divider.leadingAnchor.constraint(
                equalTo: palette.trailingAnchor, constant: -PaletteDividerView.dividerHeight / 2),
            divider.topAnchor.constraint(equalTo: side.topAnchor),
            divider.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: PaletteDividerView.dividerHeight),
        ]
        }
    }

    /// The single style's seam pins: the strip fills the s-gap
    /// exactly — the extent s the chain pin leaves between the
    /// previous member's trailing edge and the next member's leading
    /// edge — and draws nothing (the gap itself is the grab; the
    /// drag semantics are the double style's unchanged). The
    /// trailing handle keeps `dividerPins` in either style: its
    /// straddle sits on the last member's end edge whatever the
    /// style.
    func gapSeamPins(of divider: PaletteDividerView, below palette: NSView, in side: NSView, spacing: CGFloat) -> [NSLayoutConstraint] {
        switch self {
        case .vertical: [
            divider.topAnchor.constraint(equalTo: palette.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: spacing),
        ]
        case .horizontal: [
            divider.leadingAnchor.constraint(equalTo: palette.trailingAnchor),
            divider.topAnchor.constraint(equalTo: side.topAnchor),
            divider.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: spacing),
        ]
        }
    }

    /// The attribute a chain's stacking pin carries — the matcher
    /// `DockingContainerView.insertionPin` uses to find a member's
    /// pin, or the trailing handle's, in the rebuilt chain.
    var lengthAttribute: NSLayoutConstraint.Attribute {
        switch self {
        case .vertical: .top
        case .horizontal: .leading
        }
    }

    /// Whether a drop point sits before a palette's length-axis
    /// midline: above it in a column (screen Y grows upward), before
    /// it in a row (screen X grows rightward). The midlines the
    /// caller reads are live.
    func dropPoint(_ point: NSPoint, precedesMidlineOf frame: NSRect) -> Bool {
        switch self {
        case .vertical: point.y > frame.midY
        case .horizontal: point.x < frame.midX
        }
    }

    /// A member's minimum along the length axis: the refit and the
    /// seam drags never squeeze a palette below it. In a column the
    /// vertical dimension scrolls, so the sliver floor applies; in a
    /// row the per-palette width minimum is the member's content
    /// width — there is no horizontal scroller, so content would clip
    /// below it. A collapsed palette's minimum is its header extent
    /// on either axis.
    func memberMinimum(of document: UtilityDocument) -> CGFloat {
        switch self {
        case .vertical:
            document.isCollapsed
                ? document.panelView.headerExtent
                : PaletteDividerView.minimumPaletteHeight
        case .horizontal:
            document.isCollapsed
                ? document.panelView.headerExtent
                : document.contentWidth
        }
    }

    /// The side's thickness floor: a column is never squeezed below
    /// its widest palette's shaped width, because width cannot scroll
    /// and content would clip. A row's shared height floors at the
    /// sliver height instead — the vertical dimension scrolls, so the
    /// column's no-clip justification does not transfer, and a row's
    /// height is shared, not per-palette (the plan's deliberate
    /// asymmetry).
    func thicknessMinimum(of documents: [UtilityDocument]) -> CGFloat {
        switch self {
        case .vertical: max(documents.map(\.currentWidth).max() ?? 0, 120)
        case .horizontal: PaletteDividerView.minimumPaletteHeight
        }
    }

    /// A member's live, owned length constant: the constraint the
    /// chain, the refit, and the seam drags read and write.
    func lengthConstant(of panel: UtilityPanelView) -> CGFloat {
        switch self {
        case .vertical: panel.heightConstant
        case .horizontal: panel.widthConstant
        }
    }

    /// Writes a member's length constant. In a row the length is the
    /// palette's WIDTH, and every width-shaping write — a seam drag,
    /// the trailing handle, the refit's give-backs — also syncs the
    /// document's `currentWidth`, so a palette seam-shaped in a row
    /// tears away at its shaped width (`tearAway`'s existing
    /// `max(contentWidth, currentWidth)` read) and a re-dock into a
    /// column grows toward the width the row shaped. A collapsed
    /// palette never receives the sync — its rail width (Phase D)
    /// must not contaminate the shaped width it carries.
    func setLengthConstant(_ value: CGFloat, of panel: UtilityPanelView) {
        switch self {
        case .vertical: panel.heightConstant = value
        case .horizontal:
            panel.widthConstant = value
            if let document = panel.document, !document.isCollapsed {
                document.currentWidth = value
            }
        }
    }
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
        // The badge is the drop region exactly — the winning side's
        // region as a full band along its edge: flush with the
        // window's edge and the content's boundaries along the edge,
        // with the region's depth perpendicular. No inset, no
        // rounding, so it aligns with a docked band edge to edge. The
        // content view is not flipped, so a top band sits at the top.
        let zoneRect: NSRect
        switch side {
        case .left:
            zoneRect = NSRect(x: 0, y: 0, width: landingWidth, height: bounds.height)
        case .right:
            zoneRect = NSRect(x: bounds.width - landingWidth, y: 0, width: landingWidth, height: bounds.height)
        case .top:
            zoneRect = NSRect(x: 0, y: bounds.height - landingWidth, width: bounds.width, height: landingWidth)
        case .bottom:
            zoneRect = NSRect(x: 0, y: 0, width: bounds.width, height: landingWidth)
        }

        let path = NSBezierPath(rect: zoneRect)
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
/// palette (at the end of a row's last member). Dragging a seam
/// resizes the palette above (before) it and moves the stack below
/// (after it) at their gesture-start sizes, capping them trailing-
/// first at the side's own extent; the trailing handle grows the last
/// palette into the empty space beyond it. A seam whose palette above
/// is collapsed is inert (a collapsed header cannot be resized); a
/// seam whose palette below is collapsed still drags, the collapsed
/// palette riding along at its header height.
///
/// The drag arithmetic is axis-dispatched: a column's seam reads the
/// vertical delta and draws a horizontal grip; a row's seam reads the
/// horizontal delta and draws a vertical grip — the member constants
/// and budgets come from the axis descriptor, so the arithmetic around
/// them is shared.
@MainActor
final class PaletteDividerView: NSView {

    /// The seam's own extent: the strip centered on the boundary
    /// between two stacked members, carrying the grip handle. The
    /// members touch edge to edge — their own borders read as the
    /// single line between them — and the chain's budgets reserve
    /// this extent past the last member for the trailing handle.
    static let dividerHeight: CGFloat = 7
    /// An expanded palette can be squeezed to a sliver, but no further.
    static let minimumPaletteHeight: CGFloat = 44

    let above: UtilityDocument
    let below: UtilityDocument?
    /// The side's stacking axis; set at creation by the chain rebuild.
    let axis: DockOrientation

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

    init(above: UtilityDocument, below: UtilityDocument?, axis: DockOrientation) {
        self.above = above
        self.below = below
        self.axis = axis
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
            (axis == .vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    /// Manual drag loop: writes the palettes' length constants through
    /// the axis descriptor; the side's constraint chain applies them.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let sideView = superview,
              let container = sideView.superview as? DockingContainerView
        else { return }

        let startMouse = eventMouseLocation(event)
        let startAboveLength = axis.lengthConstant(of: above.panelView)
        // The last palette's headroom: from the side's start edge to
        // the palette's start, in the side's flipped coordinates.
        let paletteStart = axis == .vertical
            ? above.panelView.frame.minY
            : above.panelView.frame.minX
        let sideExtent = axis.length(of: sideView)
        let minimum = axis.memberMinimum(of: above)
        // A seam drag moves the stack below the seam: their
        // gesture-start sizes ride along, restored live (see
        // DockingContainerView.applySeamDrag).
        var startBelowLengths: [UtilityDocument: CGFloat] = [:]
        if below != nil {
            startBelowLengths = container.seamDragStartHeights(above: above)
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
                // Screen coordinates grow upward; a side's flipped
                // coordinates grow down-column and down-row. Dragging
                // along the stacking axis away from the start grows
                // the palette before the divider.
                let mouse = eventMouseLocation(dragEvent)
                let delta = axis == .vertical
                    ? startMouse.y - mouse.y
                    : mouse.x - startMouse.x

                if below != nil {
                    // A seam: the palette before the divider resizes;
                    // the stack after it rides along at its sizes,
                    // capping trailing-first at the side's own extent.
                    container.applySeamDrag(
                        above: above,
                        toHeight: startAboveLength + delta,
                        restoring: startBelowLengths)
                } else {
                    // The trailing handle: the palette grows into the
                    // empty space beyond it, never past the side's
                    // extent — reserving the handle's own extent so it
                    // stays fully inside the side. The single style
                    // reserves the band's end padding s instead: the
                    // member's end edge stops at band.trailing − s,
                    // and the invisible handle's straddle rides it
                    // (the member's own edge line is the visual grab).
                    let trailingReserve = container.dividerStyle == .singleLine
                        ? container.dividerSpacing
                        : PaletteDividerView.dividerHeight
                    let maxLength = max(minimum, sideExtent - paletteStart - trailingReserve)
                    let newAbove = min(max(startAboveLength + delta, minimum), maxLength)
                    axis.setLengthConstant(newAbove, of: above.panelView)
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
        // A small centered grip pill marks the divider: horizontal in
        // a column, vertical in a row. The members touch edge to
        // edge — their own borders read as the single line between
        // them — so the pill is the only thing the strip draws, and
        // the container's handles knob turns it off without taking
        // the grab away (the strip itself stays). The single style
        // never draws it: the seam's gap and the members' own edges
        // are the grab there, and the handles knob is inert by
        // construction (nothing draws regardless of it).
        let container = superview?.superview as? DockingContainerView
        if container?.dividerStyle == .singleLine { return }
        guard container?.dividerHandlesVisible ?? true
        else { return }
        let grip = axis == .vertical
            ? NSRect(x: bounds.midX - 14, y: bounds.midY - 1.5, width: 28, height: 3)
            : NSRect(x: bounds.midX - 1.5, y: bounds.midY - 14, width: 3, height: 28)
        (isHovered ? NSColor.secondaryLabelColor : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

// MARK: - Side views

/// A docked side's palette band. Both the column and the row variant
/// mask their bounds twice — the plan's invariant 5: AppKit
/// hit-testing is not bounded by `clipsToBounds`, so the drawing clip
/// alone would still let an overflowing member's buttons click
/// through over a perpendicular band's content. The `hitTest` clamp
/// returns nil for points outside the view's own bounds before
/// descending; `clipsToBounds` clips the drawing. Transient gap
/// overflow and the accepted extreme clip at the side's own edge;
/// nothing draws or hit-tests over a perpendicular band. For columns
/// the drawing clip changes nothing visible (their overflow was
/// already outside the window); for rows both mechanisms matter.
/// A docked column: palettes pinned top-down with dividers between
/// them and a bottom handle below the last. Flipped, so frames read
/// top-down.
@MainActor
final class PaletteColumnView: NSView {

    override var isFlipped: Bool { true }
    override var clipsToBounds: Bool {
        get { true }
        set { }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PaletteColumnView is created in code only")
    }

    /// The masking clamp for events (see the section comment): a
    /// point outside the band's own frame (hitTest hands the point
    /// over in the superview's coordinates) belongs to whatever
    /// sibling the carving put there — never to an overflowing
    /// member of this column.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        return super.hitTest(point)
    }
}

/// A docked row: palettes pinned side by side with dividers between
/// them and a trailing handle after the last. Flipped, so frames read
/// left to right.
@MainActor
final class PaletteRowView: NSView {

    override var isFlipped: Bool { true }
    override var clipsToBounds: Bool {
        get { true }
        set { }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PaletteRowView is created in code only")
    }

    /// The masking clamp for events (see the section comment): a
    /// point outside the band's own frame (hitTest hands the point
    /// over in the superview's coordinates) belongs to whatever
    /// sibling the carving put there — never to an overflowing
    /// member of this row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        return super.hitTest(point)
    }
}

// MARK: - Row divider

/// The draggable divider between a docked row and the document
/// content (the row's counterpart of `ColumnDividerView`): dragging
/// it vertically resizes the row's height. A double rule straddles
/// the row's edge: the band-side hairline sits on the palettes' own
/// border row — the strip reaches 1 pt into the band, so the rule
/// reinforces the border instead of thickening it — with the
/// container's bore-color channel and the second hairline at
/// `1 + boreWidth` on the content side; the view is wide so the pair
/// is an easy grab, hover lights both hairlines, and no grip handle
/// is drawn. The container's divider style picks the rule the strip
/// draws: the single style's one hairline sits on the band's
/// inner-edge row instead (see draw); the drag and cursor machinery
/// is the style's shared constant.
@MainActor
final class RowDividerView: NSView {

    /// The divider's grab strip on the content side of the line —
    /// mode-independent: both styles keep the 8 pt over-reach past
    /// the band's inner edge.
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
        preconditionFailure("RowDividerView is created in code only")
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

    /// The crossing squares' cursor rule: both strips' tracking areas
    /// fire at a junction (both pairs light — deliberate), but only
    /// the hit-test owner may set the cursor, so the pointer shape
    /// always matches the drag a press would start.
    private func isCursorOwnerAtCurrentMouse() -> Bool {
        guard let window, let content = window.contentView else { return true }
        return content.hitTest(window.convertPoint(fromScreen: NSEvent.mouseLocation)) === self
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if isCursorOwnerAtCurrentMouse() {
            NSCursor.resizeUpDown.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    /// Manual drag loop: writes the row's height through the
    /// container's event-context entry, which also runs the
    /// perpendicular refit after the write.
    override func mouseDown(with event: NSEvent) {
        guard let container = superview as? DockingContainerView else { return }
        let startMouse = eventMouseLocation(event)
        let startHeight = container.sideThickness(for: side)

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
                let dy = eventMouseLocation(dragEvent).y - startMouse.y
                // Screen y grows upward: dragging the top row's
                // divider down (dy < 0) grows the row; dragging the
                // bottom row's divider up (dy > 0) grows it.
                let desired = side == .top ? startHeight - dy : startHeight + dy
                container.dragRowDivider(to: desired, for: side)

            case .leftMouseUp:
                dragging = false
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

    /// Whether the strip's given horizontal end anchors to a
    /// perpendicular band's edge (inset) rather than the container's
    /// own edge (flush) — read live from the solved frames, so the
    /// carving policy and the handover state need no mirror.
    private func isEndInset(leading: Bool) -> Bool {
        guard let container = superview else { return false }
        return leading
            ? frame.minX > container.bounds.minX + 0.5
            : frame.maxX < container.bounds.maxX - 0.5
    }

    override func draw(_ dirtyRect: NSRect) {
        let container = superview as? DockingContainerView
        // The single style's line: one hairline w rows tall on the
        // band's inner-edge rows — the strip's band-side reach covers
        // the inner padding and the line's own rows — running the
        // strip's full length. At an inset end the line stops
        // ADJACENT to the perpendicular band's full-length line,
        // which owns the crossing square alone — reaching into it
        // would stack the two separator fills and render a darker
        // blend; at a flush end it runs to the window's edge. No
        // bore, no second hairline, no stops; the strip itself is
        // the grab. A 0-width line is legal and draws nothing — pure
        // spacing, the grab unaffected.
        if container?.dividerStyle == .singleLine {
            // A top row's strip hangs below its band: the line sits
            // hitWidth up from the strip's content-side edge; a
            // bottom row's strip hangs above its band: the line sits
            // s up from the strip's band-side edge. This view is not
            // flipped, so y grows from the content side up.
            let spacing = container?.dividerSpacing ?? 8
            let lineWidth = container?.dividerLineWidth ?? 1
            let lineY = side == .top ? RowDividerView.hitWidth : spacing
            (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
            NSRect(x: 0, y: lineY, width: bounds.width, height: lineWidth).fill()
            return
        }
        // A double rule straddles the row's edge: the band-side
        // hairline sits ON the band — the strip reaches 1 pt into it,
        // landing exactly on the palettes' own border row, so the
        // rule reinforces the border instead of thickening it — with
        // the channel's fill and the second hairline at
        // `1 + boreWidth` on the content side. No grip handle; the
        // strip itself is the grab.
        let boreWidth = container?.dividerBoreWidth ?? 1
        let boreColor = container?.dividerBoreColor ?? .windowBackgroundColor
        // A top row's strip hangs below its band: the border row is
        // the strip's top edge; a bottom row's strip hangs above its
        // band: the border row is the strip's bottom edge. This view
        // is not flipped, so the top edge is `height - 1`.
        let lineY1 = side == .top ? bounds.height - 1 : 0
        let boreY = side == .top ? bounds.height - 1 - boreWidth : 1
        let lineY2 = side == .top ? bounds.height - 2 - boreWidth : 1 + boreWidth
        // Both hairlines stop at an inset end — a perpendicular
        // band's pair anchors the strip there: the second stops on
        // the perpendicular pair's second hairline, and the first
        // stops short of the perpendicular pipe's channel so no line
        // crosses it. The border row runs on regardless: the band's
        // own palettes draw their borders there, and the zero-spacing
        // band inset puts the end palette's border exactly on the
        // pair's outer hairline.
        let stop = 1 + boreWidth
        let x1min: CGFloat = isEndInset(leading: true) ? stop : 0
        let x1max: CGFloat = isEndInset(leading: false) ? bounds.width - stop : bounds.width
        (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
        NSRect(x: x1min, y: lineY1, width: x1max - x1min, height: 1).fill()
        // The channel's fill runs the strip's full width: at a
        // junction it is also the mouth through which the two
        // channels' bores connect — it covers the perpendicular
        // pair's second hairline at the bore's row, so the elbow
        // stays hollow.
        boreColor.setFill()
        NSRect(x: 0, y: boreY, width: bounds.width, height: boreWidth).fill()
        (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
        NSRect(x: x1min, y: lineY2, width: x1max - x1min, height: 1).fill()
    }
}

// MARK: - Column divider

/// The draggable divider between a docked column and the document
/// content: dragging it resizes the column. A double rule straddles
/// the column's edge: the band-side hairline sits on the palettes'
/// own border row — the strip reaches 1 pt into the band, so the
/// rule reinforces the border instead of thickening it — with the
/// container's bore-color channel and the second hairline at
/// `1 + boreWidth` on the content side; the view is wide so the pair
/// is an easy grab, hover lights both hairlines, and no grip handle
/// is drawn. The container's divider style picks the rule the strip
/// draws: the single style's one hairline sits on the band's
/// inner-edge column instead (see draw); the drag and cursor
/// machinery is the style's shared constant.
@MainActor
final class ColumnDividerView: NSView {

    /// The divider's grab strip on the content side of the line —
    /// mode-independent: both styles keep the 8 pt over-reach past
    /// the band's inner edge.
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

    /// The crossing squares' cursor rule, transposed: both pairs
    /// light at a junction, but only the hit-test owner sets the
    /// cursor.
    private func isCursorOwnerAtCurrentMouse() -> Bool {
        guard let window, let content = window.contentView else { return true }
        return content.hitTest(window.convertPoint(fromScreen: NSEvent.mouseLocation)) === self
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if isCursorOwnerAtCurrentMouse() {
            NSCursor.resizeLeftRight.set()
        }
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
        let startWidth = container.sideThickness(for: side)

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
                // column; dragging back squeezes it. The event-context
                // entry runs the perpendicular refit after the write.
                let desired = side == .left ? startWidth + dx : startWidth - dx
                container.dragColumnDivider(to: desired, for: side)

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

    /// Whether the strip's given vertical end anchors to a
    /// perpendicular band's edge (inset) rather than the container's
    /// own edge (flush) — the transpose of `RowDividerView`'s read.
    /// The view is not flipped, so the top end reads at `maxY`.
    private func isEndInset(top: Bool) -> Bool {
        guard let container = superview else { return false }
        return top
            ? frame.maxY < container.bounds.maxY - 0.5
            : frame.minY > container.bounds.minY + 0.5
    }

    override func draw(_ dirtyRect: NSRect) {
        let container = superview as? DockingContainerView
        // The single style's line — the transpose of the row
        // divider's: one hairline w columns wide on the band's
        // inner-edge columns, running the strip's full length — at an
        // inset end the line stops ADJACENT to the perpendicular
        // band's full-length line, which owns the crossing square
        // alone (reaching into it would stack the two separator
        // fills and render a darker blend); no bore and no stops;
        // the strip itself is the grab.
        if container?.dividerStyle == .singleLine {
            // A left column's strip hangs right of its band: the line
            // sits s in from the strip's band-side edge; a right
            // column's strip hangs left of its band: hitWidth in
            // from the strip's content-side edge. This view is not
            // flipped, so x grows from the band side rightward.
            let spacing = container?.dividerSpacing ?? 8
            let lineWidth = container?.dividerLineWidth ?? 1
            let lineX = side == .left ? spacing : ColumnDividerView.hitWidth
            (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
            NSRect(x: lineX, y: 0, width: lineWidth, height: bounds.height).fill()
            return
        }
        // A double rule straddles the column's edge: the band-side
        // hairline sits ON the band — the strip reaches 1 pt into it,
        // landing exactly on the palettes' own border row, so the
        // rule reinforces the border instead of thickening it — with
        // the channel's fill and the second hairline at
        // `1 + boreWidth` on the content side. The junction rule is
        // the transpose of the row divider's: the channel's fill is
        // the elbow's mouth, the second hairline stops on the
        // perpendicular pair's second hairline at an inset end. No
        // grip handle; the strip itself is the grab.
        let boreWidth = container?.dividerBoreWidth ?? 1
        let boreColor = container?.dividerBoreColor ?? .windowBackgroundColor
        // A left column's strip hangs right of its band: the border
        // row is the strip's leading edge; a right column's strip
        // hangs left of its band: the border row is the strip's
        // trailing edge.
        let lineX1 = side == .left ? 0 : bounds.width - 1
        let boreX = side == .left ? 1 : bounds.width - 1 - boreWidth
        let lineX2 = side == .left ? 1 + boreWidth : bounds.width - 2 - boreWidth
        // Both hairlines stop at an inset end — the transpose of the
        // row divider's junction rule: the second stops on the
        // perpendicular pair's second hairline, the first stays out
        // of the perpendicular pipe's channel, and the band's own
        // palettes' borders carry the border column through.
        let stop = 1 + boreWidth
        let y1min: CGFloat = isEndInset(top: false) ? stop : 0
        let y1max: CGFloat = isEndInset(top: true) ? bounds.height - stop : bounds.height
        (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
        NSRect(x: lineX1, y: y1min, width: 1, height: y1max - y1min).fill()
        boreColor.setFill()
        NSRect(x: boreX, y: 0, width: boreWidth, height: bounds.height).fill()
        (isHovered ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
        NSRect(x: lineX2, y: y1min, width: 1, height: y1max - y1min).fill()
    }
}

// MARK: - Divider style

/// The band dividers' look (D3b): the double style's rule pair with
/// the bore channel (D3a — the default), or the single style's one
/// hairline on the band's inner-edge row with the members inset by
/// the spacing. A runtime property like the carving order: the
/// controller hands it to every installed container, fresh
/// containers inherit it at install, and the container's relayout —
/// which preserves the docked members' thicknesses — runs on the
/// change.
enum DockingDividerStyle {
    /// The D3a design: a double rule straddling each band's inner
    /// edge — the band-side hairline on the members' own border row,
    /// the bore channel, the second hairline on the content side —
    /// with the members filling their band edge to edge.
    case doubleLine
    /// One hairline (the line width w, `dividerLineWidth`) on the
    /// band's inner-edge rows (inside the band, so the content's edge
    /// does not move), the members inset by the spacing s from the
    /// window's border, the line, and both band ends, and the seams
    /// filling the s-gaps between them (drawing nothing — the gaps
    /// themselves are the grab).
    case singleLine
}

// MARK: - Carving order

/// The carving policy (D2): which orientation's bands span the
/// container's full perpendicular extent, and which lives between
/// the other's inner edges — rows between the columns, or columns
/// between the rows. A runtime property: the restructure protocol
/// (D8) re-pins every installed container when it changes, and a
/// container created afterwards inherits the current policy.
enum DockingCarvingOrder {
    /// Columns hug the container's left and right edges and span its
    /// full height; rows hug its top and bottom and live between the
    /// columns' inner edges (Phase B's shape).
    case sidesFirst
    /// The transpose: rows hug the container's top and bottom and
    /// span its full width; columns hug its left and right and live
    /// between the rows' inner edges.
    case topBottomFirst
}

// MARK: - Docking container

/// The document window's content while utilities are docked: palette
/// columns on the left and right and palette rows on the top and
/// bottom of the original content view, with draggable dividers
/// between the bands and the content. The whole layout is a
/// constraint chain — no manual frames, no layout-pass bookkeeping;
/// membership changes rebuild a side's chain from event contexts
/// only.
///
/// The carving shape (D2, a runtime policy): under `.sidesFirst` the
/// columns hug the container's left and right edges and span its
/// full height, and the rows hug its top and bottom and live between
/// the columns' inner edges; under `.topBottomFirst` the transpose —
/// rows span the full width, columns live between the rows' inner
/// edges. The perpendicular bands' ends clear the carved bands'
/// divider grab strips while the adjacent carved side is non-empty —
/// each end flush with the container's edge while it is empty (the
/// end-variant pin store below). The content fills the space the
/// bands leave: between the columns' inner edges horizontally,
/// between the rows' inner edges vertically, under either policy.
/// With empty bands at zero extent this reduces to the two-sided
/// geometry exactly.
@MainActor
final class DockingContainerView: NSView {

    let mainContentView: NSView
    /// The carving policy this container's pins encode — set at init
    /// (the controller passes the current policy, the inheritance
    /// rule) and changed only through the restructure (see
    /// setCarvingOrder(_:)).
    private(set) var carvingOrder: DockingCarvingOrder
    private let leftColumn = PaletteColumnView()
    private let rightColumn = PaletteColumnView()
    private let topRow = PaletteRowView()
    private let bottomRow = PaletteRowView()
    private let leftDivider: ColumnDividerView
    private let rightDivider: ColumnDividerView
    private let topRowDivider: RowDividerView
    private let bottomRowDivider: RowDividerView
    private(set) var leftDocuments: [UtilityDocument] = []
    private(set) var rightDocuments: [UtilityDocument] = []
    private(set) var topDocuments: [UtilityDocument] = []
    private(set) var bottomDocuments: [UtilityDocument] = []

    /// The color of the channel between each band divider's pair of
    /// hairlines — the area between the lines that divide the docks
    /// from the main viewport. Default: the window background, so
    /// the channel reads as carved space; any color fills it as a
    /// visible accent. At a junction the channel's fill is also the
    /// mouth through which the two channels' bores connect (the pipe
    /// elbow).
    var dividerBoreColor: NSColor = .windowBackgroundColor {
        didSet { setNeedsDisplayOnDividers() }
    }
    /// The separation between each band divider's pair of hairlines.
    /// Default: 1 pt — the tight double rule. The pair's second
    /// hairline, the channel's fill, and the junction stops all
    /// derive from it. The container clamps it at 0 — a negative
    /// width would invert the channel fill and break the elbow
    /// arithmetic — matching the controller's own clamp.
    var dividerBoreWidth: CGFloat = 1 {
        didSet {
            // The clamp falls through to the redraw: the negative
            // input still lands the model and the screen on the same
            // 0-width pair (assigning within didSet does not re-fire
            // the observer, so the pass must do both itself).
            if dividerBoreWidth < 0 {
                dividerBoreWidth = 0
            }
            setNeedsDisplayOnDividers()
            updateBandEndInsets()
        }
    }
    private func setNeedsDisplayOnDividers() {
        [leftDivider, rightDivider, topRowDivider, bottomRowDivider].forEach {
            $0.needsDisplay = true
        }
    }

    /// The band dividers' style (D3b): the double style's rule pair
    /// with the bore channel, or the single style's one hairline on
    /// the band's inner-edge row with the members inset by the
    /// spacing. The default is the double style (D3a). The change
    /// preserves the docked members' thicknesses (see
/// applyDividerStyle);
    /// fresh containers inherit the controller's stored style at
    /// install.
    var dividerStyle: DockingDividerStyle = .doubleLine {
        didSet {
            guard dividerStyle != oldValue else { return }
            applyDividerStyle()
        }
    }
    /// The single style's spacing s: the distance from the window's
    /// border to the member's outer edge, from the member's inner
    /// edge to the line, and between two adjacent members (the
    /// chain pin's constant). Single style only — the double style's
    /// pins read nothing of it. The clamp mirrors the bore width's:
    /// a negative value lands on 0 and still relayouts (assigning
    /// within didSet does not re-fire the observer, so the pass does
    /// both itself).
    var dividerSpacing: CGFloat = 8 {
        didSet {
            guard dividerSpacing != oldValue else { return }
            if dividerSpacing < 0 {
                dividerSpacing = 0
            }
            if dividerStyle == .singleLine {
                relayoutDividers()
            }
        }
    }
    /// The single style's line width w: the extent the hairline
    /// occupies on the band's inner-edge rows. Single style only —
    /// in the double style the knob is inert (the pair's hairlines
    /// stay 1 pt). The clamp mirrors the spacing's; a 0-width line
    /// is legal — no visible line, pure spacing, the strip's grab
    /// still works.
    var dividerLineWidth: CGFloat = 1 {
        didSet {
            guard dividerLineWidth != oldValue else { return }
            if dividerLineWidth < 0 {
                dividerLineWidth = 0
            }
            if dividerStyle == .singleLine {
                relayoutDividers()
            }
        }
    }

    /// The single style's thickness overhead: the line's own w rows
    /// plus both paddings (w + 2s). A band must carry it beyond its
    /// members' own extent for the members to keep their sizes; the
    /// double style adds nothing (its members fill the band edge to
    /// edge). Every thickness floor and dock growth shifts by it.
    private var styleThicknessOverhead: CGFloat {
        dividerStyle == .singleLine ? dividerLineWidth + 2 * dividerSpacing : 0
    }

    /// The chain's member separation: 0 in the double style (edge to
    /// edge), the divider spacing s in the single style — the seams'
    /// gaps and both band-end paddings.
    private var memberSpacing: CGFloat {
        dividerStyle == .singleLine ? dividerSpacing : 0
    }

    /// The length the side's member budgets reserve beyond the
    /// members themselves: the double style's trailing-handle extent
    /// past the last member, or the single style's two band-end
    /// paddings plus the (n − 1) seams' gaps — the members sit inside
    /// [band.leading + s, band.trailing − s], separated by s.
    private func memberBudgetReserve(for side: DockSide) -> CGFloat {
        if dividerStyle == .singleLine {
            let gaps = CGFloat(max(documents(for: side).count - 1, 0))
            return 2 * dividerSpacing + gaps * dividerSpacing
        }
        return PaletteDividerView.dividerHeight
    }

    /// The band divider strips' band-side reach across their band's
    /// inner edge: the 1 pt that lands the double style's band-side
    /// hairline ON the members' own border row, or the single style's
    /// inner padding plus the line's own w rows (w + s) — the strip's
    /// band-side edge lands exactly on the member's inner edge
    /// (adjacent, no overlap), and the content-side grab stays
    /// hitWidth in either style.
    private var dividerBandReach: CGFloat {
        dividerStyle == .singleLine ? dividerLineWidth + dividerSpacing : 1
    }

    /// Whether the seams' and the trailing handle's grip pills draw.
    /// The strips remain — they are the grab — only the pill is
    /// optional (see PaletteDividerView.draw); the members' own
    /// borders keep the seam's line either way.
    var dividerHandlesVisible = true {
        didSet { setNeedsDisplayOnSeamDividers() }
    }
    private func setNeedsDisplayOnSeamDividers() {
        [leftDividers, rightDividers, topDividers, bottomDividers]
            .forEach { $0.forEach { $0.needsDisplay = true } }
    }

    /// The perpendicular bands' inset ends against the pairs' outer
    /// hairlines, with their signs — rebuilt with the structural
    /// pins, updated when the bore width moves the hairline.
    private var bandEndInsetPins: [(pin: NSLayoutConstraint, sign: CGFloat)] = []

    /// The bore width moves the pair's outer hairline, and the bands'
    /// zero-spacing ends follow it: the end palette's border lands on
    /// that hairline, so the inset is the pair's visual extent. The
    /// inactive variants' constants update too — a later flip reads
    /// the current extent. The single style's band ends sit at the
    /// perpendicular band's inner edge (constant 0) — there is no
    /// bore to move; the bore width is a double-style knob.
    private func updateBandEndInsets() {
        let inset = dividerStyle == .singleLine ? 0 : dividerBoreWidth
        for entry in bandEndInsetPins {
            entry.pin.constant = entry.sign * inset
        }
        if !bandEndInsetPins.isEmpty {
            needsLayout = true
        }
    }

    /// The style change's relayout (D3b): the docked members'
    /// thicknesses are preserved — every side with members shifts
    /// its thickness by the single style's overhead, + (w + 2s)
    /// going double → single and − (w + 2s) coming back (w the
    /// current line width; the band grows by it), the write clamped
    /// and floored by setSideThickness at the new style's effective
    /// minimum (the palette minimum plus the single style's
    /// overhead; on a tight window the window-holds cap wins and the
    /// members squeeze — invariant 1 keeps the window frame out of
    /// it). The length budgets absorb the paddings and the (n−1)
    /// seam gaps, so a tight side refits shorter members — then the
    /// shared relayout rebuilds the geometry against the new
    /// arithmetic. Empty sides keep their zero (which belongs to
    /// updateSideVisibility).
    private func applyDividerStyle() {
        let singleOverhead = dividerLineWidth + 2 * dividerSpacing
        let shift = dividerStyle == .singleLine ? singleOverhead : -singleOverhead
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            setSideThickness(sideThickness(for: side) + shift, for: side)
        }
        relayoutDividers()
    }

    /// The divider knobs' relayout core — the style change's and the
    /// single style's spacing or line-width change's: the structural
    /// pins rebuild (the strips' extent and band-side straddle, the
    /// end-variant constants), every occupied side's chain rebuilds
    /// (the member pins carry the style's spacing, the thickness
    /// insets its line width), one forced pass gives the refit fresh
    /// frames, the refits bring the member lengths inside the new
    /// budgets, and the strips redraw. The spacing and line-width
    /// changes run it WITHOUT the thickness shift — they are
    /// spacing knobs, and the members' thicknesses ride their bands'
    /// fixed extents (changing by 2Δs and Δw; the style change's
    /// shift is the size-preserving exception).
    private func relayoutDividers() {
        rebuildStructuralPins()
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            rebuildChain(for: side)
        }
        layoutSubtreeIfNeeded()
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            fitColumn(for: side, excluding: nil)
        }
        setNeedsDisplayOnDividers()
        setNeedsDisplayOnSeamDividers()
    }

    private var leftWidthConstraint: NSLayoutConstraint!
    private var rightWidthConstraint: NSLayoutConstraint!
    private var topHeightConstraint: NSLayoutConstraint!
    private var bottomHeightConstraint: NSLayoutConstraint!
    /// The container's own structural pins (bands, content, dividers),
    /// stored so the controller can deactivate them when it discards
    /// the container (see deactivateConstraints).
    private var structuralPins: [NSLayoutConstraint] = []
    /// One side's palette pins and divider pins, rebuilt whenever that
    /// side's membership changes.
    private var leftChain: [NSLayoutConstraint] = []
    private var rightChain: [NSLayoutConstraint] = []
    private var topChain: [NSLayoutConstraint] = []
    private var bottomChain: [NSLayoutConstraint] = []
    private var leftDividers: [PaletteDividerView] = []
    private var rightDividers: [PaletteDividerView] = []
    private var topDividers: [PaletteDividerView] = []
    private var bottomDividers: [PaletteDividerView] = []
    /// The document content keeps at least this much room between the
    /// docked columns — horizontally.
    private static let minimumMainWidth: CGFloat = 200
    /// The document content keeps at least this much room between the
    /// docked rows — vertically (the plan's constant).
    private static let minimumMainHeight: CGFloat = 120
    /// A member-filled column stays viable above this width — the
    /// same 120 a column's thickness never squeezes below of its own
    /// accord (see thicknessMinimum); at or under it the member's
    /// own required pins conflict. The pair rebalance floors the
    /// opposite column's give-back here.
    private static let minimumColumnFloor: CGFloat = 120

    /// One end's flush/inset pin pair — exactly one variant active
    /// ever. Two active variants would pin one edge to two different
    /// anchors, a required conflict the window-frame-demand class
    /// forbids; every flip is deactivate-first. A class so the store
    /// holds references and flips them in place.
    private final class EndVariantPair {
        let flush: NSLayoutConstraint
        let inset: NSLayoutConstraint
        private(set) var isInsetActive: Bool

        init(flush: NSLayoutConstraint, inset: NSLayoutConstraint, startsInset: Bool) {
            self.flush = flush
            self.inset = inset
            self.isInsetActive = startsInset
            NSLayoutConstraint.activate([startsInset ? inset : flush])
        }

        func setInset(_ inset: Bool) {
            guard isInsetActive != inset else { return }
            // Deactivate-first: no solve ever sees both variants on
            // one edge.
            NSLayoutConstraint.deactivate([inset ? flush : self.inset])
            NSLayoutConstraint.activate([inset ? self.inset : flush])
            isInsetActive = inset
        }
    }

    /// The end-variant pin store: the flush/inset pairs whose state
    /// each carved side's membership drives — under `.sidesFirst`
    /// the rows' and row dividers' leading/trailing ends against the
    /// column dividers' full-height grab strips, under
    /// `.topBottomFirst` the columns' and column dividers' top/bottom
    /// ends against the row dividers' full-width strips. One
    /// four-pair set per carved side, built with the structural pins
    /// (the store's contents are policy-assigned; a restructure
    /// replaces it together with them) and named so the disposal
    /// enumeration cannot miss it — whichever variant is active
    /// binds the orphaned bands' ends after the views leave the
    /// hierarchy.
    private var endVariants: [DockSide: [EndVariantPair]] = [:]

    init(mainContentView: NSView, carvingOrder: DockingCarvingOrder) {
        self.mainContentView = mainContentView
        self.carvingOrder = carvingOrder
        leftDivider = ColumnDividerView(side: .left)
        rightDivider = ColumnDividerView(side: .right)
        topRowDivider = RowDividerView(side: .top)
        bottomRowDivider = RowDividerView(side: .bottom)
        super.init(frame: .zero)
        // As the window's content view, the container follows the
        // window's content rect; its constraint chain lays out the
        // bands and the document content within. TAMIC must stay
        // true here, or the window's frame would follow the content's
        // fitting size instead of the other way around.
        translatesAutoresizingMaskIntoConstraints = true

        // Subview order: the bands before the dividers, the dividers
        // last (drawn above and hit-tested first), so their grab
        // strips stay grabbable everywhere they cross a perpendicular
        // band. Among the dividers a fixed order, column dividers
        // then row dividers — the row divider strips reach the
        // perpendicular bands' edges so their double rules meet, and
        // that extension creates one crossing square per
        // junction; the row dividers, added last, own those squares
        // (hit-tested first) under both carving policies.
        [mainContentView, leftColumn, rightColumn, topRow, bottomRow,
         leftDivider, rightDivider, topRowDivider, bottomRowDivider].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        rebuildStructuralPins()

        leftWidthConstraint = leftColumn.widthAnchor.constraint(equalToConstant: 0)
        rightWidthConstraint = rightColumn.widthAnchor.constraint(equalToConstant: 0)
        topHeightConstraint = topRow.heightAnchor.constraint(equalToConstant: 0)
        bottomHeightConstraint = bottomRow.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            leftWidthConstraint, rightWidthConstraint, topHeightConstraint, bottomHeightConstraint,
        ])

        updateSideVisibility()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("DockingContainerView is created in code only")
    }

    var isEmpty: Bool {
        DockSide.allCases.allSatisfy { documents(for: $0).isEmpty }
    }

    /// Builds and activates this policy's structural pins and
    /// end-variant store (D2). Deactivate-first across both sets:
    /// every old pin — structural and whichever end variants are
    /// active — goes down before any new pin activates, so no solve
    /// ever sees two pins on one edge (the double-pin conflict
    /// invariant 2(a) forbids; the two sets swap edges that coincide
    /// when the policy flips). The end variants' starting state reads
    /// the carved sides' live membership, so a rebuild on a populated
    /// container lands on the same geometry the handover discipline
    /// keeps between rebuilds.
    private func rebuildStructuralPins() {
        NSLayoutConstraint.deactivate(structuralPins)
        NSLayoutConstraint.deactivate(allEndVariantPins())
        endVariants = [:]

        // The band's inset end puts the end palette's own border row
        // exactly on the pair's outer hairline — the zero-spacing
        // attachment, the border reinforcing the line instead of
        // thickening it. The bore width moves that hairline (see
        // updateBandEndInsets). The single style has no bore: the
        // band's end sits at the perpendicular band's inner edge
        // exactly (constant 0) — the line is inside the band.
        let bandInset = dividerStyle == .singleLine ? 0 : dividerBoreWidth

        switch carvingOrder {
        case .sidesFirst:
            structuralPins = [
                // The columns hug the container's edges and span its
                // full height; their widths are constraints that
                // dockings and divider drags adjust.
                leftColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
                leftColumn.topAnchor.constraint(equalTo: topAnchor),
                leftColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
                rightColumn.trailingAnchor.constraint(equalTo: trailingAnchor),
                rightColumn.topAnchor.constraint(equalTo: topAnchor),
                rightColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
                // The rows hug the container's top and bottom; their
                // heights are constraints like the columns' widths.
                // Their leading/trailing ends live in the end-variant
                // store: flush with the container's edges while the
                // adjacent column is empty, inset by its column
                // divider's grab strip once one is docked.
                topRow.topAnchor.constraint(equalTo: topAnchor),
                bottomRow.bottomAnchor.constraint(equalTo: bottomAnchor),
                // The document content fills the space the bands
                // leave: between the columns' inner edges, and between
                // the rows' inner edges (empty rows take zero extent,
                // so this reduces to the container's own edges
                // exactly) — the same four pins under either policy.
                mainContentView.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
                mainContentView.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
                mainContentView.topAnchor.constraint(equalTo: topRow.bottomAnchor),
                mainContentView.bottomAnchor.constraint(equalTo: bottomRow.topAnchor),
                // The column dividers straddle their column's edge:
                // the grab on the content side, plus the band-side
                // reach into the band — 1 pt in the double style,
                // landing the band-side hairline on the palettes'
                // own border row; w + s in the single style, covering
                // the inner padding and the line's own w rows (the
                // strip's band-side edge lands on the member's inner
                // edge). Full container height, so the strips stay
                // grabbable where they cross a row.
                leftDivider.leadingAnchor.constraint(
                    equalTo: leftColumn.trailingAnchor, constant: -dividerBandReach),
                leftDivider.topAnchor.constraint(equalTo: topAnchor),
                leftDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
                leftDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth + dividerBandReach),
                rightDivider.trailingAnchor.constraint(
                    equalTo: rightColumn.leadingAnchor, constant: dividerBandReach),
                rightDivider.topAnchor.constraint(equalTo: topAnchor),
                rightDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
                rightDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth + dividerBandReach),
                // The row dividers straddle their row's inner edge the
                // same way — the grab on the content side, the band
                // side reach onto the palettes' border row or across
                // the single style's gap and line; their
                // leading/trailing ends live in the end-variant
                // store with the rows' own.
                topRowDivider.topAnchor.constraint(
                    equalTo: topRow.bottomAnchor, constant: -dividerBandReach),
                topRowDivider.heightAnchor.constraint(equalToConstant: RowDividerView.hitWidth + dividerBandReach),
                bottomRowDivider.bottomAnchor.constraint(
                    equalTo: bottomRow.topAnchor, constant: dividerBandReach),
                bottomRowDivider.heightAnchor.constraint(equalToConstant: RowDividerView.hitWidth + dividerBandReach),
            ]
            // Flush: the band's end reaches the container's edge
            // exactly — an empty column takes zero extent and hides
            // its divider, so there is no pair to attach to, and a
            // first row dock hugs the window's edge like a first
            // column dock does. Inset: the band's end sits at the
            // column pair's outer hairline — the end palette's own
            // border lands exactly on it (the zero-spacing
            // attachment), while the column's grab strip reaches over
            // the palette's edge invisibly; the row DIVIDER strips
            // reach the column's edge instead — their double rules
            // run into the column's pair, so every junction closes
            // as a double-ruled corner. The overlap creates one
            // crossing square per junction: the row divider strips,
            // added last, own it deterministically (the pinned
            // subview order below). The single style's strips keep
            // the same constant-0 inset ends, so the line a strip
            // draws starts exactly there — flush against the
            // perpendicular band's full-length line, which owns the
            // crossing square alone: reaching INTO the perpendicular
            // band would stack the two separator fills on it and
            // render the crossing square a darker blend (the
            // pixel-verified defect the adjacency rule replaces).
            endVariants[.left] = [
                EndVariantPair(
                    flush: topRow.leadingAnchor.constraint(equalTo: leadingAnchor),
                    inset: topRow.leadingAnchor.constraint(
                        equalTo: leftColumn.trailingAnchor, constant: bandInset),
                    startsInset: !leftDocuments.isEmpty),
                EndVariantPair(
                    flush: bottomRow.leadingAnchor.constraint(equalTo: leadingAnchor),
                    inset: bottomRow.leadingAnchor.constraint(
                        equalTo: leftColumn.trailingAnchor, constant: bandInset),
                    startsInset: !leftDocuments.isEmpty),
                EndVariantPair(
                    flush: topRowDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
                    inset: topRowDivider.leadingAnchor.constraint(
                        equalTo: leftColumn.trailingAnchor),
                    startsInset: !leftDocuments.isEmpty),
                EndVariantPair(
                    flush: bottomRowDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
                    inset: bottomRowDivider.leadingAnchor.constraint(
                        equalTo: leftColumn.trailingAnchor),
                    startsInset: !leftDocuments.isEmpty),
            ]
            endVariants[.right] = [
                EndVariantPair(
                    flush: topRow.trailingAnchor.constraint(equalTo: trailingAnchor),
                    inset: topRow.trailingAnchor.constraint(
                        equalTo: rightColumn.leadingAnchor, constant: -bandInset),
                    startsInset: !rightDocuments.isEmpty),
                EndVariantPair(
                    flush: bottomRow.trailingAnchor.constraint(equalTo: trailingAnchor),
                    inset: bottomRow.trailingAnchor.constraint(
                        equalTo: rightColumn.leadingAnchor, constant: -bandInset),
                    startsInset: !rightDocuments.isEmpty),
                EndVariantPair(
                    flush: topRowDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
                    inset: topRowDivider.trailingAnchor.constraint(
                        equalTo: rightColumn.leadingAnchor),
                    startsInset: !rightDocuments.isEmpty),
                EndVariantPair(
                    flush: bottomRowDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
                    inset: bottomRowDivider.trailingAnchor.constraint(
                        equalTo: rightColumn.leadingAnchor),
                    startsInset: !rightDocuments.isEmpty),
            ]

        case .topBottomFirst:
            // The transpose: the rows hug the container's top and
            // bottom and span its full width; the columns hug its left
            // and right and live between the rows' inner edges.
            structuralPins = [
                leftColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
                rightColumn.trailingAnchor.constraint(equalTo: trailingAnchor),
                topRow.topAnchor.constraint(equalTo: topAnchor),
                topRow.leadingAnchor.constraint(equalTo: leadingAnchor),
                topRow.trailingAnchor.constraint(equalTo: trailingAnchor),
                bottomRow.bottomAnchor.constraint(equalTo: bottomAnchor),
                bottomRow.leadingAnchor.constraint(equalTo: leadingAnchor),
                bottomRow.trailingAnchor.constraint(equalTo: trailingAnchor),
                // The content's four pins are the same under either
                // policy.
                mainContentView.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
                mainContentView.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
                mainContentView.topAnchor.constraint(equalTo: topRow.bottomAnchor),
                mainContentView.bottomAnchor.constraint(equalTo: bottomRow.topAnchor),
                // The column dividers straddle their column's edge —
                // the transpose of the row dividers under
                // `.sidesFirst`; their top/bottom ends live in the
                // end-variant store, like the rows' ends under
                // `.sidesFirst`.
                leftDivider.leadingAnchor.constraint(
                    equalTo: leftColumn.trailingAnchor, constant: -dividerBandReach),
                leftDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth + dividerBandReach),
                rightDivider.trailingAnchor.constraint(
                    equalTo: rightColumn.leadingAnchor, constant: dividerBandReach),
                rightDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth + dividerBandReach),
                // The row dividers straddle their row's inner edge the
                // same way and span the container's full width — the
                // transpose of the column dividers' full height under
                // `.sidesFirst`.
                topRowDivider.topAnchor.constraint(
                    equalTo: topRow.bottomAnchor, constant: -dividerBandReach),
                topRowDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
                topRowDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
                topRowDivider.heightAnchor.constraint(equalToConstant: RowDividerView.hitWidth + dividerBandReach),
                bottomRowDivider.bottomAnchor.constraint(
                    equalTo: bottomRow.topAnchor, constant: dividerBandReach),
                bottomRowDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
                bottomRowDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
                bottomRowDivider.heightAnchor.constraint(equalToConstant: RowDividerView.hitWidth + dividerBandReach),
            ]
            // The columns' and column dividers' top/bottom ends carry
            // the variants against the row dividers' full-width
            // strips — the transpose of the `.sidesFirst` store. An
            // empty row takes zero extent and hides its divider, so a
            // non-empty perpendicular band reaches the container's
            // edge exactly. The column BANDS sit at the row pair's
            // outer hairline (the zero-spacing attachment); the
            // column DIVIDER strips reach the row's edge instead —
            // the transpose of the meeting rules: the double rules
            // close every junction, and the row divider strips (full
            // width here) own the crossing squares through the
            // pinned subview order. The single style's junction rule
            // is the transpose as well: the column strips stop at the
            // rows' inner edges, their lines flush against the rows'
            // full-width lines — the crossing squares stay the rows'
            // lines alone, single-weight.
            endVariants[.top] = [
                EndVariantPair(
                    flush: leftColumn.topAnchor.constraint(equalTo: topAnchor),
                    inset: leftColumn.topAnchor.constraint(
                        equalTo: topRow.bottomAnchor, constant: bandInset),
                    startsInset: !topDocuments.isEmpty),
                EndVariantPair(
                    flush: leftDivider.topAnchor.constraint(equalTo: topAnchor),
                    inset: leftDivider.topAnchor.constraint(
                        equalTo: topRow.bottomAnchor),
                    startsInset: !topDocuments.isEmpty),
                EndVariantPair(
                    flush: rightColumn.topAnchor.constraint(equalTo: topAnchor),
                    inset: rightColumn.topAnchor.constraint(
                        equalTo: topRow.bottomAnchor, constant: bandInset),
                    startsInset: !topDocuments.isEmpty),
                EndVariantPair(
                    flush: rightDivider.topAnchor.constraint(equalTo: topAnchor),
                    inset: rightDivider.topAnchor.constraint(
                        equalTo: topRow.bottomAnchor),
                    startsInset: !topDocuments.isEmpty),
            ]
            endVariants[.bottom] = [
                EndVariantPair(
                    flush: leftColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
                    inset: leftColumn.bottomAnchor.constraint(
                        equalTo: bottomRow.topAnchor, constant: -bandInset),
                    startsInset: !bottomDocuments.isEmpty),
                EndVariantPair(
                    flush: leftDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
                    inset: leftDivider.bottomAnchor.constraint(
                        equalTo: bottomRow.topAnchor),
                    startsInset: !bottomDocuments.isEmpty),
                EndVariantPair(
                    flush: rightColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
                    inset: rightColumn.bottomAnchor.constraint(
                        equalTo: bottomRow.topAnchor, constant: -bandInset),
                    startsInset: !bottomDocuments.isEmpty),
                EndVariantPair(
                    flush: rightDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
                    inset: rightDivider.bottomAnchor.constraint(
                        equalTo: bottomRow.topAnchor),
                    startsInset: !bottomDocuments.isEmpty),
            ]
        }
        // The band-end inset pins anchor the bands' own edges — the
        // zero-spacing attachment the bore width moves (the
        // divider strips' end pairs meet the perpendicular pair
        // flush at constant 0 and must never be rewritten). The
        // stores' orders differ by policy — bands-first under
        // `.sidesFirst`, band/strip interleaved under
        // `.topBottomFirst` — so the band pins are selected by
        // identity, never by position.
        bandEndInsetPins = []
        for (side, pairs) in endVariants {
            let sign: CGFloat = side == .right || side == .bottom ? -1 : 1
            let bandViews: [NSView] = [topRow, bottomRow, leftColumn, rightColumn]
            for pair in pairs
            where (pair.inset.firstItem as? NSView).map(bandViews.contains) == true {
                bandEndInsetPins.append((pin: pair.inset, sign: sign))
            }
        }
        NSLayoutConstraint.activate(structuralPins)
    }

    /// A window resize re-clamps the sides' thickness constants: they
    /// are required, and stale wide constants on a shrunken window
    /// would conflict — the window-collapse class. The members'
    /// lengths are refitted for the same reason: a shorter side must
    /// pull its trailing handle back inside the viewport. Empty sides
    /// are skipped — their zero thickness belongs to
    /// updateSideVisibility, and a re-clamp would resurrect a hidden
    /// band that steals the content's space.
    ///
    /// Two sweeps, every thickness re-clamp before every length refit:
    /// a side's derived length budget consumes the perpendicular
    /// bands' thickness constants, which this same pass re-clamps, so
    /// the write order matters. And inside a layout pass no subview
    /// frame is fresh — the container's own bounds are the one valid
    /// extent — so the refit's budget is the constant arithmetic of
    /// constantDerivedSideLength, never a solved side extent.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            setSideThickness(sideThickness(for: side), for: side)
        }
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            fitColumn(for: side, excluding: nil,
                      budget: constantDerivedSideLength(for: side) - memberBudgetReserve(for: side))
        }
    }

    /// The side's length extent as constant arithmetic — the only
    /// budget source valid inside a layout pass, where every subview
    /// frame is stale and the container's own bounds are the one fresh
    /// extent: the container's extent along the side's length axis,
    /// minus the thickness constants of the perpendicular bands the
    /// carving places beside it, minus the pair's visual extent at
    /// each end whose adjacent perpendicular side is non-empty (a
    /// hidden divider draws nothing; its end stays flush).
    ///
    /// The carving policy decides which sides read the container's
    /// extent exactly: the carved orientation's bands span the
    /// container's full perpendicular extent, so their length budget
    /// is it; the other orientation's bands are carved between them —
    /// a row between the columns under `.sidesFirst`, a column
    /// between the rows under `.topBottomFirst` — so their extent is
    /// the container's own less each non-empty carved neighbor's
    /// thickness constant and the zero-spacing band inset the
    /// neighbor's pair sets.
    private func constantDerivedSideLength(for side: DockSide) -> CGFloat {
        let containerExtent = side.orientation.length(of: self)
        guard side.orientation != carvedOrientation() else { return containerExtent }
        var length = containerExtent
        for neighbor in DockSide.allCases
        where neighbor.orientation != side.orientation && !documents(for: neighbor).isEmpty {
            // The double style's zero-spacing attachment adds the
            // bore width past the neighbor's thickness; the single
            // style's end inset is constant 0 — the line is inside
            // the band, no term beyond the edge.
            length -= sideThickness(for: neighbor)
                + (dividerStyle == .singleLine ? 0 : dividerBoreWidth)
        }
        return length
    }

    #if DEBUG
    /// The resize path's acceptance check: the constant-derived length
    /// budget beside the side view's solved extent — the source the
    /// event-context budgets read. They must match: the constant
    /// arithmetic and the structural pins must hand the side view the
    /// same extent. The self-test logs this after each resize phase.
    func resizePathEqualityDescription() -> String {
        DockSide.allCases
            .filter { !documents(for: $0).isEmpty }
            .map { side in
                let derived = constantDerivedSideLength(for: side)
                let solved = side.orientation.length(of: sideView(for: side))
                return "\(side):derived=\(derived) solved=\(solved) match=\(derived == solved)"
            }
            .joined(separator: " ")
    }

    /// The side's band divider strip's frame in the container's own
    /// coordinates — the self-test's PH25 asserts the single style's
    /// junction adjacency (the strip stops at the perpendicular
    /// band's inner edge, its line landing flush against the
    /// perpendicular line) and PH26 reads the strip's extent.
    func debugDividerFrame(for side: DockSide) -> NSRect {
        sideDivider(for: side).frame
    }

    /// The side's band frame in the container's own coordinates — the
    /// self-test's PH14 asserts the first row dock hugs the window's
    /// edges exactly (no dead margins) and that the end-variant
    /// handover moves the band's ends.
    func debugSideFrame(for side: DockSide) -> NSRect {
        sideView(for: side).frame
    }
    #endif

    /// Deactivates every constraint this container installed. The
    /// controller calls this before discarding the container: the
    /// layout engine keeps active constraints alive even when their
    /// views leave the hierarchy, and stale required pins binding the
    /// restored content view to the orphaned (zero-size) bands could
    /// force a zero-size solve of the host window — the same
    /// collapse class the adoption hygiene in insert guards against.
    /// The end-variant store's pairs go down with the rest: whichever
    /// variant is active would otherwise bind the orphaned bands'
    /// ends to each other after the views left.
    func deactivateConstraints() {
        NSLayoutConstraint.deactivate(
            structuralPins + leftChain + rightChain + topChain + bottomChain)
        NSLayoutConstraint.deactivate([
            leftWidthConstraint, rightWidthConstraint, topHeightConstraint, bottomHeightConstraint,
        ])
        NSLayoutConstraint.deactivate(allEndVariantPins())
    }

    private func allEndVariantPins() -> [NSLayoutConstraint] {
        endVariants.values.flatMap { $0 }.flatMap { [$0.flush, $0.inset] }
    }

    // MARK: Membership

    func insert(_ document: UtilityDocument, in side: DockSide, at index: Int) {
        remove(document)
        var documents = self.documents(for: side)
        documents.insert(document, at: min(max(index, 0), documents.count))
        setDocuments(documents, for: side)
        // Adoption hygiene: AppKit leaves translatesAutoresizingMask
        // (translatesAutoresizingMaskIntoConstraints) on after a panel
        // contentView assignment. If the palette entered the side with
        // it on, AppKit would synthesize required autoresizing
        // constraints against the side's current (empty) frame — stale
        // offsets that the engine can only satisfy by collapsing the
        // side, and with it the host window. The palette is fully
        // constraint-driven from here on.
        document.panelView.translatesAutoresizingMaskIntoConstraints = false
        sideView(for: side).addSubview(document.panelView)
        // A carved side's membership change flips the perpendicular
        // bands' ends (flush/inset) BEFORE the thickness write below:
        // the write's forced layout pass and the perpendicular refit
        // must budget the post-handover extent.
        if drivesEndVariants(side) {
            handoverEndVariants(around: side)
        }
        // The side reaches its final thickness before the palette's
        // chain pins activate: a solve in between would catch the
        // palette pinned into a zero-thickness side.
        grow(for: side, toFit: document)
        rebuildChain(for: side)
        // The refit's budget reads the side view's own extent, and the
        // chain pins activated a moment ago have not been solved yet —
        // on a container whose first palette this is, the side's frame
        // is still zero, and a budget read now would squeeze the
        // palettes already docked (back-to-back docks, no runloop turn
        // between). Force one pass — the plan's discipline for any
        // refit that follows structural change — so the budget reads
        // the solved extent the event-context rule assumes.
        layoutSubtreeIfNeeded()
        fitColumn(for: side, excluding: document)
        // The thickness write above may have shortened the
        // perpendicular sides through the pins; their chains refit on
        // the forced pass's fresh frames (the plan's perpendicular
        // refit rule).
        refitPerpendicular(to: side)
        updateSideVisibility()
    }

    func remove(_ document: UtilityDocument) {
        guard let side = membership(of: document) else { return }
        setDocuments(documents(for: side).filter { $0 !== document }, for: side)
        document.panelView.removeFromSuperview()
        // The end-variant handover runs BEFORE the zeroing write inside
        // updateSideVisibility — the emptying remove's zeroing write
        // is itself a thickness write in the perpendicular refit's
        // trigger list.
        if drivesEndVariants(side) {
            handoverEndVariants(around: side)
        }
        rebuildChain(for: side)
        updateSideVisibility()
        // The zeroing write is a thickness write: forced pass, then
        // the perpendicular refit. The refit is a no-op by
        // construction (emptying a side only grows the perpendicular
        // extents, and the refit is shrink-only) — it stays in the
        // trigger list anyway so the rule is exhaustive and the no-op
        // outcome is forced-pass-protected rather than assumed.
        layoutSubtreeIfNeeded()
        refitPerpendicular(to: side)
    }

    /// Flips the end variants the given carved side's membership
    /// drives — the rows' (and row dividers') ends around a column
    /// under `.sidesFirst`, the columns' (and column dividers') around
    /// a row under `.topBottomFirst` — deactivate-first (exactly one
    /// variant active ever), and before the caller's thickness write,
    /// so the write's forced layout pass and the perpendicular refit
    /// budget the post-handover extent.
    private func handoverEndVariants(around side: DockSide) {
        let inset = !documents(for: side).isEmpty
        endVariants[side]?.forEach { $0.setInset(inset) }
    }

    /// Whether this side's membership drives the end-variant flips —
    /// the carved orientation's sides under the current policy
    /// (columns under `.sidesFirst`, rows under `.topBottomFirst`).
    private func drivesEndVariants(_ side: DockSide) -> Bool {
        side.orientation == carvedOrientation()
    }

    /// The orientation whose bands span the container's full
    /// perpendicular extent under the current policy — the columns'
    /// under `.sidesFirst`, the rows' under `.topBottomFirst`.
    private func carvedOrientation() -> DockOrientation {
        carvingOrder == .sidesFirst ? .vertical : .horizontal
    }

    /// The grab-strip width the carved orientation's own dividers
    /// claim on the content side — what the thickness clamps must
    /// reserve beside each carved band's own divider (the content
    /// side's grab is unchanged by the 1 pt band reach).
    private func carvedDividerHitWidth(_ axis: DockOrientation) -> CGFloat {
        axis == .vertical ? ColumnDividerView.hitWidth : RowDividerView.hitWidth
    }

    /// The member-viable thickness floor the pair rebalance never
    /// squeezes the opposite carved side below — the 120 a
    /// member-filled column stays viable above, the 44 pt sliver a
    /// member-filled row scrolls above (the deliberate asymmetry) —
    /// plus the single style's overhead: a member-filled band stays
    /// viable at the palette minimum plus it.
    private func carvedRebalanceFloor(_ axis: DockOrientation) -> CGFloat {
        (axis == .vertical ? Self.minimumColumnFloor : PaletteDividerView.minimumPaletteHeight)
            + styleThicknessOverhead
    }

    private func membership(of document: UtilityDocument) -> DockSide? {
        for side in DockSide.allCases
        where documents(for: side).contains(where: { $0 === document }) {
            return side
        }
        return nil
    }

    /// The stack index for a palette dropped at the given screen point:
    /// before the first docked palette whose length-axis midline lies
    /// beyond the point (a drop in a palette's start half inserts
    /// before it), and at the end once the point is past every
    /// midline.
    ///
    /// The midlines are read live — including while an insertion gap
    /// is open (see showInsertionGap). The open gap sits right before
    /// the pushed-down palette, so a cursor over the gap stays before
    /// that palette's live midline: the index, and with it the gap,
    /// are stable. Resting midlines would instead leapfrog the palette
    /// the cursor is actually hovering.
    func insertionIndex(at screenPoint: NSPoint, in side: DockSide) -> Int {
        let axis = side.orientation
        for (index, document) in documents(for: side).enumerated() {
            if axis.dropPoint(screenPoint, precedesMidlineOf: screenFrame(of: document.panelView)) {
                return index
            }
        }
        return documents(for: side).count
    }

    // MARK: Insertion gap

    /// The live "make way" preview while a palette is dragged over a
    /// side: one chain pin — a palette's start pin, or the trailing
    /// handle's pin for the end slot — whose constant grows by the
    /// dragged palette's slot length, pushing that view and everything
    /// after it down the stack. Constant arithmetic only, no
    /// structural change, written only from a drag's event context;
    /// the gap is closed before any dock, undock, or
    /// membership-affecting call runs. The layout may overflow the
    /// side's extent while open — a transient preview, nothing demands
    /// a window-frame change, and the side view's mask clips it.
    private var insertionGap: (pin: NSLayoutConstraint,
                               restingConstant: CGFloat,
                               index: Int,
                               side: DockSide,
                               height: CGFloat)?

    /// Opens (or moves) the insertion gap for a palette about to land
    /// at `index` in `side`'s stack. The slot is sized to the palette
    /// plus its seam divider, so the drop lands flush. An empty side
    /// has nothing to push — its slot is the whole side.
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

    /// The pin whose constant opens the slot at `index`: the start pin
    /// of the palette that would sit after the dropped palette, or the
    /// trailing handle's pin for the end slot.
    private func insertionPin(at index: Int, in side: DockSide) -> NSLayoutConstraint? {
        let docs = documents(for: side)
        let lengthAttribute = side.orientation.lengthAttribute
        if index < docs.count {
            let panel = docs[index].panelView
            return chain(for: side).first {
                ($0.firstItem as? NSView) === panel && $0.firstAttribute == lengthAttribute
            }
        }
        guard let handle = dividers(for: side).last else { return nil }
        return chain(for: side).first {
            ($0.firstItem as? NSView) === handle && $0.firstAttribute == lengthAttribute
        }
    }

    private func screenFrame(of view: NSView) -> NSRect {
        guard let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    // MARK: Carving order

    /// Applies a new carving policy to this container — the D8
    /// restructure. The controller closes the insertion gap first
    /// (an open gap against pre-restructure geometry is
    /// meaningless); here every old pin — structural and
    /// end-variant, deactivate-first across both sets — goes down
    /// before the new policy's activate, every occupied side's
    /// thickness re-clamps against the new carving's arithmetic
    /// (empty sides keep their zero, which belongs to
    /// updateSideVisibility), one forced layout pass gives the refit
    /// fresh frames, and every occupied chain refits. A fresh
    /// container instead receives the policy at init (the
    /// inheritance rule).
    func setCarvingOrder(_ order: DockingCarvingOrder) {
        guard order != carvingOrder else { return }
        carvingOrder = order
        rebuildStructuralPins()
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            setSideThickness(sideThickness(for: side), for: side)
        }
        layoutSubtreeIfNeeded()
        for side in DockSide.allCases where !documents(for: side).isEmpty {
            fitColumn(for: side, excluding: nil)
        }
    }

    // MARK: Side thickness

    /// The side's thickness constant: a column's width, a row's
    /// height. Zero while the side is empty (an empty band takes no
    /// extent). The controller reads it for drop regions; the resize
    /// path re-clamps through it.
    func sideThickness(for side: DockSide) -> CGFloat {
        thicknessConstraint(for: side).constant
    }

    /// Sets a side's thickness directly (re-clamps and divider drags).
    /// A column is never squeezed below its widest palette's shaped
    /// width, so content never clips; a row is never squeezed below
    /// the sliver height — the vertical dimension scrolls, so a row's
    /// floor is the row divider's, not a content width's. The document
    /// content keeps at least a strip of its own when the window has
    /// room (200 pt between columns, 120 pt between rows) — and the
    /// side never demands more than the window holds. When the widest
    /// palette's floor outgrows the capped space, the window-holds cap
    /// wins — the palette overflows masked. The floor itself stays at
    /// the palette's shaped width (only row members' length writes and
    /// the floating grips sync currentWidth; a column's writes never
    /// touch it), so the cap keeps winning at every later write — no
    /// ratchet. A carved side's cap also reserves the perpendicular
    /// bands' inset strips — the same reserve `grow` applies — or
    /// their required end pins would over-demand the container and the
    /// engine would grow the window to fit (invariant 1).
    func setSideThickness(_ thickness: CGFloat, for side: DockSide) {
        let axis = side.orientation
        let documents = self.documents(for: side)
        // The single style's floor carries the band's overhead beyond
        // the palette minimum (the line's row plus both paddings), so
        // the member never squeezes below its own minimum.
        let minimum = axis.thicknessMinimum(of: documents) + styleThicknessOverhead
        let opposite = DockSide.opposite(of: side)
        let otherThickness = sideThickness(for: opposite)
        let mainMinimum = axis == .vertical ? Self.minimumMainWidth : Self.minimumMainHeight
        let total = max(axis.thickness(of: self) - otherThickness, 0)
        let reservedStrips = axis == carvedOrientation()
            ? carvedDividerHitWidth(axis) * (self.documents(for: opposite).isEmpty ? 1 : 2)
            : 0
        let available = min(max(total - mainMinimum, minimum), max(total - reservedStrips, 0))
        let clamped = min(max(thickness, minimum), available)
        thicknessConstraint(for: side).constant = clamped
    }

    /// Event-context thickness write from a column divider drag: the
    /// write, a forced layout pass, then the perpendicular refit — the
    /// plan's rule. A column's growth hands its extent to the rows
    /// through the pins; their chains give width back before the next
    /// event, so trailing palettes and handles stay reachable. The
    /// resize path is exempt (its two sweeps supply the refit with
    /// constant-derived budgets) and calls setSideThickness directly.
    func dragColumnDivider(to width: CGFloat, for side: DockSide) {
        setSideThickness(width, for: side)
        layoutSubtreeIfNeeded()
        refitPerpendicular(to: side)
    }

    /// Event-context thickness write from a row divider drag: the
    /// write, a forced pass, then the perpendicular refit — the row's
    /// counterpart of dragColumnDivider(to:for:).
    func dragRowDivider(to height: CGFloat, for side: DockSide) {
        setSideThickness(height, for: side)
        layoutSubtreeIfNeeded()
        refitPerpendicular(to: side)
    }

    /// Refits the perpendicular sides' chains after a thickness write
    /// on this side — trailing-first give-back, budgets from the
    /// forced pass's fresh frames (the event-context rule). Under the
    /// sides-first carving only the columns' writes can shrink the
    /// rows; a row's write against the container-tall columns is a
    /// no-op by construction and still runs, so the rule stays
    /// exhaustive.
    private func refitPerpendicular(to side: DockSide) {
        for other in DockSide.allCases
        where other.orientation != side.orientation && !documents(for: other).isEmpty {
            fitColumn(for: other, excluding: nil)
        }
    }

    // MARK: Layout chain

    /// Rebuilds one side's pins: palettes chained along the side's
    /// length axis, dividers centered on every boundary, and the
    /// trailing handle after the last palette. Views are created and
    /// destroyed here — from event contexts only (dock, undock), never
    /// from a layout pass.
    private func rebuildChain(for side: DockSide) {
        NSLayoutConstraint.deactivate(chain(for: side))
        setChain([], for: side)
        dividers(for: side).forEach { $0.removeFromSuperview() }
        setDividers([], for: side)

        let axis = side.orientation
        let sideView = self.sideView(for: side)
        let documents = self.documents(for: side)
        // The member pins' constants are the style's spacing: 0 in
        // the double style (the edge-to-edge chain), the divider
        // spacing s in the single style (the band-end paddings and
        // the seams' gaps).
        let spacing = memberSpacing
        var pins: [NSLayoutConstraint] = []
        var dividers: [PaletteDividerView] = []

        var previous: UtilityDocument?
        for document in documents {
            let panel = document.panelView
            if let previous {
                pins.append(axis.chainPin(stacking: panel, after: previous.panelView, spacing: spacing))

                let divider = PaletteDividerView(above: previous, below: document, axis: axis)
                sideView.addSubview(divider)
                dividers.append(divider)
                // The single style's seam fills the gap exactly (and
                // draws nothing — the gap itself is the grab); the
                // double style keeps the centered straddle with its
                // pill.
                pins.append(contentsOf: dividerStyle == .singleLine
                    ? axis.gapSeamPins(of: divider, below: previous.panelView, in: sideView, spacing: spacing)
                    : axis.dividerPins(of: divider, below: previous.panelView, in: sideView))
            } else {
                pins.append(axis.firstPin(of: panel, in: sideView, spacing: spacing))
            }
            pins.append(contentsOf: dividerStyle == .singleLine
                ? axis.insetThicknessPins(of: panel, filling: sideView, side: side, spacing: spacing, lineWidth: dividerLineWidth)
                : axis.thicknessPins(of: panel, filling: sideView))
            previous = document
        }

        // The resize handle after the side's last palette. Its
        // straddle stays on the member's end edge in either style —
        // the single style draws nothing there (the member's own
        // edge line is the visual grab) and caps the grow at
        // band.trailing − s.
        if let last = previous {
            let handle = PaletteDividerView(above: last, below: nil, axis: axis)
            sideView.addSubview(handle)
            dividers.append(handle)
            pins.append(contentsOf: axis.dividerPins(of: handle, below: last.panelView, in: sideView))
        }

        NSLayoutConstraint.activate(pins)
        setChain(pins, for: side)
        setDividers(dividers, for: side)
    }

    /// Refits a side's member lengths after one of them changed
    /// (collapse, uncollapse, insertion) or the window resized: the
    /// members except the anchor give back length from the trailing
    /// end among themselves, each only down to its minimum, so the
    /// trailing handle stays inside the viewport — whichever member
    /// grew, the ones after it run out first, then the ones before it
    /// (the user's "all others give back"). A collapsed member has
    /// nothing to give. When even the minimums overflow, the chain
    /// keeps its lengths — the trailing end stays past the extent, the
    /// extreme case where nothing is left to give, clipped by the side
    /// view's mask.
    ///
    /// The budget comes from the caller's context. Event contexts —
    /// every caller of this entry — read the side view's own solved
    /// extent, the length source that stays correct once
    /// perpendicular bands can shorten a side; the resize path passes
    /// its constant-derived budget instead (see resizeSubviews),
    /// because inside a layout pass no subview frame is fresh.
    func fitColumn(for side: DockSide, excluding anchor: UtilityDocument?) {
        let budget = side.orientation.length(of: sideView(for: side)) - memberBudgetReserve(for: side)
        fitColumn(for: side, excluding: anchor, budget: budget)
    }

    private func fitColumn(for side: DockSide, excluding anchor: UtilityDocument?, budget: CGFloat) {
        let axis = side.orientation
        let documents = self.documents(for: side)
        guard !documents.isEmpty else { return }
        var excess = documents.reduce(CGFloat(0)) {
            $0 + axis.lengthConstant(of: $1.panelView)
        } - budget
        guard excess > 0 else { return }

        // Candidates: every member except the anchor; a window
        // resize (nil anchor) asks all of them. An anchor that is not
        // a member of this side is a caller bug — a debug trap, not
        // a silent refit of palettes the change never touched.
        var excludedIndex: Int?
        if let anchor {
            guard let index = documents.firstIndex(where: { $0 === anchor }) else {
                assertionFailure("fitColumn anchor is not docked in this side")
                return
            }
            excludedIndex = index
        }
        for index in stride(from: documents.count - 1, through: 0, by: -1) {
            guard excess > 0 else { break }
            guard index != excludedIndex else { continue }
            let document = documents[index]
            let minimum = axis.memberMinimum(of: document)
            let constant = axis.lengthConstant(of: document.panelView)
            let take = min(max(constant - minimum, 0), excess)
            guard take > 0 else { continue }
            axis.setLengthConstant(constant - take, of: document.panelView)
            excess -= take
        }
    }

    /// The side a document is docked on, if any.
    func side(of document: UtilityDocument) -> DockSide? {
        membership(of: document)
    }

    /// The member lengths a seam drag starts from: the anchor's own
    /// and every member after it, so the gesture can restore them
    /// live while the seam moves (see applySeamDrag).
    func seamDragStartHeights(above anchor: UtilityDocument) -> [UtilityDocument: CGFloat] {
        guard let side = membership(of: anchor),
              let index = documents(for: side).firstIndex(where: { $0 === anchor })
        else { return [:] }
        let axis = side.orientation
        var heights: [UtilityDocument: CGFloat] = [
            anchor: axis.lengthConstant(of: anchor.panelView)
        ]
        for document in documents(for: side)[(index + 1)...] {
            heights[document] = axis.lengthConstant(of: document.panelView)
        }
        return heights
    }

    /// Seam drag: the member before the seam resizes; the members
    /// after it ride along at their gesture-start sizes — moving
    /// toward the trailing end, their sizes capped only when they hit
    /// the side's own extent, capping trailing-first (the last member
    /// first) and restoring live while the seam moves back. The
    /// growth clamps where even the trailing minimums could not fit,
    /// and never pulls the anchor below its gesture-start size: in a
    /// chain already past the extent the growth simply pins there.
    /// While the chain fits, the members before the seam are never
    /// asked to give — in the already-overflowing extreme the refit
    /// follows the all-others-give-back policy and takes what it can,
    /// from wherever it can.
    func applySeamDrag(above anchor: UtilityDocument, toHeight height: CGFloat, restoring startHeights: [UtilityDocument: CGFloat]) {
        guard let side = membership(of: anchor),
              let anchorIndex = documents(for: side).firstIndex(where: { $0 === anchor })
        else {
            assertionFailure("applySeamDrag anchor is not docked in this side")
            return
        }
        let axis = side.orientation
        let minimum = axis.memberMinimum(of: anchor)
        // The budget the side's own extent sets, less the style's
        // member reserve — the trailing handle's extent past the last
        // member, or the single style's end paddings and seams' gaps.
        let budget = axis.length(of: sideView(for: side)) - memberBudgetReserve(for: side)
        let documents = self.documents(for: side)
        let trailing = documents[(anchorIndex + 1)...]
        let leadingExtent = documents[..<anchorIndex].reduce(CGFloat(0)) {
            $0 + axis.lengthConstant(of: $1.panelView)
        }

        var trailingMinimums: CGFloat = 0
        for document in trailing {
            trailingMinimums += axis.memberMinimum(of: document)
        }
        let maximum = max(budget - leadingExtent - trailingMinimums, minimum)
        // The clamp is growth-only and anchored to the gesture's
        // start: in a chain already past the floor the cap can sit
        // below the anchor's start size, and the drag must not
        // snap the held member down to it — growth pins at the
        // start size and the refit keeps absorbing what it can.
        let cap = max(maximum, startHeights[anchor] ?? axis.lengthConstant(of: anchor.panelView))
        axis.setLengthConstant(min(max(height, minimum), cap), of: anchor.panelView)

        for document in trailing {
            axis.setLengthConstant(
                startHeights[document] ?? axis.lengthConstant(of: document.panelView),
                of: document.panelView)
        }
        fitColumn(for: side, excluding: anchor)
    }

    /// The thickness write a dock runs: a column grows to the
    /// newcomer's shaped width; a row grows to the newcomer's carried
    /// floating height (the constant the dock path wrote before
    /// adoption — the floating height for a fresh dock, the shaped
    /// height a re-dock carries through the detach), never below what
    /// it already holds.
    private func grow(for side: DockSide, toFit document: UtilityDocument) {
        let axis = side.orientation
        let constraint = thicknessConstraint(for: side)
        let newcomerThickness = axis == .vertical
            ? document.currentWidth
            : document.panelView.heightConstant
        // The single style's band carries its overhead beyond the
        // member's own extent, so the dock preserves the palette's
        // size exactly; the double style adds nothing.
        let desired = max(constraint.constant, newcomerThickness + styleThicknessOverhead)
        // Invariant 1: a side never demands more than the window
        // holds. An over-sized palette squeezes into the available
        // space instead of forcing an unsatisfiable solve — the
        // window-collapse class. Under the current policy the
        // perpendicular bands' ends inset past this carved side's
        // grab strip — and past the opposite carved side's when it
        // holds members (the handover flips the variants before this
        // write) — so a carved side's cap reserves those strips: an
        // over-wide dock would otherwise demand a negative
        // perpendicular extent. The other orientation's bands hug the
        // container's edges flush, so their own caps need no
        // reserve.
        let opposite = DockSide.opposite(of: side)
        let other = sideThickness(for: opposite)
        let extent = axis.thickness(of: self)
        if axis == carvedOrientation(), !documents(for: opposite).isEmpty {
            // The pair rebalance: the opposite carved side may be
            // over-committed from its own dock against an empty near
            // side — capped then at the whole window less its strip,
            // which no second carved side can join. The newcomer
            // claims first (the newcomer's dock is the reason the
            // budget changed), the opposite gives back whatever the
            // window cannot hold for both, never below the floor a
            // member-filled side stays viable above (below it the
            // member's own required pins conflict — a zero-extent
            // band cannot hold a palette; the 44-vs-120 asymmetry
            // between the orientations is deliberate). The write
            // bypasses setSideThickness deliberately: this is the
            // one place the opposite's shaped-width floor must lose.
            let budget = max(extent - 2 * carvedDividerHitWidth(axis), 0)
            let claim = min(desired, max(budget - carvedRebalanceFloor(axis), 0))
            let oppositeCap = max(budget - claim, 0)
            if other > oppositeCap {
                thicknessConstraint(for: opposite).constant = oppositeCap
            }
            constraint.constant = claim
            return
        }
        let reservedStrips = axis == carvedOrientation()
            ? carvedDividerHitWidth(axis) * (documents(for: opposite).isEmpty ? 1 : 2)
            : 0
        constraint.constant = min(desired, max(extent - other - reservedStrips, 0))
    }

    private func updateSideVisibility() {
        for side in DockSide.allCases {
            let empty = documents(for: side).isEmpty
            sideView(for: side).isHidden = empty
            sideDivider(for: side).isHidden = empty
            // An emptied side takes no space; the content fills it.
            if empty { thicknessConstraint(for: side).constant = 0 }
        }
    }

    // MARK: Accessors

    /// Every docked palette, all four sides — the host-window teardown
    /// iterates them.
    var allDocuments: [UtilityDocument] {
        DockSide.allCases.flatMap { documents(for: $0) }
    }

    /// How many palettes are docked on the side — the status bar's
    /// summary reads it; the only per-side count that leaves the
    /// container.
    func dockedCount(for side: DockSide) -> Int {
        documents(for: side).count
    }

    private func documents(for side: DockSide) -> [UtilityDocument] {
        switch side {
        case .left: leftDocuments
        case .right: rightDocuments
        case .top: topDocuments
        case .bottom: bottomDocuments
        }
    }

    private func setDocuments(_ documents: [UtilityDocument], for side: DockSide) {
        switch side {
        case .left: leftDocuments = documents
        case .right: rightDocuments = documents
        case .top: topDocuments = documents
        case .bottom: bottomDocuments = documents
        }
    }

    private func sideView(for side: DockSide) -> NSView {
        switch side {
        case .left: leftColumn
        case .right: rightColumn
        case .top: topRow
        case .bottom: bottomRow
        }
    }

    private func sideDivider(for side: DockSide) -> NSView {
        switch side {
        case .left: leftDivider
        case .right: rightDivider
        case .top: topRowDivider
        case .bottom: bottomRowDivider
        }
    }

    private func thicknessConstraint(for side: DockSide) -> NSLayoutConstraint {
        switch side {
        case .left: leftWidthConstraint
        case .right: rightWidthConstraint
        case .top: topHeightConstraint
        case .bottom: bottomHeightConstraint
        }
    }

    private func chain(for side: DockSide) -> [NSLayoutConstraint] {
        switch side {
        case .left: leftChain
        case .right: rightChain
        case .top: topChain
        case .bottom: bottomChain
        }
    }

    private func setChain(_ chain: [NSLayoutConstraint], for side: DockSide) {
        switch side {
        case .left: leftChain = chain
        case .right: rightChain = chain
        case .top: topChain = chain
        case .bottom: bottomChain = chain
        }
    }

    private func dividers(for side: DockSide) -> [PaletteDividerView] {
        switch side {
        case .left: leftDividers
        case .right: rightDividers
        case .top: topDividers
        case .bottom: bottomDividers
        }
    }

    private func setDividers(_ dividers: [PaletteDividerView], for side: DockSide) {
        switch side {
        case .left: leftDividers = dividers
        case .right: rightDividers = dividers
        case .top: topDividers = dividers
        case .bottom: bottomDividers = dividers
        }
    }
}
