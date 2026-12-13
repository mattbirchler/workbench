import AppKit
import SwiftUI
import Testing
@testable import Bench

/// The right panel tucks away below 1000 points and the sidebar collapses
/// below 720, by the window's width, not the width of what's in it.
@MainActor
struct FitWindowTests {
    private func store() throws -> AppStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return AppStore(fileURL: folder.appendingPathComponent("state.json"))
    }

    // MARK: The breakpoints

    @Test func narrowWindowHidesThePanelAndWideningBringsItBack() throws {
        let store = try store()
        store.fitWindow(width: 1400)
        #expect(store.showsChanges)
        store.fitWindow(width: 999)
        #expect(!store.showsChanges)
        #expect(store.sidebarVisibility == .all)
        store.fitWindow(width: 1000)
        #expect(store.showsChanges)
    }

    @Test func aWindowThatOpensNarrowStartsWithThePanelHidden() throws {
        let store = try store()
        store.fitWindow(width: 860)
        #expect(!store.showsChanges)
        #expect(store.sidebarVisibility == .all)
    }

    @Test func aPanelOpenedInANarrowWindowStaysOpen() throws {
        let store = try store()
        store.fitWindow(width: 860)
        store.showsChanges = true
        store.fitWindow(width: 850)
        #expect(store.showsChanges)
        // It was your choice, so widening and narrowing again hides it
        // as it would any open panel, and brings it back.
        store.fitWindow(width: 1200)
        #expect(store.showsChanges)
        store.fitWindow(width: 900)
        #expect(!store.showsChanges)
    }

    @Test func aPanelYouHidStaysHiddenWhenTheWindowWidens() throws {
        let store = try store()
        store.fitWindow(width: 1400)
        store.showsChanges = false
        store.fitWindow(width: 900)
        store.fitWindow(width: 1400)
        #expect(!store.showsChanges)
    }

    @Test func narrowerStillCollapsesTheSidebarAndWideningBringsItBack() throws {
        let store = try store()
        store.fitWindow(width: 1400)
        store.fitWindow(width: 719)
        #expect(!store.showsChanges)
        #expect(store.sidebarVisibility == .detailOnly)
        store.fitWindow(width: 720)
        #expect(store.sidebarVisibility == .all)
        #expect(!store.showsChanges)
        store.fitWindow(width: 1000)
        #expect(store.showsChanges)
    }

    // MARK: Which width is read

    /// A window whose columns need `columns` points, with the same
    /// minimum size and fitting BenchApp gives the real one.
    private func window(width: CGFloat, columns: CGFloat, store: AppStore) -> NSWindow {
        let content = Color.clear
            .frame(minWidth: columns, maxWidth: .infinity, maxHeight: .infinity)
            .windowMinimumSize(fitting: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content)
        // The window keeps the size it's given, as a tiled window does.
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    /// Lays the window out and gives SwiftUI a few turns to report sizes.
    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<5 {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Issue #192: in a window 860 points wide, columns that needed 1189
    /// points ran past its edge, the app read 1189 as the window's width,
    /// and the panel stayed open.
    @Test func columnsWiderThanTheWindowDontCountAsItsWidth() async throws {
        let store = try store()
        let window = window(width: 860, columns: 1189, store: store)
        defer { window.close() }
        try await settle(window)
        #expect(window.frame.width == 860)
        #expect(!store.showsChanges)
        #expect(store.sidebarVisibility == .all)
    }

    @Test func resizingTheWindowHidesThePanelAndBringsItBack() async throws {
        let store = try store()
        let window = window(width: 1300, columns: 400, store: store)
        defer { window.close() }
        try await settle(window)
        #expect(store.showsChanges)

        window.setContentSize(NSSize(width: 900, height: 600))
        try await settle(window)
        #expect(!store.showsChanges)

        window.setContentSize(NSSize(width: 1300, height: 600))
        try await settle(window)
        #expect(store.showsChanges)
    }

    @Test func aWideWindowWithWideColumnsKeepsThePanel() async throws {
        let store = try store()
        let window = window(width: 1300, columns: 1189, store: store)
        defer { window.close() }
        try await settle(window)
        #expect(store.showsChanges)
    }
}
