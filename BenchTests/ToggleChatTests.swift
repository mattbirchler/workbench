import Foundation
import Testing
@testable import Bench

/// ⌥⌘T flips the Claude tab on screen between its terminal and the chat.
/// With the tab out of sight (behind a page, or the start page) it does
/// nothing, so a tab never changes where you can't see it.
@MainActor
struct ToggleChatTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-toggle-chat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A store with one project selected and a Claude tab in it, showing
    /// its terminal.
    private func storeWithAgentTab() throws -> (AppStore, Project, TabRecord) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            Issue.record("project wasn't added")
            return (store, store.projects[0], TabRecord(kind: .agent))
        }
        store.selectedProjectID = project.id
        store.addTab(.agent, to: project.id)
        guard let tab = store.project(project.id)?.selectedTab, tab.kind == .agent else {
            Issue.record("agent tab wasn't selected")
            return (store, project, TabRecord(kind: .agent))
        }
        // A new tab can start in the chat (the setting may be on).
        store.setShowsChat(false, tab: tab.id, in: project.id)
        return (store, project, tab)
    }

    private func showsChat(_ store: AppStore, _ project: Project) -> Bool {
        store.project(project.id)?.selectedTab?.showsChat == true
    }

    @Test func aTabOnScreenFlipsBothWays() throws {
        let (store, project, _) = try storeWithAgentTab()
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))
        #expect(actions.canToggleChat)

        actions.toggleChat()
        #expect(showsChat(store, project))

        actions.toggleChat()
        #expect(!showsChat(store, project))
    }

    @Test func aTabBehindAPageIsLeftAlone() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.showsOverview = true
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canToggleChat)
        actions.toggleChat()

        #expect(!showsChat(store, project))
    }

    @Test func aTabBehindTheStartPageIsLeftAlone() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.openStartPage(project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canToggleChat)
        actions.toggleChat()

        #expect(!showsChat(store, project))
    }

    @Test func aTabBehindAnotherMacsProjectIsLeftAlone() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.selectedRemote = RemoteSelection(host: "other-mac", projectID: UUID())
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canToggleChat)
        actions.toggleChat()

        #expect(!showsChat(store, project))
    }

    @Test func aShellTabCantFlip() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.addTab(.shell, to: project.id)
        #expect(store.selectedProject?.selectedTab?.kind == .shell)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canToggleChat)
    }
}
