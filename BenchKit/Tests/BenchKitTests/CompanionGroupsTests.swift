import Foundation
import Testing
@testable import BenchKit

struct CompanionGroupsTests {
    @Test func snapshotFromOlderMacHasNoGroups() throws {
        let json = #"{"projects": []}"#
        let snapshot = try JSONDecoder().decode(ProjectsSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.groups == nil)
    }

    @Test func groupsRoundTrip() throws {
        let id = UUID()
        let group = CompanionGroup(id: UUID(), name: "Shop", projectIDs: [id])
        let snapshot = ProjectsSnapshot(projects: [], groups: [group])
        let decoded = try JSONDecoder().decode(ProjectsSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.groups == [group])
    }

    private func project(_ name: String, parent: UUID? = nil) -> CompanionProject {
        CompanionProject(id: UUID(), name: name, repoName: name, path: "/tmp/\(name)", parentID: parent, activity: .idle)
    }

    @Test func activitySnapshotIsNotGrouped() {
        #expect(ProjectsSnapshot(projects: [project("Recipes")]).grouped == nil)
    }

    @Test func groupedKeepsEachGroupsOrderAndNamesTheRest() throws {
        let (shop, blog, notes, alpha) = (project("Shop"), project("Blog"), project("notes"), project("Alpha"))
        let worktree = project("Shop fix", parent: shop.id)
        let work = CompanionGroup(id: UUID(), name: "Work", projectIDs: [blog.id, shop.id])
        let empty = CompanionGroup(id: UUID(), name: "Later", projectIDs: [])
        // Sent in some other order, with a worktree, which sits under its project.
        let snapshot = ProjectsSnapshot(projects: [notes, shop, worktree, alpha, blog], groups: [work, empty])
        let grouped = try #require(snapshot.grouped)
        #expect(grouped.sections.map(\.group.name) == ["Work", "Later"])
        #expect(grouped.sections[0].projects.map(\.name) == ["Blog", "Shop"])
        #expect(grouped.sections[1].projects.isEmpty)
        #expect(grouped.ungrouped.map(\.name) == ["Alpha", "notes"])
    }

    @Test func groupedSkipsMissingProjectsAndRepeats() throws {
        let shop = project("Shop")
        let first = CompanionGroup(id: UUID(), name: "One", projectIDs: [shop.id, UUID()])
        let second = CompanionGroup(id: UUID(), name: "Two", projectIDs: [shop.id])
        let grouped = try #require(ProjectsSnapshot(projects: [shop], groups: [first, second]).grouped)
        #expect(grouped.sections[0].projects.map(\.name) == ["Shop"])
        #expect(grouped.sections[1].projects.isEmpty)
        #expect(grouped.ungrouped.isEmpty)
    }
}
