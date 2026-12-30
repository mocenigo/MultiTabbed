//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//  Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import Cocoa

/// Route from a document window to the service that manages its tabs
/// and docked utility panels.
@MainActor
protocol TabDelegate: AnyObject {
    func createTab(newWindowController: WindowController,
                   inWindow window: NSWindow,
                   ordered orderingMode: NSWindow.OrderingMode)
    func collectInDock(windowController: WindowController)
    func restoreDockedTab(id: UUID, inWindow targetWindow: NSWindow?)
}

/// A document window's controller. One stays alive per tab so the "+"
/// button and the Dock menu actions keep working.
class WindowController: NSWindowController {

    /// Number of windows created so far, used for demo window titles.
    private static var count = 0

    /// Instantiates the initial window controller from the storyboard.
    static func create() -> WindowController {
        let windowStoryboard = NSStoryboard(name: "WindowController", bundle: nil)
        return windowStoryboard.instantiateInitialController() as! WindowController
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        Self.count += 1
        self.window!.title = "Window #\(Self.count)"
    }

    weak var tabDelegate: TabDelegate?

    /// The window's "+" action: creates and inserts the next tab.
    override func newWindowForTab(_ sender: Any?) {

        guard let window = self.window else { preconditionFailure("Expected window to be loaded") }
        guard let tabDelegate = self.tabDelegate else { return }

        tabDelegate.createTab(newWindowController: WindowController.create(),
                              inWindow: window,
                              ordered: .above)

        inspectWindowHierarchy()
    }

    /// Menu bar action: parks the window of this controller in the Tab Dock.
    @IBAction func collectTabInDock(_ sender: Any?) {

        guard let tabDelegate = self.tabDelegate else { return }

        tabDelegate.collectInDock(windowController: self)
    }

    /// Prints the tab group to the console for demo purposes.
    func inspectWindowHierarchy() {
        let rootWindow = self.window!
        print("Root window", rootWindow, rootWindow.title, "has tabs:")
        rootWindow.tabbedWindows?.forEach { window in
            print("- ", window, window.title, "isKey =", window.isKeyWindow, ", isMain =", window.isMainWindow, " at ", window.frame)
        }
    }
}
