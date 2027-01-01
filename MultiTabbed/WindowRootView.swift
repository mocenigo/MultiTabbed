//  Copyright © 2027 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import Cocoa

/// The per-window status bar: a 24 pt strip at the window's bottom
/// edge showing the docking summary (which sides hold how many
/// docked palettes), with a hairline above it. Owned by the window
/// root view; the docking controller pushes the summary text on
/// every membership change, so the label is current whether the bar
/// is visible or not.
@MainActor
final class StatusBarView: NSView {

    /// The bar's resting height.
    static let barHeight: CGFloat = 24

    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        label.font = .systemFont(ofSize: 10, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingHead
        addSubview(label)

        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
        ])
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Created in code")
    }

    /// The summary the bar currently shows (the self-test reads it).
    var summary: String {
        label.stringValue
    }

    /// Sets the summary text. Called on every docking membership
    /// change; the bar is one label, so the write is trivial.
    func setSummary(_ text: String) {
        label.stringValue = text
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // The hairline above the bar — the window content's floor.
        NSColor.separatorColor.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 0, y: bounds.maxY - 0.5))
        line.line(to: NSPoint(x: bounds.maxX, y: bounds.maxY - 0.5))
        line.lineWidth = 1
        line.stroke()
    }
}

/// The window's content wrapper that hosts the status bar: the bar
/// pinned along the window's bottom edge, the content area filling
/// the rest. The docking container (or the plain document content
/// view, when nothing is docked) lives inside the content area, so
/// the docking bands' bottom edge — the bottom row, and with it the
/// columns' ends — always rides the bar's top: showing or hiding the
/// bar lengthens or shortens the side docks and moves the bottom
/// dock with it, with no engine changes.
///
/// Installed lazily: a window keeps its classic single-content-view
/// structure until the status bar is first shown; the wrap then moves
/// the current content view (docked container or plain) into the
/// content area unchanged. The root stays once installed.
@MainActor
final class WindowRootView: NSView {

    let statusBar = StatusBarView()
    /// The area the docking container or the plain content view
    /// occupies — everything above the bar.
    let contentArea = NSView()
    private var barHeightConstraint: NSLayoutConstraint!
    private var contentPins: [NSLayoutConstraint] = []

    /// The view currently filling the content area — the docking
    /// container while palettes are docked, the document content view
    /// otherwise. Exactly one subview by construction: every
    /// adoptContent clears the area before adding its adoptee.
    var content: NSView {
        assert(contentArea.subviews.count == 1,
               "The content area holds exactly one adoptee by construction")
        return contentArea.subviews.first!
    }

    private override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Created in code")
    }

    /// Wraps an existing window content view: the root takes the
    /// window's place and the existing content moves into the
    /// content area, pinned to its edges. The root is the window's
    /// content view, so it keeps its autoresizing mask and follows
    /// the window's content rect.
    static func wrapping(_ existingContent: NSView) -> WindowRootView {
        let root = WindowRootView(frame: existingContent.bounds)
        root.translatesAutoresizingMaskIntoConstraints = true

        root.statusBar.translatesAutoresizingMaskIntoConstraints = false
        root.contentArea.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(root.statusBar)
        root.addSubview(root.contentArea)

        root.barHeightConstraint = root.statusBar.heightAnchor.constraint(
            equalToConstant: StatusBarView.barHeight)
        NSLayoutConstraint.activate([
            // The bar hugs the window's bottom edge; its height is
            // the toggle (0 while hidden — the content area then
            // reaches the window's bottom edge exactly).
            root.statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            root.statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.barHeightConstraint,
            // The content area fills everything the bar leaves.
            root.contentArea.topAnchor.constraint(equalTo: root.topAnchor),
            root.contentArea.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            root.contentArea.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.contentArea.bottomAnchor.constraint(equalTo: root.statusBar.topAnchor),
        ])

        root.adoptContent(existingContent)
        return root
    }

    /// Moves a content view into the content area, pinned to its
    /// edges — the docked container on install, the document content
    /// view on restore. The adopted view is always
    /// translates-into-constraints OFF: its pins to the content area
    /// drive it, exactly as the document content view is driven
    /// inside the container. A TAMIC-on adoptee (the container, fresh
    /// from its own init in the classic window role) would carry
    /// translated autoresize pins of its stale frame into the area —
    /// conflicting with the adoption pins, and through them handing
    /// the window's frame to the content's fitting size (the
    /// window-collapse class the plan's invariant 1 forbids).
    func adoptContent(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.deactivate(contentPins)
        contentPins = []
        for subview in contentArea.subviews {
            subview.removeFromSuperview()
        }
        contentArea.addSubview(view)
        contentPins = [
            view.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentArea.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
        ]
        NSLayoutConstraint.activate(contentPins)
    }

    /// Whether the bar is showing. A window that was never wrapped
    /// has no bar — hidden by default.
    var statusBarVisible: Bool {
        barHeightConstraint.constant > 0
    }

    /// Shows or hides the bar: the height write, then one forced
    /// layout pass — the content area's pins hand the change to the
    /// docking bands, whose bottom row and columns re-solve against
    /// the bar's new top edge.
    func setStatusBarVisible(_ visible: Bool) {
        barHeightConstraint.constant = visible ? StatusBarView.barHeight : 0
        statusBar.isHidden = !visible
        layoutSubtreeIfNeeded()
    }
}
