import Foundation
import Testing
@testable import Bench

/// A page an agent makes with `bench artifact` comes to the front only
/// when you're looking at that agent. From an agent in another project,
/// or in another tab, it opens behind what's on screen (BIR-725).
@MainActor
struct ArtifactFocusTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-artifact-focus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func store() throws -> AppStore {
        AppStore(fileURL: try folder().appendingPathComponent("state.json"))
    }

    /// A project with one agent tab, selected.
    private func project(in store: AppStore) throws -> (Project, UUID) {
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw Problem.notAdded
        }
        store.addTab(.agent, to: project.id)
        guard let tab = store.project(project.id)?.selectedTab, tab.kind == .agent else { throw Problem.notAdded }
        return (project, tab.id)
    }

    private enum Problem: Error { case notAdded }

    private let page = URL(fileURLWithPath: "/tmp/bench-artifact-focus/plan.html")

    @Test func anAgentInAnotherProjectDoesNotTakeYouThere() throws {
        let store = try store()
        let (mine, myTab) = try project(in: store)
        let (theirs, theirTab) = try project(in: store)
        store.selectedProjectID = mine.id

        store.openPreview(page, in: theirs.id, askedBy: theirTab)

        #expect(store.selectedProjectID == mine.id)
        #expect(store.project(mine.id)?.selectedTab?.id == myTab)
        // It's there for later, right after the agent that made it, and
        // that agent's chat is still what its project shows.
        let tabs = try #require(store.project(theirs.id)?.tabs)
        let made = try #require(tabs.firstIndex { $0.kind == .preview && $0.previewURL == page })
        #expect(made == tabs.firstIndex { $0.id == theirTab }.map { $0 + 1 })
        #expect(store.project(theirs.id)?.selectedTab?.id == theirTab)
    }

    @Test func anAgentInAnotherTabDoesNotTakeYouThere() throws {
        let store = try store()
        let (project, first) = try project(in: store)
        store.addTab(.agent, to: project.id)
        let second = try #require(store.project(project.id)?.selectedTab?.id)
        #expect(second != first)
        store.selectedProjectID = project.id

        store.openPreview(page, in: project.id, askedBy: first)

        #expect(store.project(project.id)?.selectedTab?.id == second)
        let tabs = try #require(store.project(project.id)?.tabs)
        #expect(tabs.map(\.id).firstIndex(of: first).map { tabs[$0 + 1].previewURL } == page)
    }

    @Test func theAgentYouAreLookingAtShowsItsPage() throws {
        let store = try store()
        let (project, tab) = try project(in: store)
        store.selectedProjectID = project.id

        store.openPreview(page, in: project.id, askedBy: tab)

        #expect(store.selectedProjectID == project.id)
        #expect(store.project(project.id)?.selectedTab?.previewURL == page)
    }

    @Test func aPageOverTheProjectCountsAsLookingElsewhere() throws {
        let store = try store()
        let (project, tab) = try project(in: store)
        store.selectedProjectID = project.id
        store.showsOverview = true

        store.openPreview(page, in: project.id, askedBy: tab)

        #expect(store.showsOverview)
        #expect(store.project(project.id)?.selectedTab?.id == tab)
    }

    @Test func aPageAlreadyOpenStaysWhereItIs() throws {
        let store = try store()
        let (mine, _) = try project(in: store)
        let (theirs, theirTab) = try project(in: store)
        store.openPreview(page, in: theirs.id)
        store.selectTab(theirTab, in: theirs.id)
        store.selectedProjectID = mine.id

        store.openPreview(page, in: theirs.id, askedBy: theirTab)

        #expect(store.selectedProjectID == mine.id)
        #expect(store.project(theirs.id)?.tabs.filter { $0.kind == .preview }.count == 1)
        #expect(store.project(theirs.id)?.selectedTab?.id == theirTab)
    }

    @Test func outsideAnyTabItOpensInFrontAsBefore() throws {
        let store = try store()
        let (mine, _) = try project(in: store)
        let (theirs, _) = try project(in: store)
        store.selectedProjectID = mine.id

        store.openPreview(page, in: theirs.id, askedBy: nil)

        #expect(store.selectedProjectID == theirs.id)
        #expect(store.project(theirs.id)?.selectedTab?.previewURL == page)
    }
}
