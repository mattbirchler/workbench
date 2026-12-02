import BenchKit
import Foundation
import Testing
@testable import Bench

/// Another Mac's custom groups in this Mac's sidebar: which are folded
/// away here, and so which rows ⌘1 to ⌘9 count through.
struct RemoteGroupFoldsTests {
    private func project(_ name: String) -> CompanionProject {
        CompanionProject(id: UUID(), name: name, repoName: name, path: "/tmp/\(name)", activity: .idle)
    }

    @Test func togglingFoldsAndUnfolds() {
        let (a, b) = (UUID().uuidString, RemoteGroupFolds.ungroupedKey(host: "studio.example"))
        var stored = RemoteGroupFolds.toggling(a, in: "")
        stored = RemoteGroupFolds.toggling(b, in: stored)
        #expect(RemoteGroupFolds.isFolded(a, in: stored))
        #expect(RemoteGroupFolds.isFolded(b, in: stored))
        stored = RemoteGroupFolds.toggling(a, in: stored)
        #expect(!RemoteGroupFolds.isFolded(a, in: stored))
        #expect(RemoteGroupFolds.isFolded(b, in: stored))
    }

    @Test func shownLeavesOutFoldedGroups() throws {
        let (shop, blog, notes) = (project("Shop"), project("Blog"), project("Notes"))
        let work = CompanionGroup(id: UUID(), name: "Work", projectIDs: [shop.id])
        let writing = CompanionGroup(id: UUID(), name: "Writing", projectIDs: [blog.id])
        let grouped = try #require(ProjectsSnapshot(projects: [shop, blog, notes], groups: [work, writing]).grouped)
        let host = "studio.example"
        #expect(RemoteGroupFolds.shown(grouped, host: host, stored: "").map(\.name) == ["Shop", "Blog", "Notes"])
        let folded = RemoteGroupFolds.toggling(writing.id.uuidString, in: "")
        #expect(RemoteGroupFolds.shown(grouped, host: host, stored: folded).map(\.name) == ["Shop", "Notes"])
        // Ungrouped folds per Mac: another Mac's doesn't hide this one's.
        let other = RemoteGroupFolds.toggling(RemoteGroupFolds.ungroupedKey(host: "mini.example"), in: "")
        #expect(RemoteGroupFolds.shown(grouped, host: host, stored: other).map(\.name) == ["Shop", "Blog", "Notes"])
        let mine = RemoteGroupFolds.toggling(RemoteGroupFolds.ungroupedKey(host: host), in: "")
        #expect(RemoteGroupFolds.shown(grouped, host: host, stored: mine).map(\.name) == ["Shop", "Blog"])
    }
}
