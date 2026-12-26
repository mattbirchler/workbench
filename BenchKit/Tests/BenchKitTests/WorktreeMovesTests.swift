import Foundation
import Testing
@testable import BenchKit

/// Which worktrees coming and going the phone's list animates.
struct WorktreeMovesTests {
    private let root = UUID(), other = UUID()

    private func project(_ id: UUID, parent: UUID? = nil, cleanup: CompanionCleanup? = nil, isExternal: Bool? = nil) -> CompanionProject {
        CompanionProject(id: id, name: "p", repoName: "p", path: "/p", parentID: parent, isExternalWorktree: isExternal,
                         activity: .idle, cleanup: cleanup)
    }

    private func list(_ projects: CompanionProject...) -> ProjectsSnapshot { ProjectsSnapshot(projects: projects) }

    @Test func aNewAgentArrivesUnderItsProject() {
        let agent = UUID()
        #expect(WorktreeMoves(from: list(project(root)), to: list(project(root), project(agent, parent: root))).arrived == [agent: root])
        // Not one made outside Workbench, a new project, or a project that comes with its worktrees.
        #expect(WorktreeMoves(from: list(project(root)), to: list(project(root), project(agent, parent: root, isExternal: true))).arrived.isEmpty)
        #expect(WorktreeMoves(from: list(project(root)), to: list(project(root), project(other), project(agent, parent: other))).arrived.isEmpty)
    }

    @Test func aCleanedUpOneTucksAwayFromItsPlace() {
        let first = UUID(), merged = UUID(), last = UUID()
        let old = list(project(root), project(first, parent: root), project(merged, parent: root, cleanup: .ready), project(last, parent: root), project(other))
        let new = list(project(root), project(first, parent: root), project(last, parent: root), project(other))
        let moves = WorktreeMoves(from: old, to: new)
        #expect(moves.tucked.map(\.project.id) == [merged])
        #expect(new.keeping(moves.tucked).projects.map(\.id) == old.projects.map(\.id))
        #expect(old.keeping(moves.tucked) == old)
        // One that's discarded just goes, and so does one whose project went too.
        #expect(WorktreeMoves(from: list(project(root), project(first, parent: root)), to: list(project(root))).tucked.isEmpty)
        #expect(WorktreeMoves(from: list(project(root), project(merged, parent: root, cleanup: .ready)), to: list(project(other))).tucked.isEmpty)
    }
}
