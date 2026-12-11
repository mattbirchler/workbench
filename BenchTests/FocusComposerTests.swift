import Foundation
import Testing
@testable import Bench

/// ⌘I asks the message box of the Claude tab on screen for the cursor.
/// The action turns a terminal-side tab to the chat (which takes the
/// cursor by itself) and otherwise names the tabs to ask, including the
/// other side of a split.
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

        actions.focusComposer()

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

        actions.focusComposer()

        #expect(asked == [tab.id])
        #expect(store.project(project.id)?.selectedTab?.showsChat == true)
    }

    @Test func bothSidesOfASplitAreNamed() throws {
        let (store, project, tab) = try storeWithAgentTab()
        store.setShowsChat(true, tab: tab.id, in: project.id)
        store.addTab(.agent, to: project.id)
        guard let second = store.project(project.id)?.tabs.last, second.id != tab.id else {
            Issue.record("second tab wasn't added"); return
        }
        store.pairTabs(tab.id, with: second.id, in: project.id, axis: .sideBySide)
        guard let partner = store.project(project.id)?.partner(of: tab.id) else {
            Issue.record("split didn't take"); return
        }
        #expect(partner == second.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        var asked: [UUID] = []
        let observer = NotificationCenter.default.addObserver(forName: .focusComposer, object: nil, queue: nil) { note in
            asked = note.userInfo?[ComposerFocus.tabsKey] as? [UUID] ?? []
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        actions.focusComposer()

        #expect(asked.count == 2)
        #expect(Set(asked) == Set([tab.id, partner]))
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
        store.addTab(.shell, to: project.id)
        let actions = AppActions(store: store, terminals: TerminalManager(store: store))

        #expect(!actions.canFocusComposer)
        #expect(!actions.commandBarActions(pullRequests: PullRequests(), macs: RemoteMacs())
            .contains { $0.id == "focus-message-box" })
    }
}
