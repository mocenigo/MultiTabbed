//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//
//  AppKit utility windows that dock as panels on the left or right side
//  of a document window when dragged over it, and can be torn away again.
//
//  While docked, the utility window's content view lives inside the
//  document window (like iTerm2's toolbelt columns); the floating
//  utility panel stays around, hidden, to host the view again on tear-away.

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

    var panelWidth: CGFloat { 220 }
}

// MARK: - Utility document

/// Owns one utility: its floating panel window and the shared content view
/// that is hosted either by the floating panel or by a docking container.
@MainActor
final class UtilityDocument: NSObject {

    let kind: UtilityKind
    let panelView: UtilityPanelView
    let floatingPanel: NSPanel
    /// The panel content's preferred height; used when stacking docked panels.
    let panelHeight: CGFloat

    /// Routes grip drags to the docking controller.
    var requestDrag: ((UtilityDocument) -> Void)?
    /// Routes the panel's close button to the docking controller.
    var requestClose: ((UtilityDocument) -> Void)?

    private(set) var isDocked = false
    private(set) var clickCount = 0

    init(kind: UtilityKind) {
        self.kind = kind

        let panelView = UtilityPanelView(kind: kind)
        self.panelView = panelView

        let size = panelView.fittingSize
        panelView.frame = NSRect(origin: .zero, size: size)
        self.panelHeight = size.height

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
        panelView.bodyView.onButtonTapped = { [weak self] title in
            self?.registerClick(titled: title)
        }
    }

    func markDocked() {
        isDocked = true
        panelView.setDockedLayout(true)
    }
    func markFloating() {
        isDocked = false
        panelView.setDockedLayout(false)
    }

    @objc private func closeButtonClicked(_ sender: NSButton) {
        requestClose?(self)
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

// MARK: - Panel view

/// The shared content of a utility: a draggable header above its buttons.
/// The same view instance is hosted by the floating panel while detached
/// and by the docking container while docked.
@MainActor
final class UtilityPanelView: NSView {

    override var isFlipped: Bool { true }

    let bodyView: UtilityBodyView
    private(set) var closeButton: NSButton
    fileprivate var document: UtilityDocument?

    private let headerHeight: CGFloat = 30

    /// The panel's own width; deactivated while docked because it conflicts
    /// with the autoresizing-generated width and can drag the window frame.
    private var panelWidthConstraint: NSLayoutConstraint?

    init(kind: UtilityKind) {
        let titleLabel = NSTextField(labelWithString: kind.title)
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor

        let closeButton = UtilityCloseButton()

        let bodyView = UtilityBodyView(kind: kind)
        self.bodyView = bodyView
        self.closeButton = closeButton

        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        [titleLabel, closeButton, bodyView].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(titleLabel)
        addSubview(closeButton)
        addSubview(bodyView)

        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            bodyView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            bodyView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        // The panel's own width conflicts with the autoresizing-generated
        // width once docked, which can drag the host window's frame back;
        // it is only active while floating.
        panelWidthConstraint = widthAnchor.constraint(equalToConstant: kind.panelWidth)
        panelWidthConstraint?.isActive = true
    }

    required init?(coder: NSCoder) {
        preconditionFailure("UtilityPanelView is created in code only")
    }

    /// A docked panel is positioned manually by the docking container and
    /// needs the full separator edge against the document background. A
    /// floating one has no border, like a standard window: its shadow
    /// alone defines the edge.
    func setDockedLayout(_ docked: Bool) {
        translatesAutoresizingMaskIntoConstraints = docked
        panelWidthConstraint?.isActive = !docked
        layer?.borderWidth = docked ? 1 : 0
    }

    /// Starts a panel drag when the press lands in the header area.
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard location.y < headerHeight + 6 else {
            super.mouseDown(with: event)
            return
        }
        guard let document else { return }
        document.requestDrag?(document)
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

// MARK: - Docking container

/// The document window's content while utilities are docked: panel columns
/// on the left and right of the original content view.
@MainActor
final class DockingContainerView: NSView {

    override var isFlipped: Bool { true }

    let mainContentView: NSView
    private(set) var leftDocuments: [UtilityDocument] = []
    private(set) var rightDocuments: [UtilityDocument] = []

    private let leftDivider = NSView()
    private let rightDivider = NSView()
    private let dividerWidth: CGFloat = 1

    init(mainContentView: NSView) {
        self.mainContentView = mainContentView
        super.init(frame: mainContentView.bounds)

        [mainContentView, leftDivider, rightDivider].forEach { addSubview($0) }
        for divider in [leftDivider, rightDivider] {
            divider.wantsLayer = true
            divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
            // Code-created views pin their frame by default; the dividers
            // must stretch with the container instead.
            divider.autoresizingMask = .height
        }
        relayout()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("DockingContainerView is created in code only")
    }

    var isEmpty: Bool { leftDocuments.isEmpty && rightDocuments.isEmpty }

    func insert(_ document: UtilityDocument, at side: DockSide) {
        remove(document)
        switch side {
        case .left: leftDocuments.append(document)
        case .right: rightDocuments.append(document)
        }
        document.panelView.translatesAutoresizingMaskIntoConstraints = true
        addSubview(document.panelView)
        relayout()
    }

    func remove(_ document: UtilityDocument) {
        leftDocuments.removeAll { $0 === document }
        rightDocuments.removeAll { $0 === document }
        if document.panelView.superview === self {
            document.panelView.removeFromSuperview()
        }
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        relayout()
    }

    private func relayout() {
        let bounds = self.bounds
        if bounds.width <= 0 || bounds.height <= 0 { return }

        // A column is exactly one panel wide, however many panels it stacks.
        let leftColumnWidth = leftDocuments.first?.kind.panelWidth ?? 0
        let rightColumnWidth = rightDocuments.first?.kind.panelWidth ?? 0
        let dividerCount: CGFloat = (leftDocuments.isEmpty ? 0 : 1) + (rightDocuments.isEmpty ? 0 : 1)
        let mainWidth = bounds.width - leftColumnWidth - rightColumnWidth - dividerCount * dividerWidth

        // Columns stack their panels top-down with their preferred heights.
        layoutColumn(leftDocuments, atX: 0)
        layoutColumn(rightDocuments, atX: bounds.width - rightColumnWidth)

        leftDivider.isHidden = leftDocuments.isEmpty
        rightDivider.isHidden = rightDocuments.isEmpty
        leftDivider.frame = NSRect(x: leftColumnWidth, y: 0, width: dividerWidth, height: bounds.height)
        rightDivider.frame = NSRect(x: bounds.width - rightColumnWidth - dividerWidth, y: 0, width: dividerWidth, height: bounds.height)

        let mainX = leftColumnWidth + (leftDocuments.isEmpty ? 0 : dividerWidth)
        mainContentView.frame = NSRect(x: mainX, y: 0, width: mainWidth, height: bounds.height)
    }

    /// Panels stack top-down at the given x with their preferred heights.
    private func layoutColumn(_ documents: [UtilityDocument], atX x: CGFloat) {
        var y: CGFloat = 0
        for document in documents {
            document.panelView.frame = NSRect(
                x: x,
                y: y,
                width: document.kind.panelWidth,
                height: document.panelHeight)
            y += document.panelHeight
        }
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
            document.markFloating()
            document.floatingPanel.contentView = document.panelView
            document.floatingPanel.orderOut(nil)
        }
        containers.removeValue(forKey: window)
    }
}
