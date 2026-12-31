//  Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.
//
//  AppKit utility windows that dock as panels on the left or right side
//  of a document window when dragged over it, and can be torn away again.
//
//  While docked, the utility window's content view lives inside the
//  document window (like iTerm2's toolbelt columns); the floating
//  utility panel stays around, hidden, to host the view again on tear-away.
//
//  Docked palettes carry a collapse chevron in their header and resize
//  through the seams between them; the bottom-most palette of a column
//  also resizes through its bottom edge, and the column's divider drags
//  to change its width. A floating palette resizes through its bottom
//  and side edges, and content taller than the palette scrolls inside
//  it. The palettes' width is content-driven; only the vertical and
//  column dimensions are user-resizable.

import AppKit

// MARK: - Dock side

enum DockSide {
    case left
    case right
}

// MARK: - Utility kinds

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

/// Owns one utility: its floating panel window and the shared content view
/// that is hosted either by the floating panel or by a docking container.
@MainActor
final class UtilityDocument: NSObject {

    let kind: UtilityKind
    let panelView: UtilityPanelView
    let floatingPanel: NSPanel
    /// The palette's content-driven width; the floating panel and a
    /// docked column's initial width derive from it.
    let contentWidth: CGFloat
    /// The palette's current width: the content width until the user
    /// resizes the floating palette horizontally; a column adopts it
    /// (as a lower bound) when the palette docks.
    var currentWidth: CGFloat
    /// The panel content's preferred height; used when stacking docked panels.
    let panelHeight: CGFloat

    /// Routes grip drags to the docking controller.
    var requestDrag: ((UtilityDocument) -> Void)?
    /// Routes the panel's close button to the docking controller.
    var requestClose: ((UtilityDocument) -> Void)?
    /// Routes the header's chevron to the docking controller.
    var requestToggleCollapse: ((UtilityDocument) -> Void)?

    private(set) var isDocked = false
    /// Whether a docked palette is collapsed to its header.
    private(set) var isCollapsed = false
    private(set) var clickCount = 0

    /// The palette's height in its docked column; starts at the
    /// preferred height and tracks seam drags and collapse toggles.
    var dockedHeight: CGFloat

    init(kind: UtilityKind) {
        self.kind = kind

        let panelView = UtilityPanelView(kind: kind)
        self.panelView = panelView
        self.contentWidth = panelView.contentWidth
        self.currentWidth = panelView.contentWidth

        let size = panelView.naturalSize
        panelView.frame = NSRect(origin: .zero, size: size)
        self.panelHeight = size.height
        self.dockedHeight = size.height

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

    /// The header-only height of a collapsed docked palette.
    var collapsedHeight: CGFloat { panelView.headerExtent }

    func markDocked() {
        isDocked = true
        panelView.setDockedLayout(true)
    }
    func markFloating() {
        isDocked = false
        setCollapsed(false)
        panelView.setDockedLayout(false)
    }

    /// Collapses a docked palette to its header, or expands it back.
    /// The container restacks the column in response.
    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        panelView.applyCollapse(collapsed)
    }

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

// MARK: - Close button

/// The utility header's close button: a gray traffic light with a small
/// cross that turns red on hover (and dims and grows while pressed),
/// matching the native window buttons. The same view is used whether
/// the panel floats or is docked.
@MainActor
final class UtilityCloseButton: NSButton {

    private var isHovered = false
    private var isPressed = false
    private var hoverTrackingArea: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setAccessibilityLabel("Close")
        // Generous hit area; the visual glyph is smaller and centered within
        // it, so the tracking survives the jitter of a real click.
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
        ])
        // While the app is inactive the tracking area delivers no events,
        // so hover and press state are re-derived when activation changes.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncStateWithActivation(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncStateWithActivation(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: nil)
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityCloseButton is created in code only")
    }

    /// The close glyph acts on the first click, without activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Drives the pressed-state visuals. The super call runs the button's
    /// tracking synchronously, all the way through mouseUp.
    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
        super.mouseDown(with: event)
        isPressed = false
        needsDisplay = true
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
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    /// Clears hover and press state when the app deactivates (no exit event
    /// would arrive while inactive) and re-evaluates hover on activation.
    @objc private func syncStateWithActivation(_ notification: Notification) {
        if notification.name == NSApplication.didResignActiveNotification {
            isHovered = false
            isPressed = false
        } else {
            isHovered = mouseIsInside
        }
        needsDisplay = true
    }

    private var mouseIsInside: Bool {
        guard let window else { return false }
        let locationInWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return bounds.contains(convert(locationInWindow, from: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        // Sizes and colors sampled from the native traffic lights:
        // 14 pt dot, red (234, 136, 126), dark red (173, 12, 9) symbol,
        // no ring; idle lights are gray (214, 214, 217).
        let diameter: CGFloat = isPressed ? 15 : 14
        let circle = NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter)

        dotColor.setFill()
        NSBezierPath(ovalIn: circle).fill()
        crossColor.setStroke()
        drawCross(in: circle)
    }

    private var dotColor: NSColor {
        if isPressed {
            NSColor(red: 199 / 255, green: 116 / 255, blue: 107 / 255, alpha: 1)
        } else if isHovered {
            NSColor(red: 234 / 255, green: 136 / 255, blue: 126 / 255, alpha: 1)
        } else {
            NSColor(red: 214 / 255, green: 214 / 255, blue: 217 / 255, alpha: 1)
        }
    }

    private var crossColor: NSColor {
        (isHovered || isPressed)
            ? NSColor(red: 173 / 255, green: 12 / 255, blue: 9 / 255, alpha: 1)
            : NSColor.black.withAlphaComponent(0.45)
    }

    /// The small cross at the center of the dot.
    private func drawCross(in circle: NSRect) {
        let cross = NSBezierPath()
        cross.lineWidth = 2
        cross.lineCapStyle = .round
        let arms: CGFloat = 2.5
        cross.move(to: NSPoint(x: circle.midX - arms, y: circle.midY - arms))
        cross.line(to: NSPoint(x: circle.midX + arms, y: circle.midY + arms))
        cross.move(to: NSPoint(x: circle.midX + arms, y: circle.midY - arms))
        cross.line(to: NSPoint(x: circle.midX - arms, y: circle.midY + arms))
        cross.stroke()
    }
}

// MARK: - Chevron button

/// The docked header's collapse chevron: points down while the palette
/// is shown, right while it is collapsed to the header. Drawn only
/// while docked; a floating palette always shows in full.
@MainActor
final class UtilityChevronButton: NSButton {

    /// Points right while collapsed, down while expanded.
    var isCollapsed = false {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setAccessibilityLabel("Toggle")
        // Same generous hit area as the close button.
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityChevronButton is created in code only")
    }

    /// The chevron acts on the first click, without activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setStroke()
        drawChevron(in: bounds)
    }

    /// The angle glyph: › when collapsed, ⌄ when expanded.
    private func drawChevron(in bounds: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let reach: CGFloat = 4
        if isCollapsed {
            path.move(to: NSPoint(x: bounds.midX - reach / 1.6, y: bounds.midY - reach))
            path.line(to: NSPoint(x: bounds.midX + reach / 1.6, y: bounds.midY))
            path.line(to: NSPoint(x: bounds.midX - reach / 1.6, y: bounds.midY + reach))
        } else {
            path.move(to: NSPoint(x: bounds.midX - reach, y: bounds.midY - reach / 1.6))
            path.line(to: NSPoint(x: bounds.midX, y: bounds.midY + reach / 1.6))
            path.line(to: NSPoint(x: bounds.midX + reach, y: bounds.midY - reach / 1.6))
        }
        path.stroke()
    }
}

// MARK: - Panel view

/// The shared content of a utility: a draggable header above its
/// scrollable body. The same view instance is hosted by the floating
/// panel while detached and by the docking container while docked.
@MainActor
final class UtilityPanelView: NSView {

    override var isFlipped: Bool { true }

    let bodyView: UtilityBodyView
    private(set) var closeButton: NSButton
    private(set) var chevronButton: UtilityChevronButton
    fileprivate var document: UtilityDocument?

    private let kind: UtilityKind
    private let titleLabel: NSTextField

    private let headerHeight: CGFloat = 30
    /// The bottom edge of a floating palette doubles as a vertical
    /// resize grip.
    private let resizeStripHeight: CGFloat = 8
    private let minimumFloatingHeight: CGFloat = 64
    /// The left and right edges of a floating palette are horizontal
    /// resize grips.
    private let edgeGripWidth: CGFloat = 8
    private let minimumFloatingWidth: CGFloat = 100
    /// Whether the palette is collapsed to its header (docked only).
    private(set) var isCollapsed = false
    /// While docked, the bottom-most palette of its column carries a
    /// bottom-edge resize grip like a floating palette's. The docking
    /// container maintains this flag as the column's membership
    /// changes.
    var isBottomResizeEnabled = false {
        didSet {
            if oldValue != isBottomResizeEnabled {
                updateTrackingAreas()
            }
        }
    }

    /// The palette's width: as wide as its widest content asks — the
    /// body or the header row, whichever needs more. Content-driven
    /// and never user-adjustable; only the vertical dimension resizes.
    let contentWidth: CGFloat

    /// The panel's own width; deactivated while docked because it conflicts
    /// with the autoresizing-generated width and can drag the window frame.
    private var panelWidthConstraint: NSLayoutConstraint?
    /// The scroll view's vertical pins; deactivated while collapsed, so
    /// a header-only palette carries no unsatisfiable constraints.
    private var scrollViewTopConstraint: NSLayoutConstraint?
    private var scrollViewBottomConstraint: NSLayoutConstraint?
    /// The title's leading anchors while docked (after the chevron) and
    /// while floating (right after the close button).
    private var titleLeadingAfterChevron: NSLayoutConstraint?
    private var titleLeadingAfterClose: NSLayoutConstraint?
    private var isDockedLayout = false
    private var gripTrackingAreas: [NSTrackingArea] = []

    init(kind: UtilityKind) {
        self.kind = kind
        let titleLabel = NSTextField(labelWithString: kind.title)
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        self.titleLabel = titleLabel

        let closeButton = UtilityCloseButton()
        let chevronButton = UtilityChevronButton()

        let bodyView = UtilityBodyView(kind: kind)
        self.bodyView = bodyView
        self.closeButton = closeButton
        self.chevronButton = chevronButton

        // The body scrolls when the palette is shorter than its
        // content. The scroller follows the system's "Show scroll
        // bars" appearance preference.
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        // The document view keeps its natural height and follows the
        // clip view's width through autoresizing. A constraint tie
        // into the clip view would escalate to the window frame and
        // thrash the layout.
        let bodyFit = bodyView.fittingSize
        bodyView.frame = NSRect(origin: .zero, size: bodyFit)
        bodyView.autoresizingMask = .width
        scrollView.documentView = bodyView
        self.scrollView = scrollView

        // The panel's width is content-driven: the widest of the body
        // (its controls carry both side insets) and the header row.
        // The constants mirror the constraints activated below. One
        // width serves both states, so docking never resizes the
        // palette; only the vertical dimension is adjustable.
        let headerWidth = 8 + closeButton.fittingSize.width + 6
            + chevronButton.fittingSize.width + 6
            + titleLabel.fittingSize.width + 8
        self.contentWidth = ceil(max(bodyView.fittingSize.width, headerWidth))

        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        [titleLabel, closeButton, chevronButton, scrollView].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(titleLabel)
        addSubview(closeButton)
        addSubview(chevronButton)
        addSubview(scrollView)

        // The scroll view's vertical pins live in stored properties:
        // a collapsed palette deactivates them (see applyCollapse).
        let scrollViewTop = scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6)
        let scrollViewBottom = scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -resizeStripHeight)
        scrollViewTopConstraint = scrollViewTop
        scrollViewBottomConstraint = scrollViewBottom

        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            chevronButton.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 6),
            chevronButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollViewTop,
            scrollViewBottom,
        ])

        // While floating the title sits right after the close button;
        // while docked it slides right of the chevron.
        titleLeadingAfterClose = titleLabel.leadingAnchor.constraint(
            equalTo: closeButton.trailingAnchor, constant: 8)
        titleLeadingAfterChevron = titleLabel.leadingAnchor.constraint(
            equalTo: chevronButton.trailingAnchor, constant: 6)
        titleLeadingAfterClose?.isActive = true
        chevronButton.isHidden = true

        // The panel's own width conflicts with the autoresizing-generated
        // width once docked, which can drag the host window's frame back;
        // it is only active while floating.
        panelWidthConstraint = widthAnchor.constraint(equalToConstant: contentWidth)
        panelWidthConstraint?.isActive = true
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityPanelView is created in code only")
    }

    private let scrollView: NSScrollView

    /// The header's extent; a collapsed docked palette shows only
    /// this much.
    var headerExtent: CGFloat { headerHeight }

    /// The palette's natural size: the full header plus its entire
    /// body content. A scroll view has no intrinsic size, so the
    /// natural height is computed rather than fitted.
    var naturalSize: NSSize {
        let header = 8 + titleLabel.fittingSize.height + 6
        return NSSize(
            width: contentWidth,
            height: header + bodyView.fittingSize.height + resizeStripHeight)
    }

    /// A docked panel is positioned manually by the docking container and
    /// needs the full separator edge against the document background. A
    /// floating one has no border, like a standard window: its shadow
    /// alone defines the edge.
    func setDockedLayout(_ docked: Bool) {
        isDockedLayout = docked
        translatesAutoresizingMaskIntoConstraints = docked
        panelWidthConstraint?.isActive = !docked
        layer?.borderWidth = docked ? 1 : 0
        // The chevron exists only while docked; the title slides to
        // whichever neighbor is in play.
        chevronButton.isHidden = !docked
        titleLeadingAfterChevron?.isActive = docked
        titleLeadingAfterClose?.isActive = !docked
    }

    /// Collapsed (docked only): the body hides and the chevron points
    /// right; the header remains the whole visible palette. The hidden
    /// scroll view's pins are deactivated too: they would demand more
    /// height than the header-only palette has, leaving the host
    /// window with an unsatisfiable required constraint set.
    func applyCollapse(_ collapsed: Bool) {
        isCollapsed = collapsed
        scrollView.isHidden = collapsed
        scrollViewTopConstraint?.isActive = !collapsed
        scrollViewBottomConstraint?.isActive = !collapsed
        chevronButton.isCollapsed = collapsed
    }

    /// The resize grips claim their regions before the body: the body's
    /// controls run edge to edge and would otherwise swallow presses
    /// meant for the bottom and side grips.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if bounds.width > 0, bounds.height > 0 {
            let inBottomStrip = point.y > bounds.height - resizeStripHeight
            let inSideStrip = !isDockedLayout
                && point.y > headerHeight + 6
                && (point.x < edgeGripWidth || point.x > bounds.width - edgeGripWidth)
            let bottomGrip = !isDockedLayout || (isBottomResizeEnabled && !isCollapsed)
            if (inBottomStrip && bottomGrip) || inSideStrip {
                return self
            }
        }
        return super.hitTest(point)
    }

    /// A press in the header area starts a panel drag; presses on the
    /// resize edges resize the palette. A floating palette has bottom,
    /// left, and right grips; a docked palette only a bottom grip
    /// while it is the bottom-most of its column.
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if location.y > bounds.height - resizeStripHeight,
           (!isDockedLayout || (isBottomResizeEnabled && !isCollapsed)) {
            if isDockedLayout {
                runDockedBottomResize(with: event)
            } else {
                runFloatingResize(with: event)
            }
            return
        }

        if !isDockedLayout, location.y > headerHeight + 6,
           location.x < edgeGripWidth || location.x > bounds.width - edgeGripWidth {
            runHorizontalResize(
                with: event,
                fromLeftEdge: location.x < bounds.width / 2)
            return
        }

        guard location.y < headerHeight + 6 else {
            super.mouseDown(with: event)
            return
        }
        guard let document else { return }
        document.requestDrag?(document)
    }

    /// Manual resize loop: keeps the palette's top edge in place and
    /// follows the mouse vertically, clamped to a useful minimum.
    private func runFloatingResize(with event: NSEvent) {
        guard let window else { return }
        let startFrame = window.frame
        let startMouse = NSEvent.mouseLocation

        var resizing = true
        while resizing {
            guard let dragEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch dragEvent.type {
            case .leftMouseDragged:
                let dy = NSEvent.mouseLocation.y - startMouse.y
                let newHeight = max(minimumFloatingHeight, startFrame.height + dy)
                window.setFrame(
                    NSRect(
                        x: startFrame.origin.x,
                        y: startFrame.maxY - newHeight,
                        width: startFrame.width,
                        height: newHeight),
                    display: true)

            case .leftMouseUp:
                resizing = false

            case .leftMouseDown:
                // The previous release never arrived (it was delivered
                // to another app); end this resize and redispatch.
                resizing = false
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    /// Docked bottom-edge resize: adjusts the palette's height in its
    /// column, from the squeezed minimum down to the container's floor.
    private func runDockedBottomResize(with event: NSEvent) {
        guard let container = superview as? DockingContainerView else { return }
        let startMouse = NSEvent.mouseLocation
        let startHeight = bounds.height
        let maxHeight = container.bounds.height - frame.minY

        var resizing = true
        while resizing {
            guard let dragEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch dragEvent.type {
            case .leftMouseDragged:
                // Screen coordinates grow upward: dragging down (dy < 0)
                // grows the palette in the container's flipped coordinates.
                let dy = NSEvent.mouseLocation.y - startMouse.y
                document?.dockedHeight = min(
                    max(startHeight - dy, UtilitySeamView.minimumPaletteHeight),
                    maxHeight)
                container.relayout()

            case .leftMouseUp:
                resizing = false

            case .leftMouseDown:
                resizing = false
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    /// Horizontal resize of a floating palette: the dragged edge
    /// follows the mouse while the opposite edge stays put.
    private func runHorizontalResize(with event: NSEvent, fromLeftEdge: Bool) {
        guard let window else { return }
        let startFrame = window.frame
        let startMouse = NSEvent.mouseLocation

        var resizing = true
        while resizing {
            guard let dragEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true)
            else { continue }

            switch dragEvent.type {
            case .leftMouseDragged:
                let dx = NSEvent.mouseLocation.x - startMouse.x
                let newWidth = max(
                    minimumFloatingWidth,
                    startFrame.width + (fromLeftEdge ? -dx : dx))
                let origin = fromLeftEdge
                    ? NSPoint(x: startFrame.maxX - newWidth, y: startFrame.origin.y)
                    : startFrame.origin
                // The width constraint must follow the manual frame,
                // or the layout engine reverts it.
                panelWidthConstraint?.constant = newWidth
                document?.currentWidth = newWidth
                window.setFrame(
                    NSRect(origin: origin, size: NSSize(width: newWidth, height: startFrame.height)),
                    display: true)

            case .leftMouseUp:
                resizing = false

            case .leftMouseDown:
                resizing = false
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        gripTrackingAreas.forEach(removeTrackingArea)
        gripTrackingAreas = []

        func addGrip(_ rect: NSRect) {
            let area = NSTrackingArea(
                rect: rect,
                options: [.mouseEnteredAndExited, .activeInActiveApp],
                owner: self,
                userInfo: nil)
            addTrackingArea(area)
            gripTrackingAreas.append(area)
        }

        addGrip(NSRect(
            x: 0,
            y: bounds.height - resizeStripHeight,
            width: bounds.width,
            height: resizeStripHeight))
        // The horizontal grips exist only while floating; docked
        // palettes share their column's width and resize through the
        // column divider instead.
        if !isDockedLayout {
            let gripHeight = bounds.height - resizeStripHeight - headerHeight - 6
            addGrip(NSRect(x: 0, y: headerHeight + 6, width: edgeGripWidth, height: gripHeight))
            addGrip(NSRect(x: bounds.width - edgeGripWidth, y: headerHeight + 6, width: edgeGripWidth, height: gripHeight))
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard let window else { return }
        let location = convert(
            window.convertPoint(fromScreen: NSEvent.mouseLocation),
            from: nil)
        if location.y > bounds.height - resizeStripHeight,
           (!isDockedLayout || (isBottomResizeEnabled && !isCollapsed)) {
            // The bottom grip: always on a floating palette, and on a
            // docked one while it is the bottom-most of its column.
            NSCursor.resizeUpDown.set()
        } else if !isDockedLayout,
                  location.y > headerHeight + 6,
                  location.x < edgeGripWidth || location.x > bounds.width - edgeGripWidth {
            NSCursor.resizeLeftRight.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }
}

// MARK: - Panel body

@MainActor
final class UtilityBodyView: NSView {

    override var isFlipped: Bool { true }

    var onButtonTapped: ((String) -> Void)?

    private(set) var statusLabel: NSTextField

    init(kind: UtilityKind) {
        let statusLabel = NSTextField(labelWithString: "Clicks: 0")
        statusLabel.font = .systemFont(ofSize: 10)
        statusLabel.textColor = .tertiaryLabelColor
        self.statusLabel = statusLabel

        super.init(frame: .zero)

        var previousBottom: NSLayoutYAxisAnchor = topAnchor
        for title in kind.buttonTitles {
            let button = NSButton(title: title, target: self, action: #selector(UtilityBodyView.buttonClicked(_:)))
            button.bezelStyle = .rounded
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)

            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                button.topAnchor.constraint(equalTo: previousBottom, constant: 10),
            ])
            previousBottom = button.bottomAnchor
        }

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            statusLabel.topAnchor.constraint(equalTo: previousBottom, constant: 10),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityBodyView is created in code only")
    }

    @objc private func buttonClicked(_ sender: NSButton) {
        onButtonTapped?(sender.title)
    }
}

// MARK: - Zone highlight

/// Overlay that marks the side of a document window which would accept a
/// utility window currently dragged above it.
@MainActor
final class ZoneHighlightView: NSView {

    var side: DockSide = .left {
        didSet { needsDisplay = true }
    }

    override func draw(_ rect: NSRect) {
        let halfWidth = bounds.width / 2
        let zoneRect = NSRect(
            x: side == .left ? 5 : halfWidth + 5,
            y: 5,
            width: halfWidth - 10,
            height: bounds.height - 10)

        let path = NSBezierPath(roundedRect: zoneRect, xRadius: 8, yRadius: 8)
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

// MARK: - Palette seam

/// The draggable seam between two stacked docked palettes: dragging it
/// trades vertical space between the two. Seams next to a collapsed
/// palette are inert; a collapsed header has a fixed height.
@MainActor
final class UtilitySeamView: NSView {

    static let seamHeight: CGFloat = 6
    /// An expanded palette can be squeezed to a sliver, but no further.
    static let minimumPaletteHeight: CGFloat = 44

    let above: UtilityDocument
    let below: UtilityDocument
    var isEnabled = true
    private var hoverTrackingArea: NSTrackingArea?

    init(above: UtilityDocument, below: UtilityDocument) {
        self.above = above
        self.below = below
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilitySeamView is created in code only")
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
            NSCursor.resizeUpDown.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Manual drag loop: moving the seam up shrinks the palette above
    /// and grows the one below, keeping their sum constant; the rest
    /// of the column stays put.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }

        let startMouse = NSEvent.mouseLocation
        let initialAbove = above.dockedHeight
        let total = above.dockedHeight + below.dockedHeight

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
                // Screen coordinates grow upward, so dragging up
                // (dy > 0) shrinks the palette above the seam.
                let dy = NSEvent.mouseLocation.y - startMouse.y
                let newAbove = min(
                    max(initialAbove - dy, Self.minimumPaletteHeight),
                    total - Self.minimumPaletteHeight)
                above.dockedHeight = newAbove
                below.dockedHeight = total - newAbove
                (superview as? DockingContainerView)?.relayout()

            case .leftMouseUp:
                dragging = false

            case .leftMouseDown:
                // The previous release never arrived (it was delivered
                // to another app); end this drag and redispatch.
                dragging = false
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // A small centered grip pill marks the seam between the two
        // palette borders.
        let grip = NSRect(
            x: bounds.midX - 14,
            y: bounds.midY - 1.5,
            width: 28,
            height: 3)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

// MARK: - Column divider

/// The draggable divider between a docked column and the document
/// content: dragging it resizes the column. The separator line is
/// 1 pt; the view is wider so the line is an easy grab.
@MainActor
final class DockDividerView: NSView {

    /// The divider's grab strip around the 1 pt separator line.
    static let hitWidth: CGFloat = 7
    /// A column can be squeezed and stretched, but not past this.
    static let minimumColumnWidth: CGFloat = 100

    let side: DockSide
    private var hoverTrackingArea: NSTrackingArea?

    init(side: DockSide) {
        self.side = side
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        preconditionFailure("DockDividerView is created in code only")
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
        NSCursor.resizeLeftRight.set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Manual drag loop: dragging toward the document content widens
    /// the column, dragging back squeezes it.
    override func mouseDown(with event: NSEvent) {
        guard let container = superview as? DockingContainerView else { return }
        let startMouse = NSEvent.mouseLocation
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
                let dx = NSEvent.mouseLocation.x - startMouse.x
                let desired = side == .left ? startWidth + dx : startWidth - dx
                container.setColumnWidth(desired, for: side)

            case .leftMouseUp:
                dragging = false

            case .leftMouseDown:
                // The previous release never arrived (it was delivered
                // to another app); end this drag and redispatch.
                dragging = false
                NSApp.sendEvent(dragEvent)

            default:
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // The line sits on the column's edge: the view's left edge for
        // a left column, its right edge for a right column.
        let lineX = side == .left ? 0 : bounds.width - 1
        NSColor.separatorColor.setFill()
        NSRect(x: lineX, y: 0, width: 1, height: bounds.height).fill()
    }
}

// MARK: - Docking container

/// The document window's content while utilities are docked: panel columns
/// on the left and right of the original content view.
@MainActor
final class DockingContainerView: NSView {

    override var isFlipped: Bool { true }

    let mainContentView: NSView
    private(set) var leftDocuments: [UtilityDocument] = []
    private(set) var rightDocuments: [UtilityDocument] = []

    private let leftDivider = DockDividerView(side: .left)
    private let rightDivider = DockDividerView(side: .right)
    private let dividerWidth: CGFloat = 1
    private var seamViews: [UtilitySeamView] = []
    /// Each column's width: it starts at its widest palette's width and
    /// grows when a wider palette docks; the divider drag sets it.
    private var leftColumnWidth: CGFloat = 0
    private var rightColumnWidth: CGFloat = 0
    /// The document content keeps at least this much room between the
    /// docked columns.
    static let minimumMainWidth: CGFloat = 200

    init(mainContentView: NSView) {
        self.mainContentView = mainContentView
        super.init(frame: mainContentView.bounds)

        [mainContentView, leftDivider, rightDivider].forEach { addSubview($0) }
        relayout()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("DockingContainerView is created in code only")
    }

    var isEmpty: Bool { leftDocuments.isEmpty && rightDocuments.isEmpty }

    func insert(_ document: UtilityDocument, at side: DockSide) {
        remove(document)
        switch side {
        case .left:
            leftDocuments.append(document)
            leftColumnWidth = max(leftColumnWidth, document.currentWidth)
        case .right:
            rightDocuments.append(document)
            rightColumnWidth = max(rightColumnWidth, document.currentWidth)
        }
        document.panelView.translatesAutoresizingMaskIntoConstraints = true
        addSubview(document.panelView)
        relayoutStructure()
    }

    func remove(_ document: UtilityDocument) {
        leftDocuments.removeAll { $0 === document }
        rightDocuments.removeAll { $0 === document }
        if document.panelView.superview === self {
            document.panelView.removeFromSuperview()
        }
        // An emptied column resets its width; the next palette starts
        // it over at its own.
        if leftDocuments.isEmpty { leftColumnWidth = 0 }
        if rightDocuments.isEmpty { rightColumnWidth = 0 }
        relayoutStructure()
    }

    func columnWidth(for side: DockSide) -> CGFloat {
        side == .left ? leftColumnWidth : rightColumnWidth
    }

    /// Divider drag: sets a column's width directly, clamped so the
    /// columns keep a usable minimum and the document content keeps
    /// at least a strip of its own.
    func setColumnWidth(_ width: CGFloat, for side: DockSide) {
        let other = columnWidth(for: side == .left ? .right : .left)
        let available = bounds.width - other - Self.minimumMainWidth - 2 * dividerWidth
        let clamped = min(
            max(width, DockDividerView.minimumColumnWidth),
            max(DockDividerView.minimumColumnWidth, available))
        if side == .left {
            leftColumnWidth = clamped
        } else {
            rightColumnWidth = clamped
        }
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        relayout()
    }

    /// Restacks both columns and refreshes the seams' frames in
    /// place. Frame updates only: adding or removing views here
    /// would run inside the window's layout pass and loop it.
    func relayout() {
        let bounds = self.bounds
        if bounds.width <= 0 || bounds.height <= 0 { return }

        // A column keeps the width it grew to or was dragged to.
        let leftWidth = min(leftColumnWidth, bounds.width)
        let rightWidth = min(rightColumnWidth, bounds.width)
        let dividerCount: CGFloat = (leftDocuments.isEmpty ? 0 : 1) + (rightDocuments.isEmpty ? 0 : 1)
        let mainWidth = bounds.width - leftWidth - rightWidth - dividerCount * dividerWidth

        // Columns stack their panels top-down; each palette's height is
        // its own (collapsed palettes show only their header).
        layoutColumn(leftDocuments, atX: 0, width: leftWidth)
        layoutColumn(rightDocuments, atX: bounds.width - rightWidth, width: rightWidth)

        // The divider views sit just outside their column's edge: a
        // 1 pt separator line with a wide grab strip over the content.
        leftDivider.isHidden = leftDocuments.isEmpty
        rightDivider.isHidden = rightDocuments.isEmpty
        leftDivider.frame = NSRect(x: leftWidth, y: 0, width: DockDividerView.hitWidth, height: bounds.height)
        rightDivider.frame = NSRect(x: bounds.width - rightWidth - DockDividerView.hitWidth, y: 0, width: DockDividerView.hitWidth, height: bounds.height)

        let mainX = leftWidth + (leftDocuments.isEmpty ? 0 : dividerWidth)
        mainContentView.frame = NSRect(x: mainX, y: 0, width: mainWidth, height: bounds.height)

        updateSeamFrames()
    }

    /// Full restack, including the seam set: call when a column's
    /// membership or collapse states change, from an event context
    /// (insert, remove, collapse toggle) and never from inside a
    /// layout pass.
    func relayoutStructure() {
        relayout()
        rebuildSeams()
    }

    /// Palettes stack top-down at the given x; collapsed palettes take
    /// only their header height. The bottom-most palette carries the
    /// column's bottom resize grip.
    private func layoutColumn(_ documents: [UtilityDocument], atX x: CGFloat, width: CGFloat) {
        var y: CGFloat = 0
        for (index, document) in documents.enumerated() {
            let height = document.isCollapsed ? document.collapsedHeight : document.dockedHeight
            document.panelView.frame = NSRect(
                x: x,
                y: y,
                width: width,
                height: height)
            document.panelView.isBottomResizeEnabled = index == documents.count - 1
            y += height
        }
    }

    /// Repositions the existing seams onto their palette boundaries;
    /// the seams themselves are reused, so a live seam drag keeps
    /// its view (and its mouse grab) across relayouts.
    private func updateSeamFrames() {
        for seam in seamViews {
            let belowFrame = seam.below.panelView.frame
            seam.frame = NSRect(
                x: belowFrame.minX,
                y: belowFrame.minY - UtilitySeamView.seamHeight / 2,
                width: belowFrame.width,
                height: UtilitySeamView.seamHeight)
        }
    }

    /// One draggable seam sits on every boundary between two stacked
    /// palettes. A seam next to a collapsed palette is inert, because
    /// a collapsed header has a fixed height.
    private func rebuildSeams() {
        seamViews.forEach { $0.removeFromSuperview() }
        seamViews.removeAll()

        addSeams(between: leftDocuments)
        addSeams(between: rightDocuments)
    }

    private func addSeams(between documents: [UtilityDocument]) {
        guard documents.count > 1 else { return }
        for (above, below) in zip(documents, documents.dropFirst()) {
            let seam = UtilitySeamView(above: above, below: below)
            seam.isEnabled = !above.isCollapsed && !below.isCollapsed
            addSubview(seam)
            seamViews.append(seam)
        }
        updateSeamFrames()
    }
}

// MARK: - Docking controller

/// Creates the utility windows, runs their drag sessions, and manages
/// docking containers for the document windows.
@MainActor
final class UtilityDockingController {

    private(set) var documents: [UtilityKind: UtilityDocument] = [:]
    var documentWindows: () -> [NSWindow] = { [] }

    private var containers: [NSWindow: DockingContainerView] = [:]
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
    /// expands it back, then restacks the column (seams included).
    func toggleCollapse(_ document: UtilityDocument) {
        guard document.isDocked else { return }
        document.setCollapsed(!document.isCollapsed)
        relayoutHostContainer(of: document)
    }

    private func relayoutHostContainer(of document: UtilityDocument) {
        guard let host = document.panelView.window,
              let container = containers[host]
        else { return }
        container.relayoutStructure()
    }

    // MARK: Drag session

    /// Custom drag loop: moves the utility while the mouse is down,
    /// tears docked panels away after a movement threshold, highlights
    /// the side of any document window under the cursor, and docks on
    /// mouse up.
    func beginDraggingUtility(_ document: UtilityDocument) {
        let mouseStart = NSEvent.mouseLocation
        let panelFrame = screenFrame(of: document)
        let offset = NSPoint(
            x: mouseStart.x - panelFrame.minX,
            y: mouseStart.y - panelFrame.minY)

        let startedDocked = document.isDocked
        var toreAway = false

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
                let mouse = NSEvent.mouseLocation

                if startedDocked && !toreAway {
                    let dx = abs(mouse.x - mouseStart.x)
                    let dy = abs(mouse.y - mouseStart.y)
                    guard max(dx, dy) > 10 else { continue }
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
                updateHighlight(mouse: mouse)

            case .leftMouseUp:
                dragging = false
                if let target = dropTarget(mouse: NSEvent.mouseLocation),
                   !startedDocked || toreAway {
                    dock(document, inWindow: target.window, side: target.side)
                }
                clearHighlight()

            case .leftMouseDown:
                // The previous release never arrived (it was delivered to
                // another app). End this drag and let the fresh press go
                // through normal dispatch.
                dragging = false
                clearHighlight()
                NSApp.sendEvent(event)

            default:
                break
            }
        }
    }

    private func dropTarget(mouse: NSPoint) -> (window: NSWindow, side: DockSide)? {
        for window in documentWindows() where window.frame.contains(mouse) {
            // Tabbed windows share one frame and hidden tabs still report
            // isVisible, so dock into the tab that is actually drawn.
            guard window.occlusionState.contains(.visible) else { continue }
            return (window, mouse.x < window.frame.midX ? .left : .right)
        }
        return nil
    }

    private func screenFrame(of document: UtilityDocument) -> NSRect {
        let view = document.panelView
        if let window = view.window {
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }
        return document.floatingPanel.frame
    }

    // MARK: Highlight

    private func updateHighlight(mouse: NSPoint) {
        guard let target = dropTarget(mouse: mouse),
              let contentView = target.window.contentView
        else {
            clearHighlight()
            return
        }

        if highlightView.superview !== contentView {
            highlightView.removeFromSuperview()
            highlightView.autoresizingMask = [.width, .height]
            highlightView.frame = contentView.bounds
            contentView.addSubview(highlightView, positioned: .above, relativeTo: nil)
        }
        highlightView.side = target.side
        highlightView.isHidden = false
        highlightView.needsDisplay = true
    }

    private func clearHighlight() {
        highlightView.isHidden = true
        highlightView.removeFromSuperview()
    }

    // MARK: Dock and tear away

    func dock(_ document: UtilityDocument, inWindow window: NSWindow, side: DockSide) {
        clearHighlight()

        if document.isDocked {
            detachFromHost(document)
        }

        let container = installContainerIfNeeded(in: window)

        document.floatingPanel.orderOut(nil)
        document.floatingPanel.contentView = NSView(frame: .zero)

        container.insert(document, at: side)
        document.markDocked()
    }

    func tearAway(_ document: UtilityDocument) {
        guard document.isDocked else { return }
        detachFromHost(document)
        document.floatingPanel.contentView = document.panelView
        document.markFloating()
    }

    private func detachFromHost(_ document: UtilityDocument) {
        guard let host = document.panelView.window,
              let container = containers[host]
        else { return }

        container.remove(document)

        // Restore the plain content view when the last panel leaves.
        if container.isEmpty, host.contentView === container {
            host.contentView = container.mainContentView
            container.mainContentView.frame = container.bounds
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
        container.frame = contentView.bounds
        // As the window's content view it must track the content rect;
        // an empty mask would pin the window at its install-time size.
        container.autoresizingMask = [.width, .height]
        window.contentView = container
        containers[window] = container
        return container
    }

    private func hostWindowWillClose(_ window: NSWindow) {
        guard let container = containers[window] else { return }
        for document in container.leftDocuments + container.rightDocuments {
            // Re-parent before flipping the layout state: markFloating
            // activates the panel's own constraints, which must not
            // happen while the palette still lives in the closing
            // window's container.
            document.floatingPanel.contentView = document.panelView
            document.markFloating()
            document.floatingPanel.orderOut(nil)
        }
        containers.removeValue(forKey: window)
    }
}
