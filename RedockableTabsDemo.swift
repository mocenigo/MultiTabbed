// Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import SwiftUI
import UniformTypeIdentifiers

enum DockAxis: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: String { rawValue }

    var stackLayout: AnyLayout {
        switch self {
        case .horizontal: AnyLayout(HStackLayout(spacing: 4))
        case .vertical: AnyLayout(VStackLayout(spacing: 4))
        }
    }
}

struct TabItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    /// Primary-axis extent (width when horizontal, height when vertical).
    var mainSize: CGFloat
    var accent: Color
}

struct TabDock: Identifiable {
    let id: UUID
    var name: String
    var axis: DockAxis
    var tabs: [TabItem]
    var selectedTabID: UUID?
}

struct TabDragPayload: Codable, Transferable {
    let tabID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .redockableTab)
    }
}

extension UTType {
    static let redockableTab = UTType(exportedAs: "com.example.redockable-tab")
}

@Observable
final class DockWorkspace {
    var docks: [TabDock]

    init() {
        let overview = TabItem(id: UUID(), title: "Overview", mainSize: 96, accent: .blue)
        let telemetry = TabItem(id: UUID(), title: "Live Telemetry Stream", mainSize: 176, accent: .green)
        let sql = TabItem(id: UUID(), title: "SQL", mainSize: 64, accent: .orange)
        let inspector = TabItem(id: UUID(), title: "Inspector", mainSize: 58, accent: .purple)
        let console = TabItem(id: UUID(), title: "Build & Runtime Console", mainSize: 108, accent: .pink)

        docks = [
            TabDock(
                id: UUID(),
                name: "Top Horizontal Dock",
                axis: .horizontal,
                tabs: [overview, telemetry, sql],
                selectedTabID: overview.id
            ),
            TabDock(
                id: UUID(),
                name: "Side Vertical Dock",
                axis: .vertical,
                tabs: [inspector, console],
                selectedTabID: inspector.id
            )
        ]
    }

    func moveTab(_ tabID: UUID, toDock targetDockID: UUID, before targetTabID: UUID? = nil) {
        guard let sourceDockIdx = docks.firstIndex(where: { $0.tabs.contains { $0.id == tabID } }),
              let sourceTabIdx = docks[sourceDockIdx].tabs.firstIndex(where: { $0.id == tabID }),
              let targetDockIdx = docks.firstIndex(where: { $0.id == targetDockID }) else {
            return
        }

        if sourceDockIdx == targetDockIdx, targetTabID == tabID {
            return
        }

        let moved = docks[sourceDockIdx].tabs.remove(at: sourceTabIdx)
        if docks[sourceDockIdx].selectedTabID == tabID {
            docks[sourceDockIdx].selectedTabID = docks[sourceDockIdx].tabs.first?.id
        }

        if let targetTabID,
           let insertIdx = docks[targetDockIdx].tabs.firstIndex(where: { $0.id == targetTabID }) {
            docks[targetDockIdx].tabs.insert(moved, at: insertIdx)
        } else {
            docks[targetDockIdx].tabs.append(moved)
        }
        docks[targetDockIdx].selectedTabID = moved.id
    }

    func resizeTab(_ tabID: UUID, to newSize: CGFloat) {
        for dockIdx in docks.indices {
            if let tabIdx = docks[dockIdx].tabs.firstIndex(where: { $0.id == tabID }) {
                docks[dockIdx].tabs[tabIdx].mainSize = min(max(newSize, 44), 320)
                return
            }
        }
    }
}

struct TabStripView: View {
    @Bindable var workspace: DockWorkspace
    let dock: TabDock
    @State private var targetedTabID: UUID?
    @State private var isDockDropTargeted = false

    var body: some View {
        ScrollView(dock.axis == .horizontal ? .horizontal : .vertical, showsIndicators: false) {
            dock.axis.stackLayout {
                ForEach(dock.tabs) { tab in
                    DraggableVariableTab(
                        tab: tab,
                        axis: dock.axis,
                        isSelected: dock.selectedTabID == tab.id,
                        isDropTarget: targetedTabID == tab.id,
                        onSelect: {
                            if let idx = workspace.docks.firstIndex(where: { $0.id == dock.id }) {
                                workspace.docks[idx].selectedTabID = tab.id
                            }
                        },
                        onResize: { updatedSize in
                            workspace.resizeTab(tab.id, to: updatedSize)
                        }
                    )
                    .draggable(TabDragPayload(tabID: tab.id))
                    .dropDestination(for: TabDragPayload.self) { items, _ in
                        guard let payload = items.first else { return false }
                        withAnimation(.snappy(duration: 0.18)) {
                            workspace.moveTab(payload.tabID, toDock: dock.id, before: tab.id)
                        }
                        return true
                    } isTargeted: { targeted in
                        targetedTabID = targeted ? tab.id : (targetedTabID == tab.id ? nil : targetedTabID)
                    }
                }
            }
            .padding(6)
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isDockDropTargeted ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isDockDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
        )
        .dropDestination(for: TabDragPayload.self) { items, _ in
            guard let payload = items.first else { return false }
            withAnimation(.snappy(duration: 0.18)) {
                workspace.moveTab(payload.tabID, toDock: dock.id, before: nil)
            }
            return true
        } isTargeted: { targeted in
            isDockDropTargeted = targeted
        }
    }
}

private struct DraggableVariableTab: View {
    let tab: TabItem
    let axis: DockAxis
    let isSelected: Bool
    let isDropTarget: Bool
    let onSelect: () -> Void
    let onResize: (CGFloat) -> Void

    @State private var dragBaseSize: CGFloat?

    var body: some View {
        ZStack(alignment: axis == .horizontal ? .trailing : .bottom) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tab.accent)
                    .frame(width: 8, height: 8)
                Text(tab.title)
                    .lineLimit(axis == .horizontal ? 1 : 2)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(
                width: axis == .horizontal ? tab.mainSize : 168,
                height: axis == .horizontal ? 32 : tab.mainSize,
                alignment: .leading
            )
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.22) : Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        isDropTarget ? Color.accentColor : (isSelected ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.2)),
                        lineWidth: isDropTarget ? 2 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .onTapGesture(perform: onSelect)

            // Trailing/bottom resize edge handle along the dock's primary axis
            Color.clear
                .frame(
                    width: axis == .horizontal ? 7 : nil,
                    height: axis == .horizontal ? nil : 7
                )
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        (axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let base = dragBaseSize ?? tab.mainSize
                            dragBaseSize = base
                            let delta = axis == .horizontal ? value.translation.width : value.translation.height
                            onResize(base + delta)
                        }
                        .onEnded { _ in
                            dragBaseSize = nil
                        }
                )
        }
    }
}

struct RedockableTabsDemoView: View {
    @State private var workspace = DockWorkspace()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(workspace.docks[0].name).font(.headline)
                    Picker("Axis", selection: $workspace.docks[0].axis) {
                        ForEach(DockAxis.allCases) { axis in
                            Text(axis.rawValue.capitalized).tag(axis)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                TabStripView(workspace: workspace, dock: workspace.docks[0])
                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(workspace.docks[1].name).font(.headline)
                    Picker("Axis", selection: $workspace.docks[1].axis) {
                        ForEach(DockAxis.allCases) { axis in
                            Text(axis.rawValue.capitalized).tag(axis)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                TabStripView(workspace: workspace, dock: workspace.docks[1])
                Spacer()
            }
            .frame(width: 240)
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 380)
    }
}
