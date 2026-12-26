import Foundation
import Testing
@testable import Bench

/// ⌘I asks the message box of the Claude tab on screen for the cursor.
/// The action turns a terminal-side tab to the chat (which takes the
/// cursor by itself) and otherwise names the tab to ask. From the other
/// pane of a split it goes to the chat beside it. With no chat on screen
/// it does nothing.
@MainActor
struct FocusComposerTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-focus-composer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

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
        return (store, project, tab)
    }

    @Test func aTerminalSideTabTurnsToTheChat() throws {
        let (store, project, tab) = try storeWithAgentTab()
        // A new tab can start in the chat (the setting may be on). Land it
        // on the terminal side, which is what this tests.
        store.setShowsChat(false, tab: tab.id, in: project.id)
        #expect(store.project(project.id)?.selectedTab?.showsChat != true)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        actions.focusComposer(macs: RemoteMacs())

        #expect(store.project(project.id)?.selectedTab?.showsChat == true)
    }

    @Test func aChatSideTabIsNamedForTheCursor() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(true, tab: tab.id, in: project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        var asked: [UUID] = []
        let observer = NotificationCenter.default.addObserver(forName: .focusComposer, object: nil, queue: nil) { note in
            asked = note.userInfo?[ComposerFocus.tabsKey] as? [UUID] ?? []
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        actions.focusComposer(macs: RemoteMacs())

        #expect(asked == [tab.id])
        #expect(store.project(project.id)?.selectedTab?.showsChat == true)
    }

    @Test func inASplitOnlyTheCurrentChatIsNamed() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(true, tab: tab.id, in: project.id)
        store.addTab(.agent, to: project.id)
        guard let second = store.project(project.id)?.tabs.last, second.id != tab.id else {
            Issue.record("second tab wasn't added"); return
        }
        store.setShowsChat(true, tab: second.id, in: project.id)
        store.pairTabs(tab.id, with: second.id, in: project.id, axis: .sideBySide)
        store.selectTab(tab.id, in: project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        var asked: [UUID] = []
        let observer = NotificationCenter.default.addObserver(forName: .focusComposer, object: nil, queue: nil) { note in
            asked = note.userInfo?[ComposerFocus.tabsKey] as? [UUID] ?? []
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        actions.focusComposer(macs: RemoteMacs())

        #expect(asked == [tab.id])
        #expect(store.project(project.id)?.selectedTab?.id == tab.id)
    }

    @Test func fromAShellPaneItGoesToTheChatBesideIt() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(true, tab: tab.id, in: project.id)
        store.addTab(.shell, to: project.id)
        guard let shell = store.project(project.id)?.tabs.last, shell.kind == .shell else {
            Issue.record("shell tab wasn't added"); return
        }
        store.pairTabs(tab.id, with: shell.id, in: project.id, axis: .sideBySide)
        store.selectTab(shell.id, in: project.id)
        #expect(store.project(project.id)?.partner(of: shell.id) == tab.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))
        #expect(actions.canFocusComposer(macs: RemoteMacs()))

        actions.focusComposer(macs: RemoteMacs())

        #expect(store.project(project.id)?.selectedTab?.id == tab.id)
    }

    @Test func aShellPaneBesideATerminalSideTabListsNothing() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(false, tab: tab.id, in: project.id)
        store.addTab(.shell, to: project.id)
        guard let shell = store.project(project.id)?.tabs.last, shell.kind == .shell else {
            Issue.record("shell tab wasn't added"); return
        }
        store.pairTabs(tab.id, with: shell.id, in: project.id, axis: .sideBySide)
        store.selectTab(shell.id, in: project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canFocusComposer(macs: RemoteMacs()))
    }

    /// With the Overview (or Settings) over the project, its tab isn't on
    /// screen: ⌘I leaves it alone rather than flipping it out of sight.
    @Test func aTabBehindAPageIsLeftAlone() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(false, tab: tab.id, in: project.id)
        store.showsOverview = true
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canFocusComposer(macs: RemoteMacs()))
        actions.focusComposer(macs: RemoteMacs())

        #expect(store.project(project.id)?.selectedTab?.showsChat != true)
    }

    @Test func theStartPageListsNothing() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.openStartPage(project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canFocusComposer(macs: RemoteMacs()))
    }

    @Test func theCommandBarListsItForAnAgentTab() throws {
        let (store, project, _) = try storeWithAgentTab()
        store.selectedProjectID = project.id
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        let entry = actions.commandBarActions(pullRequests: PullRequests(), macs: RemoteMacs())
            .first { $0.id == "focus-message-box" }
        #expect(entry?.shortcut == "⌘I")
    }

    @Test func aShellTabListsNothing() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            Issue.record("project wasn't added"); return
        }
        store.selectedProjectID = project.id
        store.addTab(.shell, to: project.id)
        #expect(store.selectedProject?.selectedTab?.kind == .shell)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canFocusComposer(macs: RemoteMacs()))
        #expect(!actions.commandBarActions(pullRequests: PullRequests(), macs: RemoteMacs())
            .contains { $0.id == "focus-message-box" })
    }
}
