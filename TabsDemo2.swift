// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Clean-Room Contributors
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.

import AppKit

public extension NSPasteboard.PasteboardType {
    static let dockableTabToken = NSPasteboard.PasteboardType("com.example.dockable-tab.token")
}

public final class DockableTabItem: Identifiable {
    public let id = UUID()
    public var title: String
    public var isPinned: Bool
    public let contentViewController: NSViewController

    public init(title: String, isPinned: Bool = false, contentViewController: NSViewController) {
        self.title = title
        self.isPinned = isPinned
        self.contentViewController = contentViewController
    }
}

public protocol DockableTabWindowHost: AnyObject {
    var hostWindow: NSWindow? { get }
    var tabBar: VerticalTabBarView { get }
    func spawnDetachedWindow(with item: DockableTabItem, atScreenOrigin origin: NSPoint)
    func hostDidBecomeEmpty(_ host: DockableTabWindowHost)
}

@MainActor
public final class TabDragCoordinator {
    public static let shared = TabDragCoordinator()

    public struct ActiveDrag {
        public let item: DockableTabItem
        public weak var sourceBar: VerticalTabBarView?
        public let sourceIndex: Int
        public let pointerOffsetInTab: NSPoint
    }

    public private(set) var activeDrag: ActiveDrag?
    private weak var previewWindow: NSWindow?
    private var registeredBars = NSHashTable<VerticalTabBarView>.weakObjects()

    private init() {}

    public func register(_ bar: VerticalTabBarView) {
        registeredBars.add(bar)
    }

    public func beginDrag(
        item: DockableTabItem,
        from bar: VerticalTabBarView,
        index: Int,
        pointerOffset: NSPoint,
        snapshot: NSImage
    ) {
        activeDrag = ActiveDrag(
            item: item,
            sourceBar: bar,
            sourceIndex: index,
            pointerOffsetInTab: pointerOffset
        )
        showPreview(snapshot: snapshot)
    }

    public func updatePreviewPosition(screenPoint: NSPoint) {
        guard let drag = activeDrag, let preview = previewWindow else { return }
        let origin = NSPoint(
            x: screenPoint.x - drag.pointerOffsetInTab.x,
            y: screenPoint.y - drag.pointerOffsetInTab.y
        )
        preview.setFrameOrigin(origin)

        let overAnyBar = bar(atScreenPoint: screenPoint) != nil
        preview.animator().alphaValue = overAnyBar ? 0.35 : 0.88
    }

    public func bar(atScreenPoint screenPoint: NSPoint) -> VerticalTabBarView? {
        // Iterate front-to-back in window z-order so overlapping windows pick the topmost bar.
        let bars = registeredBars.allObjects
        for window in NSApp.orderedWindows where window.isVisible {
            for bar in bars where bar.window === window {
                let windowPoint = window.convertPoint(fromScreen: screenPoint)
                let localPoint = bar.convert(windowPoint, from: nil)
                if bar.bounds.insetBy(dx: -10, dy: -10).contains(localPoint) {
                    return bar
                }
            }
        }
        return nil
    }

    public func completeDrop(on targetBar: VerticalTabBarView, atIndex rawIndex: Int) -> Bool {
        guard let drag = activeDrag, let sourceBar = drag.sourceBar else {
            endDrag()
            return false
        }
        defer { endDrag() }

        if sourceBar === targetBar {
            let clamped = max(0, min(rawIndex, sourceBar.items.count))
            sourceBar.moveItem(from: drag.sourceIndex, toInsertionIndex: clamped)
            return true
        }

        guard let extracted = sourceBar.removeItem(withID: drag.item.id) else { return false }
        let clamped = max(0, min(rawIndex, targetBar.items.count))
        targetBar.insertItem(extracted, at: clamped, select: true)
        targetBar.window?.makeKeyAndOrderFront(nil)

        if sourceBar.items.isEmpty, let host = sourceBar.windowHost {
            host.hostDidBecomeEmpty(host)
        }
        return true
    }

    public func tearOffIfUnclaimed(atScreenPoint screenPoint: NSPoint) {
        guard let drag = activeDrag,
              let sourceBar = drag.sourceBar,
              let host = sourceBar.windowHost else {
            endDrag()
            return
        }
        defer { endDrag() }

        // Avoid detaching the sole tab of a window into an identical duplicate window.
        guard sourceBar.items.count > 1 else { return }
        guard let extracted = sourceBar.removeItem(withID: drag.item.id) else { return }

        let origin = NSPoint(
            x: screenPoint.x - drag.pointerOffsetInTab.x,
            y: screenPoint.y - drag.pointerOffsetInTab.y
        )
        host.spawnDetachedWindow(with: extracted, atScreenOrigin: origin)
    }

    public func endDrag() {
        previewWindow?.orderOut(nil)
        previewWindow = nil
        activeDrag = nil
    }

    private func showPreview(snapshot: NSImage) {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: snapshot.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true

        let imageView = NSImageView(frame: NSRect(origin: .zero, size: snapshot.size))
        imageView.image = snapshot
        panel.contentView = imageView
        panel.orderFront(nil)
        previewWindow = panel
    }
}

@MainActor
public final class VerticalTabBarView: NSView, NSDraggingSource {
    public weak var windowHost: DockableTabWindowHost?
    public var onSelectItem: ((DockableTabItem) -> Void)?

    public private(set) var items: [DockableTabItem] = []
    public private(set) var selectedID: UUID?

    public var rowHeight: CGFloat = 32
    public var rowSpacing: CGFloat = 2
    public var tearOffThreshold: CGFloat = 28

    private var dropInsertionIndex: Int?
    private var mouseDownEvent: NSEvent?
    private var mouseDownRow: Int?

    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        registerForDraggedTypes([.dockableTabToken])
        TabDragCoordinator.shared.register(self)
    }

    public func insertItem(_ item: DockableTabItem, at index: Int, select: Bool) {
        let target = max(0, min(index, items.count))
        items.insert(item, at: target)
        if select || selectedID == nil {
            selectedID = item.id
            onSelectItem?(item)
        }
        needsDisplay = true
    }

    @discardableResult
    public func removeItem(withID id: UUID) -> DockableTabItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = items.remove(at: idx)
        if selectedID == id {
            let next = items.isEmpty ? nil : items[min(idx, items.count - 1)]
            selectedID = next?.id
            if let next { onSelectItem?(next) }
        }
        needsDisplay = true
        return removed
    }

    public func moveItem(from oldIndex: Int, toInsertionIndex insertionIndex: Int) {
        guard items.indices.contains(oldIndex) else { return }
        let moved = items.remove(at: oldIndex)
        let adjusted = insertionIndex > oldIndex ? insertionIndex - 1 : insertionIndex
        let clamped = max(0, min(adjusted, items.count))
        items.insert(moved, at: clamped)
        selectedID = moved.id
        needsDisplay = true
    }

    private func rowRect(at index: Int) -> NSRect {
        let y = CGFloat(index) * (rowHeight + rowSpacing)
        return NSRect(x: 4, y: y, width: max(0, bounds.width - 8), height: rowHeight)
    }

    private func rowIndex(at point: NSPoint) -> Int? {
        let stride = rowHeight + rowSpacing
        guard point.y >= 0 else { return nil }
        let idx = Int(point.y / stride)
        guard items.indices.contains(idx), rowRect(at: idx).contains(point) else { return nil }
        return idx
    }

    private func insertionIndex(at point: NSPoint) -> Int {
        for i in items.indices {
            if point.y < rowRect(at: i).midY {
                return i
            }
        }
        return items.count
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()

        for (index, item) in items.enumerated() {
            let rect = rowRect(at: index)
            if item.id == selectedID {
                NSColor.selectedContentBackgroundColor.withAlphaComponent(0.28).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: item.id == selectedID ? .medium : .regular),
                .foregroundColor: NSColor.labelColor
            ]
            let titleRect = rect.insetBy(dx: 10, dy: 7)
            (item.title as NSString).draw(in: titleRect, withAttributes: attrs)
        }

        if let insertIdx = dropInsertionIndex {
            let y = CGFloat(insertIdx) * (rowHeight + rowSpacing) - (rowSpacing * 0.5)
            NSColor.controlAccentColor.setFill()
            NSRect(x: 6, y: max(0, y - 1), width: max(0, bounds.width - 12), height: 2).fill()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mouseDownEvent = event
        mouseDownRow = rowIndex(at: point)
        if let row = mouseDownRow {
            let item = items[row]
            selectedID = item.id
            onSelectItem?(item)
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let startEvent = mouseDownEvent,
              let row = mouseDownRow,
              items.indices.contains(row) else { return }

        let startPt = convert(startEvent.locationInWindow, from: nil)
        let currentPt = convert(event.locationInWindow, from: nil)
        guard hypot(currentPt.x - startPt.x, currentPt.y - startPt.y) >= 4 else { return }

        let item = items[row]
        let rect = rowRect(at: row)
        let snapshot = renderRowSnapshot(rect: rect)
        let offset = NSPoint(x: startPt.x - rect.minX, y: startPt.y - rect.minY)
        mouseDownEvent = nil
        mouseDownRow = nil

        TabDragCoordinator.shared.beginDrag(
            item: item,
            from: self,
            index: row,
            pointerOffset: offset,
            snapshot: snapshot
        )

        let pbItem = NSPasteboardItem()
        pbItem.setString(item.id.uuidString, forType: .dockableTabToken)
        let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
        draggingItem.setDraggingFrame(rect, contents: nil)
        beginDraggingSession(with: [draggingItem], event: startEvent, source: self)
    }

    private func renderRowSnapshot(rect: NSRect) -> NSImage {
        let image = NSImage(size: rect.size)
        guard let rep = bitmapImageRepForCachingDisplay(in: rect) else { return image }
        cacheDisplay(in: rect, to: rep)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - NSDraggingSource

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    public func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        TabDragCoordinator.shared.updatePreviewPosition(screenPoint: screenPoint)
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        dropInsertionIndex = nil
        needsDisplay = true
        guard operation == [] else { return }

        let localEnd = convert(window?.convertPoint(fromScreen: screenPoint) ?? .zero, from: nil)
        let outsideBounds = !bounds.insetBy(dx: -tearOffThreshold, dy: -tearOffThreshold).contains(localEnd)
        if outsideBounds {
            TabDragCoordinator.shared.tearOffIfUnclaimed(atScreenPoint: screenPoint)
        } else {
            TabDragCoordinator.shared.endDrag()
        }
    }

    // MARK: - NSDraggingDestination

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropIndicator(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropIndicator(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        dropInsertionIndex = nil
        needsDisplay = true
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        let index = insertionIndex(at: point)
        dropInsertionIndex = nil
        needsDisplay = true
        return TabDragCoordinator.shared.completeDrop(on: self, atIndex: index)
    }

    private func updateDropIndicator(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.availableType(from: [.dockableTabToken]) != nil else {
            return []
        }
        let point = convert(sender.draggingLocation, from: nil)
        dropInsertionIndex = insertionIndex(at: point)
        needsDisplay = true
        return .move
    }
}
