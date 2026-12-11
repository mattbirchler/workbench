import BenchKit
import Foundation
import Testing
@testable import Bench

/// An agent's worktree removed outside Workbench, say with
/// `git worktree remove` in a terminal, leaves the sidebar on the next look.
@MainActor
struct StaleWorktreesTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-stale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A project with one agent worktree, with its tabs closed unless
    /// `keepTabs`.
    private func setUp(keepTabs: Bool = false) throws -> (AppStore, Project, worktree: URL, id: UUID) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CancellationError()
        }
        let worktree = try folder()
        let id = store.addWorktree(parent: project, path: worktree.path, branch: "feat/menu", base: nil,
                                   prompt: nil, setupCommand: nil, select: false)
        if !keepTabs {
            for tab in store.project(id)?.tabs ?? [] { store.closeTab(tab.id, in: id) }
        }
        return (store, project, worktree, id)
    }

    @Test func oneGitForgotAndWhoseFolderIsGoneIsDropped() throws {
        let (store, project, worktree, id) = try setUp()
        try FileManager.default.removeItem(at: worktree)
        store.syncWorktrees(of: project.id, listed: [WorktreeList.Entry(path: project.path, branch: "main")])
        #expect(store.project(id) == nil)
    }

    @Test func oneWithTabsOpenStays() throws {
        let (store, project, worktree, id) = try setUp(keepTabs: true)
        try FileManager.default.removeItem(at: worktree)
        store.syncWorktrees(of: project.id, listed: [WorktreeList.Entry(path: project.path, branch: "main")])
        #expect(store.project(id) != nil)
    }

    /// Like one on a drive that isn't plugged in.
    @Test func oneGitStillListsStays() throws {
        let (store, project, worktree, id) = try setUp()
        try FileManager.default.removeItem(at: worktree)
        store.syncWorktrees(of: project.id, listed: [
            WorktreeList.Entry(path: project.path, branch: "main"),
            WorktreeList.Entry(path: worktree.path, branch: "feat/menu", isPrunable: true),
        ])
        #expect(store.project(id) != nil)
    }

    /// A look through git that started before the agent was made.
    @Test func oneWhoseFolderIsThereStays() throws {
        let (store, project, _, id) = try setUp()
        store.syncWorktrees(of: project.id, listed: [WorktreeList.Entry(path: project.path, branch: "main")])
        #expect(store.project(id) != nil)
    }
}
