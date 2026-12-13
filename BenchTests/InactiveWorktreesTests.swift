import Foundation
import Testing
@testable import Bench

/// With "Hide inactive branches and worktrees" on, a project above
/// Inactive lists only the branches with open tabs, and under Inactive
/// only the ones without. The branch on screen always shows. The test
/// host shares the real app's defaults, so each test puts back whatever
/// was saved before it.
@MainActor
struct InactiveWorktreeTests {
    private static let keys = [AppStore.hidesInactiveWorktreesKey, AppStore.closesInactiveTabsKey]
    private let saved: [String: Any?]

    init() {
        saved = Dictionary(uniqueKeysWithValues: Self.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) })
    }

    private func restoreDefaults() {
        for (key, value) in saved {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-inactive-worktrees-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A project with two idle branches: a new worktree opens with an
    /// agent tab, so the test closes each one.
    private func setUp() throws -> (AppStore, Project, [UUID]) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        store.sidebarTimes = .standard
        store.closesInactiveTabs = true
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CancellationError()
        }
        let ids = try (0..<2).map { index in
            store.addWorktree(parent: project, path: try folder().path, branch: "agent-\(index)", base: nil,
                              prompt: nil, setupCommand: nil, select: false)
        }
        for id in ids {
            for tab in store.project(id)?.tabs ?? [] {
                store.closeTab(tab.id, in: id)
            }
        }
        store.selectedProjectID = project.id
        return (store, project, ids)
    }

    @Test func activeProjectHidesIdleBranches() throws {
        let (store, project, ids) = try setUp()
        defer { restoreDefaults() }
        store.hidesInactiveWorktrees = true
        #expect(store.addTab(.agent, to: ids[0]) != nil)
        #expect(store.section(of: project.id) == .active)
        let list = store.sidebarWorktrees(of: project.id)
        #expect(list.listed.map(\.id) == [ids[0]])

        // Off, both show as before.
        store.hidesInactiveWorktrees = false
        #expect(store.sidebarWorktrees(of: project.id).listed.map(\.id) == ids)
    }

    @Test func inactiveProjectShowsIdleBranches() throws {
        let (store, project, ids) = try setUp()
        defer { restoreDefaults() }
        store.hidesInactiveWorktrees = true
        #expect(store.addTab(.agent, to: ids[0]) != nil)
        // Keep the tab open while the project moves to Inactive.
        store.closesInactiveTabs = false
        store.setActive(project.id, false)
        #expect(store.section(of: project.id) == .inactive)
        let list = store.sidebarWorktrees(of: project.id)
        #expect(list.listed.map(\.id) == [ids[1]])
    }

    @Test func theBranchOnScreenAlwaysShows() throws {
        let (store, project, ids) = try setUp()
        defer { restoreDefaults() }
        store.hidesInactiveWorktrees = true
        store.selectedProjectID = ids[1]
        let list = store.sidebarWorktrees(of: project.id)
        #expect(list.listed.map(\.id) == [ids[1]])
    }
}
