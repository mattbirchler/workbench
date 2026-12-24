import AppKit
import SwiftUI

/// How a project's own window is set up. Each has its own right panel
/// and Past Sessions popover; the main window's are the store's.
struct ProjectWindowState: Equatable {
    var showsChanges = true
    var showsHistory = false
}

/// A project in a window of its own, beside the main window: its tabs and
/// right panel, without the sidebar. For keeping one project on screen
/// while you work in another. `AppStore.windowed` says which projects
/// have one; this opens and closes the windows themselves, from places
/// with no SwiftUI scene around them. The app's commands fill `open` and
/// `dismiss` in, as they do for `MainWindow`.
enum ProjectWindows {
    /// The scene's id. Each window's `NSWindow` identifier starts with it.
    static let id = "project"
    static var open: ((UUID) -> Void)?
    static var dismiss: ((UUID) -> Void)?

    /// Opens a project's window, or brings it to the front.
    static func show(_ projectID: UUID) {
        if let window = window(for: projectID) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            open?(projectID)
        }
    }

    static func close(_ projectID: UUID) {
        if let window = window(for: projectID) { window.close() } else { dismiss?(projectID) }
    }

    /// Each window's view says which it's in (see `ProjectWindowTracker`),
    /// since SwiftUI's own identifiers for them aren't ours to read.
    private static var windows: [UUID: WeakWindow] = [:]
    private struct WeakWindow { weak var window: NSWindow? }

    static func window(for projectID: UUID) -> NSWindow? { windows[projectID]?.window }

    static func note(_ window: NSWindow?, for projectID: UUID) {
        if let window { windows[projectID] = WeakWindow(window: window) } else { windows[projectID] = nil }
    }
}

extension MainWindow {
    static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == id } }

    /// Whether a click on the Dock icon has to bring the main window back.
    /// Minimized, it always does: the Dock leaves it there while anything
    /// else is on screen, and might pick another window when nothing is.
    /// Closed, only when something else is on screen: SwiftUI does it otherwise.
    static func needsReopening(_ window: NSWindow?, hasVisibleWindows: Bool) -> Bool {
        if let window, window.isMiniaturized { return true }
        return hasVisibleWindows && window?.isVisible != true
    }

    /// Brings the main window to the front, reopening it if it was closed.
    static func bringForward() {
        if let window, window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            open?()
        }
    }
}

/// The windows the app adds to its Dock icon's menu.
enum DockMenu {
    /// Open or minimized windows that AppKit doesn't list there itself. A
    /// project's own window it does.
    static func unlisted(_ windows: [NSWindow]) -> [NSWindow] {
        windows.filter { window in
            window.isExcludedFromWindowsMenu && !(window is NSPanel) && !title(of: window).isEmpty
                && window.styleMask.contains(.titled) && (window.isVisible || window.isMiniaturized)
        }
    }

    /// The main window goes by the name it has in the Window menu. Its own
    /// title is the project or page it's showing.
    static func title(of window: NSWindow) -> String {
        window.identifier?.rawValue == MainWindow.id ? "Workbench" : window.title
    }
}

extension EnvironmentValues {
    /// The project whose own window this view is in, or nil in the main
    /// window. Views that work in both ask the store for their window's
    /// right panel and popovers with it.
    @Entry var projectWindowID: UUID?
}
