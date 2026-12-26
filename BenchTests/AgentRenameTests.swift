import Foundation
import Testing
@testable import Bench

/// An agent's row takes a name of your own, kept apart from its project's.
@MainActor
struct AgentRenameTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func anAgentKeepsTheNameYouGiveItAndGivesItBack() throws {
        let file = try folder().appendingPathComponent("state.json")
        let store = AppStore(fileURL: file)
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            Issue.record("project wasn't added"); return
        }
        let agent = store.addWorktree(parent: project, path: try folder().path, branch: "feat/sidebar", base: nil,
                                      prompt: nil, setupCommand: nil, select: false)
        let other = store.addWorktree(parent: project, path: try folder().path, branch: "fix/crash", base: nil,
                                      prompt: nil, setupCommand: nil, select: false)

        store.renameProject(agent, to: "  Sidebar polish  ")
        #expect(store.project(agent)?.customName == "Sidebar polish")
        // Only that agent: the project and its other agents keep their names.
        #expect(store.project(project.id)?.customName == nil)
        #expect(store.project(other)?.customName == nil)
        #expect(store.project(agent)?.parentName == project.name)

        // It's still there after a restart.
        store.flushSave()
        #expect(AppStore(fileURL: file).project(agent)?.customName == "Sidebar polish")

        // Renaming the project doesn't take the agent's name away.
        store.renameProject(project.id, to: "Workbench")
        #expect(store.project(agent)?.customName == "Sidebar polish")
        #expect(store.project(agent)?.parentName == "Workbench")

        store.renameProject(agent, to: "")
        #expect(store.project(agent)?.customName == nil)
    }
}
