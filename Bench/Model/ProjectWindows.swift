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
    /// Brings the main window to the front, reopening it if it was closed.
    static func bringForward() {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == id }), window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            open?()
        }
    }
}

extension EnvironmentValues {
    /// The project whose own window this view is in, or nil in the main
    /// window. Views that work in both ask the store for their window's
    /// right panel and popovers with it.
    @Entry var projectWindowID: UUID?
}
