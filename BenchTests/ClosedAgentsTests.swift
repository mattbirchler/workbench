import BenchKit
import Foundation
import Testing
@testable import Bench

/// An agent you've closed still counts in the Overview's day (BIR-633).
@MainActor
struct ClosedAgentsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-closed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func project(in store: AppStore) throws -> Project {
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CancellationError()
        }
        return project
    }

    private func agent(_ branch: String, at path: String, under project: Project, in store: AppStore) -> UUID {
        store.addWorktree(parent: project, path: path, branch: branch, base: nil, prompt: nil, setupCommand: nil, select: false)
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    @Test func aClosedAgentStaysInTheDayUnderItsProject() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let first = try project(in: store), second = try project(in: store)
        let path = try folder().path
        let closed = agent("fix-menu", at: path, under: first, in: store)
        let open = agent("add-feed", at: try folder().path, under: first, in: store)
        store.removeProject(closed)

        let day = store.dayProjects(since: today)
        // Under its own project, wherever the sidebar has that.
        let expected = store.topLevelProjects.flatMap { $0.id == first.id ? [first.id, open, closed] : [$0.id] }
        #expect(expected.contains(second.id))
        #expect(day.map(\.id) == expected)
        #expect(day.filter(\.isClosed).map(\.id) == [closed])
        let entry = try #require(day.first { $0.isClosed })
        #expect(entry.project.path == path)
        #expect(entry.project.parentID == first.id)
        #expect(OverviewDay.label(entry.project) == "fix-menu")
        // Open folders are read first, so they keep any file they share.
        #expect(DayActivity.sources(day).last?.id == closed)
    }

    @Test func itIsStillThereAfterARelaunch() throws {
        let file = try folder().appendingPathComponent("state.json")
        let store = AppStore(fileURL: file)
        let project = try project(in: store)
        let closed = agent("fix-menu", at: try folder().path, under: project, in: store)
        store.removeProject(closed)
        store.flushSave()
        #expect(AppStore(fileURL: file).dayProjects(since: today).map(\.id) == [project.id, closed])
    }

    @Test func aDayAfterItClosedLeavesItOut() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let project = try project(in: store)
        store.removeProject(agent("fix-menu", at: try folder().path, under: project, in: store))
        #expect(store.dayProjects(since: today.addingTimeInterval(2 * 86400)).map(\.id) == [project.id])
    }

    @Test func aNewAgentInTheSamePlaceTakesOver() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let project = try project(in: store)
        let path = try folder().path
        store.removeProject(agent("fix-menu", at: path, under: project, in: store))
        let again = agent("fix-menu", at: path, under: project, in: store)
        #expect(store.dayProjects(since: today).map(\.id) == [project.id, again])
        // Closed as well, the two are still one.
        store.removeProject(again)
        #expect(store.dayProjects(since: today).map(\.id) == [project.id, again])
    }

    @Test func removingAProjectForgetsItsClosedAgents() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let project = try project(in: store)
        store.removeProject(agent("fix-menu", at: try folder().path, under: project, in: store))
        _ = agent("add-feed", at: try folder().path, under: project, in: store)
        store.removeProject(project.id)
        #expect(store.closedWorktrees.isEmpty)
        #expect(store.dayProjects(since: today).isEmpty)
    }
}
