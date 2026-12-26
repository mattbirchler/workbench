import Foundation
import Testing
@testable import Bench

/// A folded project hides its worktrees, except the one on screen, and
/// stays folded the next time Workbench opens.
@MainActor
struct FoldedProjectsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-folded-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func setUp() throws -> (AppStore, Project, [UUID]) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CancellationError()
        }
        let ids = try (0..<3).map { index in
            store.addWorktree(parent: project, path: try folder().path, branch: "agent-\(index)", base: nil,
                              prompt: nil, setupCommand: nil, select: false)
        }
        store.selectedProjectID = project.id
        return (store, project, ids)
    }

    @Test func foldingHidesWorktreesAndTheirNumbers() throws {
        let (store, project, ids) = try setUp()
        // Folds are saved in the real app's preferences.
        defer { store.setFolded(project.id, false) }
        let macs = RemoteMacs()
        #expect(store.sidebarWorktrees(of: project.id).hidden.isEmpty)
        #expect(SidebarShortcuts.targets(store: store, macs: macs) == ([project.id] + ids).map { .local($0) })

        store.setFolded(project.id, true)
        #expect(store.sidebarWorktrees(of: project.id).listed.isEmpty)
        #expect(store.sidebarWorktrees(of: project.id).hidden.map(\.id) == ids)
        #expect(SidebarShortcuts.targets(store: store, macs: macs) == [.local(project.id)])

        store.setFolded(project.id, false)
        #expect(store.sidebarWorktrees(of: project.id).listed.map(\.id) == ids)
    }

    @Test func theOneOnScreenStays() throws {
        let (store, project, ids) = try setUp()
        defer { store.setFolded(project.id, false) }
        store.setFolded(project.id, true)
        store.selectedProjectID = ids[1]
        let list = store.sidebarWorktrees(of: project.id)
        #expect(list.listed.map(\.id) == [ids[1]])
        #expect(list.hidden.map(\.id) == [ids[0], ids[2]])
    }

    /// Merged ones are hidden with the rest, with no "N merged" line.
    @Test func mergedOnesFoldToo() throws {
        let (store, project, ids) = try setUp()
        defer { store.setFolded(project.id, false) }
        store.isMergedAndIdle = { $0 != ids[0] }
        store.setFolded(project.id, true)
        let list = store.sidebarWorktrees(of: project.id)
        #expect(list.merged.isEmpty)
        #expect(list.hidden.map(\.id) == ids)
    }

    @Test func staysFoldedUntilTheProjectIsRemoved() throws {
        let (store, project, _) = try setUp()
        defer { store.setFolded(project.id, false) }
        store.setFolded(project.id, true)
        #expect(AppStore(fileURL: try folder().appendingPathComponent("state.json")).foldedProjects.contains(project.id))
        store.removeProject(project.id)
        #expect(!store.foldedProjects.contains(project.id))
    }

    /// What the project shows for its hidden worktrees.
    @Test func theMostNotableActivityWins() {
        #expect(TabActivity.mostNotable([.idle, .done, .working, .waiting]) == .waiting)
        #expect(TabActivity.mostNotable([.idle, .done, .working]) == .working)
        #expect(TabActivity.mostNotable([.idle, .done]) == .done)
        #expect(TabActivity.mostNotable([.idle]) == nil)
    }
}
