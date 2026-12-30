//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//
//  Tab Dock: a panel that collects miniatures of parked tab windows.
//  Parked tabs can be reordered by dragging and extracted again,
//  either by double-click, context menu, or by dragging onto a window.

import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dock axis

enum DockAxis: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: String { rawValue }

    var stackLayout: AnyLayout {
        switch self {
        case .horizontal: AnyLayout(HStackLayout(spacing: 8))
        case .vertical: AnyLayout(VStackLayout(spacing: 8))
        }
    }
}

// MARK: - Drag payload

struct DockTabPayload: Codable, Transferable {
    let tabID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .dockedTab)
    }
}

extension UTType {
    static let dockedTab = UTType(exportedAs: "de.christiantietze.multitabbed.docked-tab")
}

private extension NSPasteboard.PasteboardType {
    static let dockedTab = NSPasteboard.PasteboardType(UTType.dockedTab.identifier)
}

// MARK: - Dock store

@Observable
@MainActor
final class TabDockStore {

    struct DockedTab: Identifiable {
        let id: UUID
        var title: String
        var thumbnail: NSImage?
        let windowController: WindowController
    }

    private(set) var dockedTabs: [DockedTab] = []
    var axis: DockAxis = .vertical

    @ObservationIgnored weak var tabService: TabService?

    var isEmpty: Bool { dockedTabs.isEmpty }

    func add(windowController: WindowController, thumbnail: NSImage?) {
        let tab = DockedTab(
            id: UUID(),
            title: windowController.window?.title ?? "Window",
            thumbnail: thumbnail,
            windowController: windowController
        )
        dockedTabs.append(tab)
    }

    func removeTab(id: UUID) -> WindowController? {
        guard let index = dockedTabs.firstIndex(where: { $0.id == id }) else { return nil }
        return dockedTabs.remove(at: index).windowController
    }

    /// Moves a parked tab within the dock, inserting it before the target tab,
    /// or appending when there is no target.
    func moveTab(_ tabID: UUID, before targetTabID: UUID?) {
        guard let sourceIndex = dockedTabs.firstIndex(where: { $0.id == tabID }),
              targetTabID != tabID
        else { return }

        let moved = dockedTabs.remove(at: sourceIndex)

        if let targetTabID,
           let targetIndex = dockedTabs.firstIndex(where: { $0.id == targetTabID }) {
            dockedTabs.insert(moved, at: targetIndex)
        } else {
            dockedTabs.append(moved)
        }
    }

    /// Restores a parked tab as a tab of the main window;
    /// falls back to a standalone window when none is open.
    func extractAsTab(id: UUID) {
        restore(id: id, intoWindow: tabService?.mainWindow)
    }

    /// Restores a parked tab into its own window.
    func extractAsWindow(id: UUID) {
        restore(id: id, intoWindow: nil)
    }

    private func restore(id: UUID, intoWindow targetWindow: NSWindow?) {
        tabService?.restoreDockedTab(id: id, inWindow: targetWindow)
    }
}

// MARK: - Dock panel

@MainActor
final class TabDockPanelController {

    let store: TabDockStore
    private var panel: NSPanel?

    init(store: TabDockStore) {
        self.store = store
    }

    func togglePanel() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        } else {
            let panel = panel ?? makePanel()
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.title = "Tab Dock"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 200, height: 260)
        panel.contentView = NSHostingView(rootView: TabDockView(store: store))
        return panel
    }
}

// MARK: - Dock view

struct TabDockView: View {

    @Bindable var store: TabDockStore
    @State private var dropTargetedTabID: UUID?
    @State private var isStripTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Axis", selection: $store.axis) {
                ForEach(DockAxis.allCases) { axis in
                    Text(axis.rawValue.capitalized).tag(axis)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            dockStrip
                .padding(.horizontal, 8)

            Text("Double-click a card, or drag it onto a window, to extract the tab.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var dockStrip: some View {
        ScrollView(store.axis == .horizontal ? .horizontal : .vertical, showsIndicators: false) {
            store.axis.stackLayout {
                ForEach(store.dockedTabs) { tab in
                    DockedTabCard(
                        tab: tab,
                        axis: store.axis,
                        isDropTarget: dropTargetedTabID == tab.id,
                        onExtractAsTab: { store.extractAsTab(id: tab.id) },
                        onExtractAsWindow: { store.extractAsWindow(id: tab.id) })
                        .draggable(DockTabPayload(tabID: tab.id))
                        .dropDestination(for: DockTabPayload.self) { items, _ in
                            guard let payload = items.first else { return false }
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.moveTab(payload.tabID, before: tab.id)
                            }
                            return true
                        } isTargeted: { targeted in
                            dropTargetedTabID = targeted ? tab.id : (dropTargetedTabID == tab.id ? nil : dropTargetedTabID)
                        }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isStripTargeted ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isStripTargeted ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
        )
        .overlay {
            if store.isEmpty {
                Text("No parked tabs.\nUse Dock ▸ Collect Tab in Dock.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(12)
            }
        }
        .dropDestination(for: DockTabPayload.self) { items, _ in
            guard let payload = items.first else { return false }
            withAnimation(.easeInOut(duration: 0.18)) {
                store.moveTab(payload.tabID, before: nil)
            }
            return true
        } isTargeted: { isStripTargeted = $0 }
    }
}

private struct DockedTabCard: View {

    let tab: TabDockStore.DockedTab
    let axis: DockAxis
    let isDropTarget: Bool
    let onExtractAsTab: () -> Void
    let onExtractAsWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            thumbnail
            Text(tab.title)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
        .frame(width: axis == .horizontal ? 148 : nil)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isDropTarget ? Color.accentColor : Color.secondary.opacity(0.2),
                        lineWidth: isDropTarget ? 2 : 1)
        )
        .onTapGesture(count: 2, perform: onExtractAsTab)
        .contextMenu {
            Button("Restore as Tab", action: onExtractAsTab)
            Button("Restore as New Window", action: onExtractAsWindow)
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = tab.thumbnail {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.secondary.opacity(0.15))
                .frame(height: 72)
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Window snapshot

extension NSWindow {
    /// Renders the window's content offscreen. Call before hiding the window.
    func snapshotImage() -> NSImage? {
        guard let contentView,
              contentView.bounds.width > 0, contentView.bounds.height > 0
        else { return nil }

        let bounds = contentView.bounds
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let cgImage = rep.cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: bounds.size)
    }
}

// MARK: - Extract-by-drop support for document windows

/// Content view of a document window that accepts parked tabs
/// dragged out of the Tab Dock.
final class DockDropView: NSView {

    override func awakeFromNib() {
        super.awakeFromNib()
        // Nib loading happens on the main thread.
        MainActor.assumeIsolated {
            registerForDraggedTypes([.dockedTab])
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasDockTabPayload(sender) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasDockTabPayload(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = dockTabPayload(sender), let window else { return false }
        (window.windowController as? WindowController)?.tabDelegate?
            .restoreDockedTab(id: payload.tabID, inWindow: window)
        return true
    }

    private func hasDockTabPayload(_ sender: NSDraggingInfo) -> Bool {
        dockTabPayload(sender) != nil
    }

    private func dockTabPayload(_ sender: NSDraggingInfo) -> DockTabPayload? {
        guard let data = sender.draggingPasteboard.data(forType: .dockedTab) else { return nil }
        if let payload = try? JSONDecoder().decode(DockTabPayload.self, from: data) {
            return payload
        }
        return try? PropertyListDecoder().decode(DockTabPayload.self, from: data)
    }
}
