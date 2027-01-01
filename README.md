# Programmatic NSWindow Tabbing

![Swift 6](https://img.shields.io/badge/Swift-6-blue.svg?style=flat)
![License](https://img.shields.io/github/license/mocenigo/MultiTabbed.svg?style=flat)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg?style=flat)

[![Demo: utility palettes docked around the document viewport — click to play (59 s, no audio)](example.png)](https://cdn.jsdelivr.net/gh/mocenigo/MultiTabbed@master/example.mp4)

A macOS demo app that shows three things you can build on top of `NSWindow`, none of them needing `NSDocument`:

- **Programmatic window tabs** — creating tabbed windows in code, with one `NSWindowController` per tab.
- **A Tab Dock** — a floating panel that parks windows as miniatures and restores them on demand.
- **Dockable utility windows** — small tool windows that dock on all four sides of a document window — left and right columns, top and bottom rows — and tear away again.

## Programmatic window tabs

The window's "+" button and the menu-bar fallback both create a `WindowController` from the storyboard and insert its window with `NSWindow.addTabbedWindow(_:ordered:)`. The difficulty this repo demonstrates: every tab needs a `NSWindowController` that stays alive to answer main menu actions. Drop the controller, and the "+" button breaks for all but the initial tab. `TabService` keeps the controllers in `managedWindows` and unsubscribes when a window closes.

- Checkout the `shared-window-controller` tag to see how to re-use a single `NSWindowController` for all tabs as [per my experimental blog post](https://christiantietze.de/posts/2019/07/nswindow-tabbing-single-nswindowcontroller/). Don't use this in production, though.
- Checkout the `multiple-window-controllers` tag or the current `master` branch to see how to manage `NSWindowController`s for your tabs. I [wrote about this production-ready approach, too](https://christiantietze.de/posts/2019/07/nswindow-tabbing-multiple-nswindowcontroller/).

## Tab Dock

The Tab Dock (Dock ▸ Toggle Tab Dock, ⇧⌘D) is a floating panel that collects parked windows:

- **Collect Tab in Dock** (⌘D) parks the key window: it leaves its tab group, hides, and appears in the dock as a miniature of its content.
- Reorder parked miniatures by dragging. Double-click one to restore it as a tab of the main window, or drag it onto any document window to insert it there. The context menu offers "Restore as Tab" and "Restore as New Window".
- When every window is closed but tabs remain parked, the "+"-action fallback restores the first parked tab instead of opening a new window.

## Utility window docking

Three floating utility windows — Toolbox (⌘1), Inspector (⌘2), and Snippets (⌘3) — each carry buttons you can click:

- Drag one by its header over a document window. The nearest edge's stripe — any of the four sides, per side programmable (220 pt by default), and never covering the whole window — highlights; release to dock the panel on that side. Corners resolve deterministically: the nearest window edge wins, ties break left, right, top, bottom. A side that already carries a docked palette chain shows the dock itself as its drop region — the highlight matches its thickness. Columns stack their palettes top-down; rows stack them side by side, hugging the window's edge between the columns and inset past a docked column's divider grab strip. A drop above a docked column palette's vertical midline inserts the new palette above it, below the midline below it — rows transpose this around a row palette's horizontal midline; a row-docked palette tears away at the width the row's seams shaped it to. While the drag hovers a docked column or row, the stack opens a live gap at the landing slot — the palettes from the slot down make way, like native tabs — and the drop lands in it; leaving the dock closes the gap. (A palette torn out and re-docked comes back at least at its natural size; a seam-squeezed docked size does not survive the trip.) A drop needs a real drag: a plain click never docks. A disabled side refuses drops and programmatic docks; panels already docked there stay and keep working.
- Drag a docked panel's header away to tear it off into a floating window again. The header's close button (a gray traffic light on the left, title beside it) turns red on hover and hides the window; the menu items bring it back.
- Docked panels belong to their host window: closing it tears them away and hides them — the Dock menu brings them back — while parking a tab keeps its panels docked; they return when the tab is restored.
- A docked palette carries a chevron between the close button and the title: `⌄` while shown, `›` while collapsed to its header. Click it to collapse or expand; dragging a collapsed palette away first expands it, and a floating palette has no chevron.
- The boundary between two stacked docked palettes is a seam: drag it to resize the palette above and move the stack below — the moved palettes keep their sizes, capping bottom-up at the window's bottom and restoring live while the seam moves back; the growth stops where even the moved palettes' minimums could not fit and never pulls the anchor below its gesture-start height — in a chain already past the window's bottom, growth pins there; while the chain fits, the palettes above the seam are never touched. A seam whose palette above is collapsed is inert; a seam whose palette below is collapsed still moves the collapsed palette along at its header height. To squeeze the bottom-most palette, push it to the window's bottom first, then keep dragging.
- When a docked palette's height grows — an uncollapse, a new palette inserted, the window shrinking — the other palettes give the growth back from the bottom up among themselves (the ones below the growth first, then the ones above; the grown palette never gives), each only down to its minimum (44 pt, or its header while collapsed), so the bottom of the stack stays inside the window. Only when even the minimums overflow does the bottom extend past the window; squeezed heights are never auto-restored afterwards.
- A floating palette resizes vertically through its bottom edge and horizontally through its left and right edges. A docked column resizes through the divider between the column and the content, and the bottom-most palette of a column resizes vertically through its bottom edge. A palette keeps the width it was resized to when it docks: the column grows to fit it, never past what the window holds.
- Content taller than the palette scrolls: the body sits in a scroll view whose scroller follows the system's *Appearance ▸ Show scroll bars* setting.
- The carving order decides how columns and rows share the window, application-wide (`carvingOrder`, `setCarvingOrder(_:)`; Dock ▸ Toggle Carving Order in the demo): *sides first* (the default) keeps the left and right columns full-height while the top and bottom rows live between them; *top-bottom first* transposes it — the rows span the window's full width and the columns live between the rows.
- A document window can carry a status bar (View ▸ Show Status Bar, per window, hidden by default): a 24 pt strip along the window's bottom edge showing the docking summary — which sides hold how many docked palettes, updated on every membership change. The bottom dock sits above the bar and rides up and down as the bar is shown or hidden; the left and right docks end at the bar's top edge.
- The dividers between the docks and the content — and between adjacent docks — are double lines by default: two hairlines with a colored channel (the bore) between them; `setDividerBore(color:width:)` sets the channel's color (default the window background color) and width. Where two dividers meet, the inner line stops short of the crossing and the perpendicular full-length line owns it, so the lines read as joined pipes rather than intersecting strokes. An application-wide switch (`setDividerStyle(.singleLine)`, View ▸ Use Single-Line Dividers in the demo) draws one hairline instead: its thickness (`dividerLineWidth`, 1 pt) and the spacing it leaves around the docked palettes (`dividerSpacing`, 8 pt) are application-global knobs, and in this style the empty strips become the resize regions — the gap between two adjacent docked palettes, the strip between a palette and the separator (also just over the line), and the line-facing edge of the outermost palette resize their dock, with no handles needed. The grip pills on the dividers are optional in the double-line style (View ▸ Show Divider Handles toggles `dividerHandlesVisible`, default on; the single-line style never draws them). Between two docked palettes inside the same dock the separator stays a single line with a handle in both styles — the double line separates only the docks from each other and from the content. The demo's View menu carries preset submenus for the three knobs: Double-Line Separation (1/2/4/8 pt), Single-Line Spacing (4/8/12/16 pt), and Single-Line Line Width (1/2/3 pt).

## Known issues

Resizing a window with docked utility panels from code — or through accessibility — used to bounce back under the pre-redesign manual layout (`relayout()`); the constraint-chain rewrite replaced that machinery, and whether the bounce survives it is unverified. Mouse resizing never showed it. If it reappears, start at the palette chain and the container's structural pins in `UtilityDockingLayout.swift`, and at AppKit's frame reconciliation (`NSWindow`'s `_changeWindowFrameFromConstraintsIfNecessary`).

## Source layout

| File | Responsibility |
| --- | --- |
| `AppDelegate.swift` | Creates the services, installs the Dock menu, handles menu-bar fallbacks |
| `WindowController.swift` | One per document window; "+" and Dock menu actions |
| `TabService.swift` | Tab creation, window bookkeeping, park/restore |
| `TabDock.swift` | SwiftUI dock panel with parked-window miniatures and drag-and-drop |
| `UtilityDockingDocument.swift` | Utility kinds and the dock/float/collapse state machine |
| `UtilityPaletteView.swift` | The palette: header, close button, chevron, scrollable body, floating resize grips |
| `UtilityDockingLayout.swift` | Docking container, columns, seam/bottom/column dividers, landing highlight |
| `UtilityDockingController.swift` | Drag sessions, landing stripes, dock and tear-away transitions |
| `NotificationToken.swift` | NotificationCenter observer token that unsubscribes on dealloc |
| `ViewController.swift` | The document window's content area |
| `WindowRootView.swift` | The document window's root view: content area plus the per-window status bar |

## API reference

All types run on the main actor. Three objects carry the integration; an app delegate wires them like this:

    let dockStore = TabDockStore()                                  // owned here: outlives the tab service
    tabService = TabService(initialWindowController: windowController, dockStore: dockStore)
    dockPanelController = TabDockPanelController(store: dockStore)
    utilityDocking = UtilityDockingController()
    utilityDocking.documentWindows = { [weak self] in /* your NSWindows here */ }

### Tabbing — `WindowController.swift`, `TabService.swift`

**`protocol TabDelegate`** — the route from a document window to the service behind it:

- `createTab(newWindowController:inWindow:ordered:)` — insert a new tab into a window.
- `collectInDock(windowController:)` — park the window's tab in the Tab Dock.
- `restoreDockedTab(id:inWindow:)` — extract a parked tab into a window, or as its own window when the target is `nil`.

**`class WindowController: NSWindowController`** — one instance stays alive per tab, or the "+" button breaks:

- `static func create() -> WindowController` — instantiates from the `WindowController` storyboard.
- `var tabDelegate: TabDelegate?` — weak; the service sets it when it registers the window.
- `newWindowForTab(_:)` — the window's "+" action; creates the next tab through `tabDelegate`.
- `collectTabInDock(_:)` — the Dock menu's park action.
- `inspectWindowHierarchy()` — prints the tab group to the console; demo aid.

**`class TabService: TabDelegate`** — owns the live windows and the park/restore transitions:

- `init(initialWindowController:dockStore:)` — registers the first window and connects the dock store.
- `var managedWindows: [ManagedWindow]` — one entry per live window: the controller (strong reference), the window, and a close subscription. The `WindowController` in an entry keeps the tab's actions working.
- `var mainWindow: NSWindow?` — the main window, falling back to the first managed one.
- `func createTab(newWindowController:inWindow:ordered:)` — registers the controller, then calls `window.addTabbedWindow(_:ordered:)` and makes the tab key.
- `func collectInDock(windowController:)` — snapshots the window, drops its management entry, detaches it from its tab group, hides it, and parks it in the dock store.
- `func restoreDockedTab(id:inWindow:)` — takes the controller back from the store and inserts it as a tab of the target window, or shows it standalone.

### Tab Dock — `TabDock.swift`

**`final class TabDockStore`** (SwiftUI `@Observable`) — the parked tabs. Keep it in the app delegate so it outlives tab-service replacement:

- `struct DockedTab` — `id: UUID`, `title: String`, `thumbnail: NSImage?`, and the retained `windowController`.
- `var dockedTabs: [DockedTab]`, `var isEmpty: Bool`.
- `func add(windowController:thumbnail:)` — park a tab.
- `func removeTab(id:) -> WindowController?` — unpark, returning the controller.
- `func moveTab(_:before:)` — reorder within the dock; `nil` appends.
- `func extractAsTab(id:)` / `func extractAsWindow(id:)` — restore through the connected `tabService`.
- `var axis: DockAxis` — `.horizontal` or `.vertical` card layout; the dock panel's picker binds to it.

**`final class TabDockPanelController`** — `init(store:)`, then `togglePanel()`; hosts `TabDockView` in a floating, non-activating `NSPanel`.

**`struct DockTabPayload`** — the drag payload: `tabID: UUID`, `Codable` and `Transferable` over the custom `UTType.dockedTab` (`de.christiantietze.multitabbed.docked-tab`).

**`final class DockDropView: NSView`** — the document window's content view (assigned in the storyboard): accepts dock-card drops and calls `restoreDockedTab(id:inWindow:)` on the receiving window.

**`extension NSWindow`** — `snapshotImage() -> NSImage?` renders the content view offscreen; call it before hiding a window you are about to park.

### Utility docking — `UtilityDockingDocument.swift`, `UtilityPaletteView.swift`, `UtilityDockingLayout.swift`, `UtilityDockingController.swift`

The layout is constraint-driven with one owner per dimension: a floating palette owns its width (a required constraint the panel window follows) and its panel window owns the height; a docked palette owns its height (priority 999) and its column owns the width (the palette's width constraint yields at 250) — rows transpose the two roles for top and bottom docks. Ownership transfers are priority flips only, and the constraints' constants carry the shaped sizes across transfers. Two invariants protect the host window: nothing in the tree may demand a window-frame change (the container is the content view with `translatesAutoresizingMaskIntoConstraints` on, and a column's palette chain hangs from the column top, never pinned to its bottom), and a palette adopted into a tree always gets `translatesAutoresizingMaskIntoConstraints = false` first (see `DockingContainerView.insert` — AppKit leaves it on after panel `contentView` assignments, and the autoresizing constraints it would then synthesize can collapse the host window).

**`final class UtilityDockingController`** — creates the utility windows and runs their drags:

- `var documentWindows: () -> [NSWindow]` — return your app's windows. Docking picks the visible, unoccluded one under the cursor, frontmost first: tabbed windows share one frame, so occlusion — not just visibility — decides.
- `struct DockingRegion` — one side's configuration, one per side (left, right, top, bottom): `isEnabled` (default true) and `landingWidth` (default 220, validated to a finite width of at least 20). Each column stripe caps at (window width − 40) / 2, so two opposite stripes always leave a 40 pt band mid-window; a side carrying a docked palette chain is its dock — the drop region and the highlight match the dock's thickness — and when a dock and the opposite stripe would jointly cover the window, the dock keeps its region while the stripe yields (in the extreme of two nearly window-wide docks, the narrower side's region can sit inside its own dock, but the layout never conflicts).
- `func region(for:) -> DockingRegion` / `func setRegion(_:for:)` — read and configure a side. A disabled side gets no drop target and no highlight, and `dock(_:inWindow:side:)` refuses it (debug builds trap the misuse); panels already docked there stay and keep working (chevron, seams, dividers, tear-away).
- `var landingWidth: CGFloat` — convenience for the two column sides' stripe widths: reads the left side's, writes left and right. Default 220. The top and bottom depths are per-side by design — set them through `setRegion(_:for:)`.
- `var documents: [UtilityKind: UtilityDocument]`, `func document(kind:) -> UtilityDocument` — fetch, creating on first use.
- `func toggle(kind:)` — show or hide a floating utility; when docked, tears it away first, then hides it.
- `func showAllInitially()` — cascade all panels near the top right of the main screen; call at launch.
- `func beginDraggingUtility(_:)` — runs the custom drag loop: moves the panel, un-collapses and tears a docked palette away after a 10 pt threshold, highlights the target window's stripe, docks on release. A drop counts only after a real drag — a plain click never docks.
- `func dock(_:inWindow:side:at:)` / `func tearAway(_:)` — move a document between its host window and its floating panel; `dock` refuses a disabled side (see `DockingRegion`; debug builds trap the misuse) and takes the stack index — a drop derives it from the palette whose midline it crossed, `at:` nil appends at the end. `tearAway` reappears at a deliberate size: at least the content width and the natural height, keeping the sizes the user shaped — never a stale saved frame.
- `func toggleCollapse(_:)` — the chevron action: collapses a docked palette to its header or expands it back; the column restacks itself and refits so the other palettes give the grown height back.
- `var carvingOrder: DockingCarvingOrder` / `func setCarvingOrder(_:)` — which docks span the window's full axis: `.sidesFirst` (the default) keeps the left and right columns full-height with the top and bottom rows between them; `.topBottomFirst` transposes it. Application-wide.
- `var dividerStyle: DockingDividerStyle` / `func setDividerStyle(_:)` — `.doubleLine` (the default) or `.singleLine`, application-wide. Switching preserves the members' thicknesses; the bands shift by the overhead difference.
- `var dividerSpacing: CGFloat` / `func setDividerSpacing(_:)` — the single-line style's spacing around the docked palettes (default 8; non-finite values are ignored, negatives clamp to 0).
- `var dividerLineWidth: CGFloat` / `func setDividerLineWidth(_:)` — the single-line style's hairline thickness (default 1, same clamping).
- `var dividerBoreColor: NSColor`, `var dividerBoreWidth: CGFloat`, `func setDividerBore(color:width:)` — the double-line channel's color (default the window background color) and width (default 1).
- `var dividerHandlesVisible: Bool` / `func setDividerHandlesVisible(_:)` — the grip pills on the seams and the bottom handle (default true; the single-line style never draws them).
- `func setStatusBarVisible(_:in:)` / `func statusBarVisible(in:)` — the per-window status bar (hidden by default); `func dockingSummary(in:)` is the text the bar shows.

**`final class UtilityDocument`** — one utility: its `floatingPanel` (borderless `NSPanel`, floating level) and its `panelView` — the same view instance hosted by the panel while floating and by the host window while docked — plus `contentWidth` (the palette's content-driven natural width), `currentWidth` (the width it currently has; horizontal resizes change it, and a column adopts it as a lower bound when the palette docks), `panelHeight` (preferred), `isDocked`, `isCollapsed`, and the `requestDrag`, `requestClose`, and `requestToggleCollapse` callbacks. `markDocked()` / `markFloating()` switch states; floating always clears the collapse, and `setCollapsed(_:)` keeps the expanded height in the panel view's `expandedHeight` while collapsed. `setCollapsed(_:)` is the raw transition: the chevron path (`toggleCollapse(_:)`) additionally refits the column, so a caller that expands a docked palette through `setCollapsed` directly owns the refit.

**`enum UtilityKind: Int, CaseIterable`** — `.toolbox`, `.inspector`, `.snippets`, each with `title` and `buttonTitles`. The raw values match the Dock menu item tags.

**`final class UtilityPanelView: NSView`** — the palette: a header (title beside `UtilityCloseButton`, a gray traffic light that turns red on hover, dims and grows while pressed, and keeps its hover state across app activation changes, and `UtilityChevronButton` between them, drawn only while docked) above the scrollable `bodyView`. `contentWidth` is the palette's content-driven width; `heightConstant` / `widthConstant` read and write the size constraints' constants (the shaped sizes; collapse, seams, and grips write them); `expandedHeight` is the height a collapse restores; `headerExtent` (30 pt) is the collapsed height; `naturalSize` is the size with the content shown in full. `setDockedLayout(_:)` flips the priority ladder and the border (none while floating — the shadow defines the edge, like a standard window; a 1 pt separator while docked) and slides the title beside the chevron; `applyCollapse(_:)` hides the scroll view, deactivates its pins (the one sanctioned activation switch: a header-only palette must carry no height demands), and flips the chevron. The resize grips — the bottom edge and, while floating, the side edges — claim their regions in `hitTest(_:)`, so the body's edge-to-edge controls cannot swallow them; docked palettes have no grips and resize through the column's dividers.

**`final class UtilityChevronButton: NSButton`** — the header's collapse chevron: `⌄` while expanded, `›` while collapsed (`isCollapsed`), first-click friendly like the close button.

**`final class PaletteDividerView: NSView`** — one view, two roles, both writing the palettes' height constants: between two stacked docked palettes (`above:below:`) it is the seam — dragging resizes the palette above and moves the stack below at their gesture-start sizes, capping them bottom-up at the window's floor (the growth stops where even the below minimums could not fit and never pulls the anchor below its gesture-start height, pinning there in a chain already past the floor; while the chain fits, the palettes above the seam are never touched); inert while the palette above is collapsed — a seam whose palette below is collapsed still drags, the collapsed header riding along; below a column's last palette (`below: nil`) it is the bottom handle — dragging grows the palette into the free space below it, never past the column's floor, inert while that palette is collapsed. A centered grip pill and the resize-up-down cursor on hover.

**`final class ColumnDividerView: NSView`** — the draggable separator between a docked column and the document content: a 1 pt line with an 8 pt grab strip on the content side; dragging resizes the column (never below its widest palette's `currentWidth`, at least 120 pt; the content keeps a 200 pt strip when the window has room, and the column never demands more than the window holds).

**`final class PaletteColumnView: NSView`** — a flipped host for a column's palettes and dividers; frames read top-down.

**`final class ZoneHighlightView: NSView`** — the drop-region overlay drawn on the target window's content view while a drag carries a live drop target; the controller feeds it the side's effective width (its stripe, or the docked column's width when wider).

**`func eventMouseLocation(_:) -> NSPoint`** — a dequeued event's own global mouse location in AppKit coordinates. All manual drag loops follow it instead of the live cursor (`NSEvent.mouseLocation`), which may already be elsewhere when a queued event is processed.

**`final class DockingContainerView: NSView`** — swapped in as the host window's content view while any panel is docked, with `translatesAutoresizingMaskIntoConstraints` on so it follows the window and nothing in it can demand a frame change. It positions the original content between the left and right `PaletteColumnView`s and the top and bottom palette rows, with the dividers at their edges — the carving order decides which docks span the window's full axis and which live between the others; each column's width is a constraint (`columnWidth(for:)`; `setColumnWidth(_:for:)` is the divider's adjustment). `insert(_:inColumn:at:)` adopts a palette at the given stack index — `insertionIndex(at:in:)` derives it from a drop: above the first palette whose midline lies below the drop point — clearing its `translatesAutoresizingMaskIntoConstraints` first, pinning it into its column's top-down chain, and growing the column to the newcomer's `currentWidth`; `remove(_:)` rebuilds the chain and zeroes an emptied column. `showInsertionGap(at:in:gapHeight:)` opens (or moves) the live "make way" preview while a palette is dragged over a column: the panel at the index — or the bottom handle, for the end slot — and the stack below it shift down by the slot height; `hideInsertionGap()` restores the resting layout exactly. Constant writes only, from a drag's event context; the midlines `insertionIndex` reads are live, so an open gap stays over its own slot instead of chasing the cursor. The chain is rebuilt from event contexts only (dock, undock): palettes pinned top-down, a seam divider on every boundary, one bottom handle below the last palette, and nothing pinned to the column's bottom. `deactivateConstraints()` removes every pin the container installed; the controller calls it before discarding the container, because the engine keeps active constraints alive for views that left the hierarchy. `fitColumn(for:excluding:)` refits a column after a palette's height changed: the other palettes give the growth back bottom-up among themselves (the ones below the change first, then the ones above; the excluded palette never gives), each only down to its minimum (44 pt, or the header while collapsed), so the bottom handle stays inside the viewport; a `nil` anchor (a window resize) asks every palette, and when even the minimums overflow the chain keeps its heights — nothing demands a frame change. `seamDragStartHeights(above:)` snapshots the heights a seam drag starts from, and `applySeamDrag(above:toHeight:restoring:)` applies the drag: the palette above the seam resizes (clamped so the drag never pushes the chain past the floor) while the stack below rides along at its gesture-start sizes, capping bottom-up at the floor and restoring live. `side(of:)` reports the column a palette is docked in. When the last panel leaves, the original content view is restored. The host window's `willClose` notification tears docked panels away first, so panels never die with their host.

**`final class WindowRootView: NSView`** — the document window's root view: a `contentArea` that hosts the docking container while palettes are docked (the plain content view otherwise) and the `statusBar` — a 24 pt `StatusBarView` strip along the window's bottom edge with the docking-summary label. `adoptContent(_:)` swaps the content area's tenant; `setStatusBarVisible(_:)` shows or hides the bar, and the docking controller pushes the summary text on every membership change, so the label is current whether the bar is visible or not. The bottom dock sits above the bar and the side docks end at its top edge.

### Observers — `NotificationToken.swift`

**`final class NotificationToken`** — wraps a block-based notification observer and unregisters it in `deinit`. `NotificationCenter.observe(name:object:queue:using:)` returns one; the services hold these to watch for window closes.

## Building

macOS 14 or later. From the command line:

    xcodebuild -project MultiTabbed.xcodeproj -scheme MultiTabbed -configuration Debug build

or open `MultiTabbed.xcodeproj` in Xcode and run. Signing is ad-hoc, so no developer account is needed.

## License

Copyright © 2019 Christian Tietze, © 2026 Roberto Avanzi. Distributed under the MIT License.
