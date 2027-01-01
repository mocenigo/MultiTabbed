//
//  UtilityDockingDocument.swift
//  MultiTabbed
//
//  The model layer of utility docking: the utility kinds, the side a
//  utility docks on, and the document that owns one utility — its
//  floating panel window, its shared palette view, and its
//  dock/float/collapse state.
//
//  Copyright 2026 Roberto Avanzi. All rights reserved.
//  Distributed under the MIT License.
//

import AppKit

// MARK: - Dock side

/// The side of a document window a utility is docked on. The case
/// order is the corner-resolution tie order: left, right, top, bottom.
enum DockSide: Int, CaseIterable {
    case left, right, top, bottom

    /// The side's orientation: the axis its docked palettes stack
    /// along. Columns (left/right) stack top-down; rows (top/bottom)
    /// stack side by side. Every layout function reads its lengths
    /// and thicknesses through this descriptor (see
    /// `DockOrientation`) so both orientations share one arithmetic.
    var orientation: DockOrientation {
        switch self {
        case .left, .right: .vertical
        case .top, .bottom: .horizontal
        }
    }

    /// The side across the same axis — a thickness write on one side
    /// caps against its neighbor's extent. A switch on purpose: a
    /// "the other side" ternary silently misroutes once the top and
    /// bottom sides join the enum, while this lookup fails to compile
    /// until every case is answered.
    static func opposite(of side: DockSide) -> DockSide {
        switch side {
        case .left: .right
        case .right: .left
        case .top: .bottom
        case .bottom: .top
        }
    }

    /// The side's name for messages and launch-argument keys.
    var name: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .top: "Top"
        case .bottom: "Bottom"
        }
    }
}

/// The orientation of a docked side. A side's palettes chain along
/// its *length* axis — top-down in a column, leading-to-trailing in
/// a row — and fill its *thickness* axis, the side's own extent
/// across the window: a column's width, a row's height. The
/// descriptor's only business is picking the right anchors, extents,
/// and member constants for an axis; the stacking, refit, and clamp
/// arithmetic around them is axis-blind (the four-side plan's D1).
enum DockOrientation {
    case vertical
    case horizontal
}

// MARK: - Utility kind

/// The demo's three utilities. Raw values double as Dock menu tags.
enum UtilityKind: Int, CaseIterable {

    case toolbox
    case inspector
    case snippets

    var title: String {
        switch self {
        case .toolbox: "Toolbox"
        case .inspector: "Inspector"
        case .snippets: "Snippets"
        }
    }

    var buttonTitles: [String] {
        switch self {
        case .toolbox: ["Add", "Remove", "Clear"]
        case .inspector: ["Details", "Log"]
        case .snippets: ["Insert A", "Insert B"]
        }
    }
}

// MARK: - Utility document

/// Owns one utility: its floating panel window and the shared palette
/// view that is hosted either by the floating panel or by a docking
/// container.
///
/// The state machine is intentionally small, and every transition goes
/// through a `mark…`/`setCollapsed` method so the layout ownership
/// handover (see `UtilityPanelView.setDockedLayout`) always happens in
/// the same breath as the state change:
///
///     floating  ⇄  docked  ⇄  collapsed (docked only)
///
/// A palette that is torn away or re-docked always un-collapses first:
/// the chevron exists only in the docked layout.
@MainActor
final class UtilityDocument: NSObject {

    let kind: UtilityKind
    let panelView: UtilityPanelView
    let floatingPanel: NSPanel
    /// The palette's content-driven width; the floating panel starts
    /// at it and a docked column adopts it as a lower bound.
    let contentWidth: CGFloat
    /// The palette's current width: the content width until the user
    /// widens the floating palette with its side grips.
    var currentWidth: CGFloat
    /// The palette content's natural height.
    let panelHeight: CGFloat

    /// Routes header drags to the docking controller.
    var requestDrag: ((UtilityDocument) -> Void)?
    /// Routes the close button to the docking controller.
    var requestClose: ((UtilityDocument) -> Void)?
    /// Routes the header's chevron to the docking controller.
    var requestToggleCollapse: ((UtilityDocument) -> Void)?

    private(set) var isDocked = false
    /// Whether a docked palette is collapsed to its header.
    private(set) var isCollapsed = false
    private(set) var clickCount = 0

    init(kind: UtilityKind) {
        self.kind = kind

        let panelView = UtilityPanelView(kind: kind)
        self.panelView = panelView
        self.contentWidth = panelView.contentWidth
        self.currentWidth = panelView.contentWidth

        let size = panelView.naturalSize
        self.panelHeight = size.height

        // The floating host: a borderless panel at the floating level.
        // The palette is its content view; while floating, the panel's
        // frame follows the palette's required width constraint (that
        // is how the side grips resize a floating palette).
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.title = kind.title
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = panelView
        self.floatingPanel = panel

        super.init()

        panelView.document = self
        panelView.closeButton.target = self
        panelView.closeButton.action = #selector(UtilityDocument.closeButtonClicked(_:))
        panelView.chevronButton.target = self
        panelView.chevronButton.action = #selector(UtilityDocument.chevronClicked(_:))
        panelView.bodyView.onButtonTapped = { [weak self] title in
            self?.registerClick(titled: title)
        }
    }

    // MARK: State transitions

    /// Adopts the docked layout of the given side's axis: a column
    /// hands its width to the column and takes ownership of its own
    /// height; a row takes ownership of its own width and hands its
    /// height to the row (see the ownership matrix in
    /// `UtilityPanelView.setDockedLayout`). The controller calls this
    /// before adopting the palette into the side's view, so the
    /// palette never enters the tree still claiming the wrong
    /// dimension.
    func markDocked(in side: DockSide) {
        isDocked = true
        panelView.setDockedLayout(side.orientation == .vertical ? .column : .row)
    }

    /// Adopts the floating layout: the panel window owns the height
    /// again and the palette's width constraint is required (the panel
    /// window follows it). A collapsed palette un-collapses first: the
    /// chevron exists only while docked.
    func markFloating() {
        isDocked = false
        setCollapsed(false)
        panelView.setDockedLayout(.floating)
    }

    /// Collapses a docked palette to its header, or expands it back.
    /// Purely local: the height constraint carries the change and the
    /// column's chain restacks itself. The column is not refitted —
    /// the chevron path (UtilityDockingController.toggleCollapse)
    /// refits; a caller that expands a docked palette through this
    /// raw transition owns the refit. (The drag loop is safe: it
    /// tears the palette out in the same breath, so the growth never
    /// reaches a solve.)
    func setCollapsed(_ collapsed: Bool) {
        guard isCollapsed != collapsed else { return }
        isCollapsed = collapsed
        if collapsed {
            panelView.expandedHeight = max(panelView.heightConstant, panelView.headerExtent)
            panelView.heightConstant = panelView.headerExtent
        } else {
            panelView.heightConstant = panelView.expandedHeight
        }
        panelView.applyCollapse(collapsed)
    }

    // MARK: Control actions

    @objc private func closeButtonClicked(_ sender: NSButton) {
        requestClose?(self)
    }

    @objc private func chevronClicked(_ sender: NSButton) {
        requestToggleCollapse?(self)
    }

    private func registerClick(titled title: String) {
        clickCount += 1
        panelView.bodyView.statusLabel.stringValue = "Clicks: \(clickCount)"
        print("[\(kind.title)] \(title) clicked (\(clickCount) total)")
    }
}
