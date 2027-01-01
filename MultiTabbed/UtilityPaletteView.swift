//
//  UtilityPaletteView.swift
//  MultiTabbed
//
//  The palette: the shared content view of a utility — a draggable
//  header above its scrollable body — plus the header's controls (the
//  close button and the docked-only collapse chevron) and the body
//  view with the demo buttons.
//
//  Copyright 2026 Roberto Avanzi. All rights reserved.
//  Distributed under the MIT License.
//

import AppKit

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
        let isRed = isHovered || isPressed
        let circle = NSRect(
            x: bounds.midX - 7, y: bounds.midY - 7,
            width: 14, height: 14)

        if isPressed {
            // The pressed light is slightly larger and dimmer, like the
            // native buttons.
            let pressed = circle.insetBy(dx: -1, dy: -1)
            NSColor(
                calibratedRed: isRed ? 208/255 : 190/255,
                green: isRed ? 120/255 : 190/255,
                blue: isRed ? 111/255 : 192/255,
                alpha: 1).setFill()
            NSBezierPath(ovalIn: pressed).fill()
        } else {
            NSColor(
                calibratedRed: isRed ? 234/255 : 214/255,
                green: isRed ? 136/255 : 214/255,
                blue: isRed ? 126/255 : 217/255,
                alpha: 1).setFill()
            NSBezierPath(ovalIn: circle).fill()
        }

        // The cross: slightly smaller than the circle, dark red on hover,
        // gray otherwise. Stroke thickness matches the native glyph.
        let reach: CGFloat = 3
        let path = NSBezierPath()
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        if isRed {
            NSColor(calibratedRed: 173/255, green: 12/255, blue: 9/255, alpha: 1).setStroke()
        } else {
            NSColor(calibratedWhite: 0.45, alpha: 0.75).setStroke()
        }
        path.move(to: NSPoint(x: bounds.midX - reach, y: bounds.midY - reach))
        path.line(to: NSPoint(x: bounds.midX + reach, y: bounds.midY + reach))
        path.move(to: NSPoint(x: bounds.midX + reach, y: bounds.midY - reach))
        path.line(to: NSPoint(x: bounds.midX - reach, y: bounds.midY + reach))
        path.stroke()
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

    /// The angle glyph: > when collapsed, v when expanded.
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
            // NSButton is flipped — bounds y grows downward — so the
            // vertex at the larger y is the glyph's lowest point: the
            // chevron points down (v).
            path.move(to: NSPoint(x: bounds.midX - reach, y: bounds.midY - reach / 1.6))
            path.line(to: NSPoint(x: bounds.midX, y: bounds.midY + reach / 1.6))
            path.line(to: NSPoint(x: bounds.midX + reach, y: bounds.midY - reach / 1.6))
        }
        path.stroke()
    }
}

/// The palette's host state, which decides the size-ownership
/// ladder (see `UtilityPanelView.setDockedLayout`).
enum PanelLayout {
    case floating
    case column
    case row
}

// MARK: - Panel view

/// The shared content of a utility: a draggable header above its
/// scrollable body. The same view instance is hosted by the floating
/// panel while detached and by a docking container while docked.
///
/// Size ownership — one owner per dimension, and the priority ladder
/// decides who (no constraint is activated or deactivated for sizing,
/// no translatesAutoresizingMaskIntoConstraints flip ever happens here):
///
/// | state    | width                             | height                            |
/// |----------|-----------------------------------|-----------------------------------|
/// | floating | palette width constraint, required | the panel window (this yields, 250) |
/// | column   | the column's pins (this yields, 250) | palette height constraint, 999    |
/// | row      | palette width constraint, 999      | the row's pins (this yields, 250)  |
///
/// The constants carry the shaped sizes across state changes: the
/// floating height a palette was resized to becomes its docked height,
/// and vice versa. Collapse is a local constant change to the header
/// extent — a column-only affordance; the chevron stays hidden while
/// docked in a row, so no collapse semantics exist there (Phase D's
/// rail owns that).
@MainActor
final class UtilityPanelView: NSView {

    override var isFlipped: Bool { true }

    let bodyView: UtilityBodyView
    private(set) var closeButton: NSButton
    private(set) var chevronButton: UtilityChevronButton
    /// The document that owns this palette; set once by the document.
    var document: UtilityDocument?

    private let titleLabel: NSTextField

    private let headerHeight: CGFloat = 30
    /// The bottom edge of a floating palette doubles as a vertical
    /// resize grip.
    private let resizeStripHeight: CGFloat = 8
    /// The left and right edges of a floating palette are horizontal
    /// resize grips.
    private let edgeGripWidth: CGFloat = 8
    private let minimumFloatingHeight: CGFloat = 64

    /// The palette's content-driven width: the widest of the body and
    /// the header row. It is the palette's — and a docked column's —
    /// lower size bound, so the content never clips.
    let contentWidth: CGFloat

    private let scrollView: NSScrollView
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    /// The scroll view's vertical pins; deactivated while collapsed, so
    /// a header-only palette carries no unsatisfiable constraints. (The
    /// one sanctioned activation exception — see applyCollapse.)
    private var scrollViewTopConstraint: NSLayoutConstraint?
    private var scrollViewBottomConstraint: NSLayoutConstraint?
    /// The title's leading anchors while docked (after the chevron) and
    /// while floating (right after the close button).
    private var titleLeadingAfterChevron: NSLayoutConstraint?
    private var titleLeadingAfterClose: NSLayoutConstraint?
    /// Whether the palette is collapsed to its header (docked only).
    private(set) var isCollapsed = false
    /// The expanded height restored after a collapse.
    var expandedHeight: CGFloat
    private var gripTrackingAreas: [NSTrackingArea] = []

    init(kind: UtilityKind) {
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
        // clip view's width through autoresizing — not constraints:
        // ties to the clip view's frame anchors would fight NSClipView
        // scrolling (the engine re-asserts them and snaps the scroll
        // back), and this SDK's NSScrollView has no content layout
        // guide to tie to instead. Autoresizing never runs in a layout
        // pass, so it cannot fight the scroll. Its one trap is the
        // first delta, measured against the clip's zero initial width:
        // the body starts at zero width and lands at the clip's width
        // exactly (a fitting-sized start made the body run to fitting
        // + clip width — the buttons ended up outside the viewport).
        let bodyFit = bodyView.fittingSize
        bodyView.frame = NSRect(origin: .zero, size: NSSize(width: 0, height: bodyFit.height))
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
        self.contentWidth = ceil(max(bodyFit.width, headerWidth))
        // The natural height (see naturalSize), computed before
        // super.init because stored properties must be initialized
        // there.
        self.expandedHeight = ceil(
            8 + titleLabel.fittingSize.height + 6
            + bodyFit.height + resizeStripHeight)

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
        // They are created at priority 999 rather than required: in
        // a row squeezed below roughly its header's demands, the
        // required pair crossed the header's pins and conflicted —
        // at 999 the scroll view yields and simply scrolls instead
        // (tiny rows degrade, never conflict). In columns and floating
        // panels heights floor at 44 pt everywhere except collapse,
        // which deactivates the pair outright, so the pair never
        // actually yields there — the change is behavior-neutral.
        let scrollViewTop = scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6)
        scrollViewTop.priority = .init(999)
        let scrollViewBottom = scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -resizeStripHeight)
        scrollViewBottom.priority = .init(999)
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

        // The size constraints. Their constants carry the palette's
        // shaped sizes across dock/float transitions; the priorities
        // decide who owns the dimension (see setDockedLayout).
        widthConstraint = widthAnchor.constraint(equalToConstant: contentWidth)
        widthConstraint.priority = .required
        heightConstraint = heightAnchor.constraint(equalToConstant: expandedHeight)
        heightConstraint.priority = .init(250)
        NSLayoutConstraint.activate([widthConstraint, heightConstraint])
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityPanelView is created in code only")
    }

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

    /// The palette's height in its docked column. The collapse and the
    /// palette dividers write it; the constraint applies it.
    var heightConstant: CGFloat {
        get { heightConstraint.constant }
        set { heightConstraint.constant = newValue.rounded() }
    }

    /// The palette's width while floating; the horizontal grips write
    /// it and the panel window follows (the constraint is required
    /// while floating).
    var widthConstant: CGFloat {
        get { widthConstraint.constant }
        set { widthConstraint.constant = newValue.rounded() }
    }

    /// The docked layout is column- or row-shaped; a floating palette
    /// shows the floating layout.
    private var dockedLayout: PanelLayout = .floating

    /// A docked panel needs the full separator edge against the
    /// document background. A floating one has no border, like a
    /// standard window: its shadow alone defines the edge. The
    /// priority flip hands size ownership between the panel window
    /// and the side view's pins (column or row).
    ///
    /// The chevron exists only while docked in a COLUMN: a row-docked
    /// palette keeps it hidden — the explicit row case, not the
    /// axis-blind "docked shows it" rule, which would show it (Phase
    /// D's rail unhides it). Hidden also makes it unclickable, so no
    /// collapse semantics can run in a row.
    func setDockedLayout(_ layout: PanelLayout) {
        dockedLayout = layout
        let docked = layout != .floating
        layer?.borderWidth = docked ? 1 : 0
        // The title slides to whichever neighbor is in play: after the
        // chevron while column-docked, right after the close button
        // while floating — and in a row too, where the hidden chevron
        // would leave its 18 pt gap in front of the title. The
        // outgoing pin comes off first in every direction — with both
        // pins active the title would be pinned to two places at once,
        // a transition a synchronous solve can catch mid-flight.
        chevronButton.isHidden = layout != .column
        if layout == .column {
            titleLeadingAfterClose?.isActive = false
            titleLeadingAfterChevron?.isActive = true
        } else {
            titleLeadingAfterChevron?.isActive = false
            titleLeadingAfterClose?.isActive = true
        }
        // Ownership handover, the three-state ladder:
        // floating -> the panel window owns both dimensions (its
        // required edge pins beat these); column -> the height
        // constraint owns the palette's height and the column owns
        // its width; row -> the width constraint owns the palette's
        // width and the row owns its height.
        widthConstraint.priority = layout == .floating ? .required : (layout == .column ? .init(250) : .init(999))
        heightConstraint.priority = layout == .floating ? .init(250) : (layout == .column ? .init(999) : .init(250))
        // The floating palette's bottom resize strip is a floating
        // affordance only; a docked palette resizes through its
        // side's dividers, so its body runs to its own edge — the
        // band separator meets the content, not an empty strip.
        scrollViewBottomConstraint?.constant = docked ? 0 : -resizeStripHeight
        // The grips exist only while floating; a docked palette
        // resizes through its side's dividers.
        updateTrackingAreas()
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
    /// meant for the bottom and side grips. The grips exist only
    /// while floating; while docked, all resizing belongs to the
    /// column's dividers.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if dockedLayout == .floating, bounds.width > 0, bounds.height > 0 {
            let inBottomStrip = point.y > bounds.height - resizeStripHeight
            let inSideStrip = point.y > headerHeight + 6
                && (point.x < edgeGripWidth || point.x > bounds.width - edgeGripWidth)
            if inBottomStrip || inSideStrip {
                return self
            }
        }
        return super.hitTest(point)
    }

    /// A press on the header starts a panel drag; presses on the
    /// resize grips resize the palette (floating only).
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)

        if dockedLayout == .floating {
            if location.y > bounds.height - resizeStripHeight {
                runFloatingResize(with: event)
                return
            }
            if location.y > headerHeight + 6,
               location.x < edgeGripWidth || location.x > bounds.width - edgeGripWidth {
                runHorizontalResize(
                    with: event,
                    fromLeftEdge: location.x < bounds.width / 2)
                return
            }
        }

        guard location.y < headerHeight + 6 else {
            super.mouseDown(with: event)
            return
        }
        guard let document else { return }
        document.requestDrag?(document)
    }

    /// Manual resize loop: keeps the palette's top edge in place and
    /// follows the mouse vertically, clamped to a useful minimum. The
    /// height constraint tracks the shaped size so the next docking
    /// starts from it.
    private func runFloatingResize(with event: NSEvent) {
        guard let window else { return }
        let startFrame = window.frame
        let startMouse = eventMouseLocation(event)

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
                let dy = eventMouseLocation(dragEvent).y - startMouse.y
                // Screen y grows upward, so dragging the bottom edge
                // down (dy < 0) grows the palette; the top edge stays
                // put — the same convention the docked dividers use.
                let newHeight = max(minimumFloatingHeight, startFrame.height - dy)
                window.setFrame(
                    NSRect(
                        x: startFrame.origin.x,
                        y: startFrame.maxY - newHeight,
                        width: startFrame.width,
                        height: newHeight),
                    display: true)
                heightConstant = newHeight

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

    /// Horizontal resize of a floating palette: the dragged edge
    /// follows the mouse while the opposite edge stays put. The width
    /// never drops below the content width, so the body's controls
    /// never clip.
    private func runHorizontalResize(with event: NSEvent, fromLeftEdge: Bool) {
        guard let window else { return }
        let startFrame = window.frame
        let startMouse = eventMouseLocation(event)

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
                let dx = eventMouseLocation(dragEvent).x - startMouse.x
                let newWidth = max(
                    contentWidth,
                    startFrame.width + (fromLeftEdge ? -dx : dx))
                let origin = fromLeftEdge
                    ? NSPoint(x: startFrame.maxX - newWidth, y: startFrame.origin.y)
                    : startFrame.origin
                // The width constraint must follow the manual frame,
                // or the layout engine reverts it.
                widthConstant = newWidth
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

        // The grips exist only while floating; docked palettes resize
        // through the column's dividers.
        guard dockedLayout == .floating else { return }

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
        let gripHeight = bounds.height - resizeStripHeight - headerHeight - 6
        addGrip(NSRect(x: 0, y: headerHeight + 6, width: edgeGripWidth, height: gripHeight))
        addGrip(NSRect(x: bounds.width - edgeGripWidth, y: headerHeight + 6, width: edgeGripWidth, height: gripHeight))
    }

    override func mouseEntered(with event: NSEvent) {
        guard let window else { return }
        let location = convert(
            window.convertPoint(fromScreen: NSEvent.mouseLocation),
            from: nil)
        if location.y > bounds.height - resizeStripHeight {
            NSCursor.resizeUpDown.set()
        } else if location.y > headerHeight + 6,
                  location.x < edgeGripWidth || location.x > bounds.width - edgeGripWidth {
            NSCursor.resizeLeftRight.set()
        }
    }
}

// MARK: - Panel body

/// The palette's scrollable content: the demo's buttons stacked over a
/// click counter.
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
