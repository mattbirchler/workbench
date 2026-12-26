import Foundation
import Testing
@testable import Bench

/// A project in a window of its own: what the store keeps straight so the
/// main window and the project's never show the same project, and so
/// commands go to the window in front.
@MainActor
struct ProjectWindowTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-windows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A store with three projects, the first one selected.
    private func store() throws -> (AppStore, [UUID]) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        var ids: [UUID] = []
        for _ in 0..<3 {
            guard case .added(let project) = store.addProject(path: try folder().path, opensClaude: false, source: .folderPicker) else {
                throw CancellationError()
            }
            ids.append(project.id)
        }
        store.selectedProjectID = ids[0]
        return (store, ids)
    }

    @Test func openingAWindowMovesTheMainWindowToAnotherProject() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[0])
        #expect(store.isWindowed(ids[0]))
        #expect(store.selectedProjectID != ids[0])
        #expect(store.selectedProjectID != nil)
        #expect(store.isOnScreen(ids[0]))
    }

    @Test func aWindowedProjectCantBeSelectedInTheMainWindow() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        store.selectedProjectID = ids[1]
        #expect(store.selectedProjectID == ids[0])
        // Nor by the ways that go to a project and open something in it.
        store.go(to: ids[1])
        store.openGitHub(in: ids[1])
        #expect(store.selectedProjectID == ids[0])
        #expect(store.project(ids[1])?.selectedTab?.kind == .github)
    }

    @Test func goingToAWindowedProjectLeavesTheMainWindowsPageOpen() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        store.showsOverview = true
        store.selectedProjectID = ids[1]
        #expect(store.showsOverview)
    }

    @Test func closingTheWindowPutsTheProjectBack() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        store.windowClosed(ids[1])
        #expect(!store.isWindowed(ids[1]))
        // The main window stays where it was.
        #expect(store.selectedProjectID == ids[0])
        store.selectedProjectID = ids[1]
        #expect(store.selectedProjectID == ids[1])
    }

    @Test func theLastProjectBackFillsAnEmptyMainWindow() throws {
        let (store, ids) = try store()
        for id in ids { store.openInWindow(id) }
        #expect(store.selectedProjectID == nil)
        store.windowClosed(ids[2])
        #expect(store.selectedProjectID == ids[2])
    }

    @Test func aWorktreesWindowLeavesItsParentInTheMainWindow() throws {
        let (store, ids) = try store()
        let parent = try #require(store.project(ids[2]))
        let worktreeID = store.addWorktree(parent: parent, path: try folder().path, branch: "feature", base: nil,
                                         prompt: nil, setupCommand: nil)
        store.selectedProjectID = worktreeID
        store.openInWindow(worktreeID)
        #expect(store.selectedProjectID == ids[2])
    }

    @Test func commandsGoToTheWindowInFront() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        #expect(store.frontProjectID == ids[0])
        store.windowCameForward(ids[1])
        #expect(store.frontWindowID == ids[1])
        #expect(store.frontProjectID == ids[1])
        // The main window's pages aren't in a project's window.
        store.showsOverview = true
        #expect(!store.frontShowsPage)
        store.addTab(.shell, to: ids[1])
        store.addTab(.shell, to: ids[1])
        let before = store.project(ids[1])?.selectedTabID
        store.cycleTab(by: 1)
        #expect(store.project(ids[1])?.selectedTabID != before)
        store.windowCameForward(nil)
        #expect(store.frontProjectID == ids[0])
        #expect(store.frontShowsPage)
    }

    @Test func aWindowThatIsntAProjectsDoesntComeForward() throws {
        let (store, ids) = try store()
        store.windowCameForward(ids[1])
        #expect(store.frontWindowID == nil)
    }

    @Test func closingTheFrontWindowHandsCommandsBack() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        store.windowCameForward(ids[1])
        store.toggleCommandBar()
        #expect(store.showsCommandBar(in: ids[1]))
        #expect(!store.showsCommandBar(in: nil))
        store.windowClosed(ids[1])
        #expect(store.frontWindowID == nil)
        #expect(!store.showsCommandBar)
    }

    @Test func eachWindowHasItsOwnRightPanel() throws {
        let (store, ids) = try store()
        store.showsChanges = true
        store.openInWindow(ids[1])
        store.setShowsChanges(false, in: ids[1])
        #expect(store.showsChanges)
        #expect(!store.showsChanges(in: ids[1]))
        store.windowCameForward(ids[1])
        store.toggleChanges()
        #expect(store.showsChanges(in: ids[1]))
        #expect(store.showsChanges)
        store.setShowsHistory(true, in: ids[1])
        #expect(!store.showsHistory)
        #expect(store.showsHistory(in: ids[1]))
    }

    @Test func theNewAgentSheetOpensOverTheWindowAskedFrom() throws {
        let (store, ids) = try store()
        store.openInWindow(ids[1])
        store.windowCameForward(ids[1])
        store.startNewAgent()
        #expect(store.newAgentParentID == ids[1])
        #expect(store.newAgentWindowID == ids[1])
        // The sidebar's menu is the main window's, whichever is in front.
        store.startNewAgent(from: ids[0], inMainWindow: true)
        #expect(store.newAgentWindowID == nil)
        #expect(store.newAgentParentID == ids[0])
    }

    @Test func removingAProjectClosesItsWindow() throws {
        let (store, ids) = try store()
        var watched: Set<UUID> = []
        store.onWindowedChanged = { watched = $0 }
        store.openInWindow(ids[1])
        #expect(watched == [ids[1]])
        store.windowCameForward(ids[1])
        store.removeProject(ids[1])
        #expect(!store.isWindowed(ids[1]))
        #expect(store.frontWindowID == nil)
        #expect(watched.isEmpty)
        #expect(store.selectedProjectID == ids[0])
    }

    @Test func windowsArentSaved() throws {
        let file = try folder().appendingPathComponent("state.json")
        let first = AppStore(fileURL: file)
        guard case .added(let project) = first.addProject(path: try folder().path, opensClaude: false, source: .folderPicker) else {
            throw CancellationError()
        }
        first.openInWindow(project.id)
        first.flushSave()
        let second = AppStore(fileURL: file)
        #expect(!second.isWindowed(project.id))
        #expect(second.project(project.id) != nil)
    }

    @Test func aWindowedProjectsTabsArentClosedAsInactive() throws {
        let (store, ids) = try store()
        let wasClosing = store.closesInactiveTabs
        let key = AppStore.closesInactiveTabsKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            store.closesInactiveTabs = wasClosing
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        store.closesInactiveTabs = true
        store.addTab(.shell, to: ids[1])
        store.addTab(.shell, to: ids[2])
        store.openInWindow(ids[1])
        store.setActive(ids[1], false)
        store.setActive(ids[2], false)
        store.closeInactiveTabs()
        #expect(store.project(ids[1])?.tabs.isEmpty == false)
        #expect(store.project(ids[2])?.tabs.isEmpty == true)
    }

    @Test func movingBackKeepsTheTabsOfAProjectThatWentInactive() throws {
        let (store, ids) = try store()
        let wasClosing = store.closesInactiveTabs
        let key = AppStore.closesInactiveTabsKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            store.closesInactiveTabs = wasClosing
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        store.closesInactiveTabs = true
        store.addTab(.shell, to: ids[1])
        store.openInWindow(ids[1])
        store.setActive(ids[1], false)
        store.moveToMainWindow(ids[1])
        #expect(!store.isWindowed(ids[1]))
        #expect(store.project(ids[1])?.tabs.isEmpty == false)
    }

    @Test func removingTheMainWindowsWorktreeDoesntLandOnItsWindowedParent() throws {
        let (store, ids) = try store()
        let parent = try #require(store.project(ids[2]))
        let worktreeID = store.addWorktree(parent: parent, path: try folder().path, branch: "feature", base: nil,
                                         prompt: nil, setupCommand: nil)
        store.selectedProjectID = worktreeID
        store.openInWindow(ids[2])
        #expect(store.selectedProjectID == worktreeID)
        store.removeProject(worktreeID)
        let now = try #require(store.selectedProjectID)
        #expect(store.project(now) != nil)
        #expect(!store.isWindowed(now))
    }
}
