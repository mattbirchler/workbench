import AppKit
import Testing
@testable import Bench

/// Getting the main window back from the Dock (BIR-722, BIR-729).
@MainActor
struct MainWindowTests {
    /// A window that says it's on screen or minimized without being shown.
    private final class StandIn: NSWindow {
        var shown = false
        var minimized = false
        override var isVisible: Bool { shown }
        override var isMiniaturized: Bool { minimized }
    }

    private func window(_ id: String, title: String = "Window", shown: Bool = false, minimized: Bool = false, unlisted: Bool = true) -> StandIn {
        let window = StandIn(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(id)
        window.title = title
        window.isExcludedFromWindowsMenu = unlisted
        window.shown = shown
        window.minimized = minimized
        return window
    }

    @Test func aDockClickRestoresAMinimizedMainWindow() {
        let main = window(MainWindow.id, minimized: true)
        #expect(MainWindow.needsReopening(main, hasVisibleWindows: true))
        #expect(MainWindow.needsReopening(main, hasVisibleWindows: false))
    }

    @Test func aDockClickReopensAClosedMainWindowBesideAnother() {
        #expect(MainWindow.needsReopening(window(MainWindow.id), hasVisibleWindows: true))
        #expect(MainWindow.needsReopening(nil, hasVisibleWindows: true))
        // SwiftUI reopens it by itself.
        #expect(!MainWindow.needsReopening(nil, hasVisibleWindows: false))
    }

    @Test func aDockClickLeavesAMainWindowOnScreenAlone() {
        #expect(!MainWindow.needsReopening(window(MainWindow.id, shown: true), hasVisibleWindows: true))
    }

    @Test func theDockMenuAddsOnlyTheWindowsTheSystemLeavesOut() {
        let main = window(MainWindow.id, title: "Docs Site", minimized: true)
        let feedback = window("feedback", title: "Send Feedback", shown: true)
        let closed = window("whats-new", title: "What's New")
        let project = window("project-AppWindow-1", title: "Storefront", shown: true, unlisted: false)
        let listed = DockMenu.unlisted([main, feedback, closed, project])
        #expect(listed == [main, feedback])
        #expect(listed.map(DockMenu.title) == ["Workbench", "Send Feedback"])
    }
}
