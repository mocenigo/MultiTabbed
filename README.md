# Programmatic NSWindow Tabbing

![Swift 6](https://img.shields.io/badge/Swift-6-blue.svg?style=flat)
![License](https://img.shields.io/github/license/mocenigo/MultiTabbed.svg?style=flat)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg?style=flat)

A macOS demo app that shows three things you can build on top of `NSWindow`, none of them needing `NSDocument`:

- **Programmatic window tabs** — creating tabbed windows in code, with one `NSWindowController` per tab.
- **A Tab Dock** — a floating panel that parks windows as miniatures and restores them on demand.
- **Dockable utility windows** — small tool windows that snap into the sides of a document window and tear away again.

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

- Drag one by its header over a document window. The left or right half highlights; release to dock the panel on that side. Panels stack top-down on a side, and any mix of left and right works.
- Drag a docked panel's header away to tear it off into a floating window again. The header's close button (a gray traffic light on the left, title beside it) turns red on hover and hides the window; the menu items bring it back.
- Docked panels belong to their host window: closing or parking the window hides its panels, and they return with it.

## Known issues

Resizing a window with docked utility panels from code — or through accessibility — can bounce back: the window takes the new size, then reverts. A breakpoint trace showed a pending `setFrame` arriving on the next runloop pass, so AppKit's asynchronous frame reconciliation appears to re-assert the old frame. The root cause is unknown. Mouse resizing has not shown this. Start at `DockingContainerView.relayout()` and the container's autoresizing masks in `UtilityDocking.swift`.

## Source layout

| File | Responsibility |
| --- | --- |
| `AppDelegate.swift` | Creates the services, installs the Dock menu, handles menu-bar fallbacks |
| `WindowController.swift` | One per document window; "+" and Dock menu actions |
| `TabService.swift` | Tab creation, window bookkeeping, park/restore |
| `TabDock.swift` | SwiftUI dock panel with parked-window miniatures and drag-and-drop |
| `UtilityDocking.swift` | Utility panels, drag loop, docking container, close buttons |
| `NotificationToken.swift` | NotificationCenter observer token that unsubscribes on dealloc |
| `ViewController.swift` | The document window's content area |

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

### Utility docking — `UtilityDocking.swift`

**`final class UtilityDockingController`** — creates the utility windows and runs their drags:

- `var documentWindows: () -> [NSWindow]` — return your app's windows. Docking picks the visible, unoccluded one under the cursor: tabbed windows share one frame, so occlusion — not just visibility — decides.
- `var documents: [UtilityKind: UtilityDocument]`, `func document(kind:) -> UtilityDocument` — fetch, creating on first use.
- `func toggle(kind:)` — show or hide a floating utility; when docked, tears it away first, then hides it.
- `func showAllInitially()` — cascade all panels near the top right of the main screen; call at launch.
- `func beginDraggingUtility(_:)` — runs the custom drag loop: moves the panel, tears a docked panel away after a 10 pt threshold, highlights the target window's side, docks on release.
- `func dock(_:inWindow:side:)` / `func tearAway(_:)` — move a document between its host window and its floating panel.

**`final class UtilityDocument`** — one utility: its `floatingPanel` (borderless `NSPanel`, floating level) and its `panelView` — the same view instance hosted by the panel while floating and by the host window while docked — plus `panelHeight`, the height used when stacking docked panels. Callbacks: `requestDrag`, `requestClose`.

**`enum UtilityKind: Int, CaseIterable`** — `.toolbox`, `.inspector`, `.snippets`, each with `title`, `buttonTitles`, and `panelWidth` (220 pt). The raw values match the Dock menu item tags.

**`final class UtilityPanelView: NSView`** — the panel body: a header (title beside `UtilityCloseButton`, a gray traffic light that turns red on hover, dims and grows while pressed, and keeps its hover state across app activation changes) above `bodyView` (buttons, a status label, and an `onButtonTapped` callback). `setDockedLayout(_:)` switches between states: no border while floating (the shadow defines the edge, like a standard window), a 1 pt separator border while docked.

**`final class DockingContainerView: NSView`** — swapped in as the host window's content view while any panel is docked. It positions the original content between left and right panel columns — each column one `panelWidth` wide, panels stacked top-down at their preferred heights — with 1 pt divider views against the content. `insert(_:at:)` and `remove(_:)` manage membership; when the last panel leaves, the original content view is restored. The host window's `willClose` notification tears docked panels away first, so panels never die with their host.

### Observers — `NotificationToken.swift`

**`final class NotificationToken`** — wraps a block-based notification observer and unregisters it in `deinit`. `NotificationCenter.observe(name:object:queue:using:)` returns one; the services hold these to watch for window closes.

## Building

macOS 14 or later. From the command line:

    xcodebuild -project MultiTabbed.xcodeproj -scheme MultiTabbed -configuration Debug build

or open `MultiTabbed.xcodeproj` in Xcode and run. Signing is ad-hoc, so no developer account is needed.

## License

Copyright © 2019 Christian Tietze, © 2026 Roberto Avanzi. Distributed under the MIT License.
