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

## Building

macOS 14 or later. From the command line:

    xcodebuild -project MultiTabbed.xcodeproj -scheme MultiTabbed -configuration Debug build

or open `MultiTabbed.xcodeproj` in Xcode and run. Signing is ad-hoc, so no developer account is needed.

## License

Copyright © 2019 Christian Tietze, © 2026 Roberto Avanzi. Distributed under the MIT License.
