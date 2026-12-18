import AppKit
import Foundation
import Testing
@testable import Bench

/// Option-Tab and Option-Shift-Tab step through the sidebar's rows.
struct SidebarStepTests {
    private let rows: [SidebarShortcuts.Target] = [.local(UUID()), .local(UUID()), .remote(host: "mini", projectID: UUID())]

    @Test func forwardAndBackMoveOneRow() {
        #expect(SidebarShortcuts.stepped(from: rows[0], in: rows, by: 1) == rows[1])
        #expect(SidebarShortcuts.stepped(from: rows[1], in: rows, by: 1) == rows[2])
        #expect(SidebarShortcuts.stepped(from: rows[2], in: rows, by: -1) == rows[1])
    }

    @Test func theEndsWrapAround() {
        #expect(SidebarShortcuts.stepped(from: rows[2], in: rows, by: 1) == rows[0])
        #expect(SidebarShortcuts.stepped(from: rows[0], in: rows, by: -1) == rows[2])
    }

    @Test func aProjectWithNoRowStartsFromTheTopOrBottom() {
        let inactive = SidebarShortcuts.Target.local(UUID())
        #expect(SidebarShortcuts.stepped(from: inactive, in: rows, by: 1) == rows[0])
        #expect(SidebarShortcuts.stepped(from: inactive, in: rows, by: -1) == rows[2])
        #expect(SidebarShortcuts.stepped(from: nil, in: rows, by: 1) == rows[0])
    }

    @Test func aSingleRowStaysPutAndNoRowsDoNothing() {
        #expect(SidebarShortcuts.stepped(from: rows[0], in: [rows[0]], by: 1) == rows[0])
        #expect(SidebarShortcuts.stepped(from: nil, in: [], by: 1) == nil)
    }

}
