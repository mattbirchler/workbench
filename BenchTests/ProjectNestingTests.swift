import Foundation
import Testing
@testable import Bench

/// Projects inside another project's folder are listed under it, once
/// that's turned on for the folder.
@MainActor
struct ProjectNestingTests {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("bench-nesting-\(UUID().uuidString)")

    private func add(_ path: String, to store: AppStore) throws -> UUID {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard case .added(let project) = store.addProject(path: url.path, opensClaude: false, source: .folderPicker) else {
            throw CancellationError()
        }
        return project.id
    }

    /// Runs with a store sorting one way, then puts the setting back:
    /// tests share the real app's preferences.
    private func with(_ grouping: SidebarGrouping, _ body: (AppStore) throws -> Void) throws {
        let saved = UserDefaults.standard.string(forKey: SidebarGrouping.key)
        defer { UserDefaults.standard.set(saved, forKey: SidebarGrouping.key) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = AppStore(fileURL: root.appendingPathComponent("state.json"))
        store.grouping = grouping
        try body(store)
    }

    private func age(_ store: AppStore, hours: Double) { store.now = .now.addingTimeInterval(hours * 3600) }

    @Test func holdersAreTheOutermostFolder() {
        func project(_ path: String) -> Project { Project(path: path) }
        var sites = project("/Users/me/sites")
        let a = project("/Users/me/sites/a"), deep = project("/Users/me/sites/a/b")
        let like = project("/Users/me/sites-old")
        var outer = a
        outer.groupsInside = true
        // Off until it's turned on.
        #expect(ProjectNesting.holders(of: [a, like, sites, deep]).isEmpty)
        sites.groupsInside = true
        #expect(ProjectNesting.holders(of: [outer, like, sites, deep]) == [a.id: sites.id, deep.id: sites.id])
        // Turned off, the next one in takes over.
        var off = sites
        off.groupsInside = false
        #expect(ProjectNesting.holders(of: [outer, off, deep]) == [deep.id: a.id])
    }

    @Test func aFamilyIsOneRowWithTheRestUnderIt() throws {
        try with(.activity) { store in
            let b = try add("sites/b", to: store)
            let other = try add("other", to: store)
            let sites = try add("sites", to: store)
            store.setGroupsInside(sites, true)
            let a = try add("sites/a", to: store)
            #expect(store.activeProjects.map(\.id) == [sites, other])
            #expect(store.projectsInside(sites).map(\.id) == [a, b])
            #expect(store.listedEntries.map(\.projectID) == [sites, a, b, other])
            #expect(store.topLevelProjects.map(\.id) == [sites, a, b, other])

            store.setGroupsInside(sites, false)
            #expect(store.projectsInside(sites).isEmpty)
            #expect(Set(store.activeProjects.map(\.id)) == [sites, a, b, other])
            #expect(store.canGroupInside(sites))
        }
    }

    @Test func usingOneKeepsThemAllUp() throws {
        try with(.activity) { store in
            let sites = try add("sites", to: store)
            store.setGroupsInside(sites, true)
            let a = try add("sites/a", to: store)
            age(store, hours: 24 * 60)
            #expect(store.section(of: sites) == .inactive)
            #expect(store.inactiveProjects.map(\.id) == [sites])
            store.isBusy = { $0 == a }
            #expect(store.section(of: sites) == .active)
            #expect(store.section(of: a) == .active)
        }
    }

    @Test func pinnedOrPutAwayStandsAlone() throws {
        try with(.activity) { store in
            let sites = try add("sites", to: store)
            store.setGroupsInside(sites, true)
            let a = try add("sites/a", to: store)
            let b = try add("sites/b", to: store)
            store.setPinned(a, true)
            #expect(store.holder(of: a) == nil)
            #expect(store.section(of: sites) == .active)
            // Pinning the folder too brings it back under.
            store.setPinned(sites, true)
            #expect(store.projectsInside(sites).map(\.id) == [a, b])
            #expect(store.listedEntries.map(\.projectID) == [sites, a, b])
            store.setPinned(sites, false)
            store.setPinned(a, false)

            store.setActive(a, false)
            #expect(store.inactiveProjects.map(\.id) == [a])
            #expect(store.projectsInside(sites).map(\.id) == [b])
            store.noteUse(a)
            #expect(store.projectsInside(sites).map(\.id) == [a, b])

            // Putting the folder away takes them all, until one is used.
            store.setActive(sites, false)
            #expect(store.inactiveProjects.map(\.id) == [sites])
            #expect(store.projectsInside(sites).map(\.id) == [a, b])
            store.noteUse(b)
            #expect(store.activeProjects.map(\.id) == [sites])
            #expect(store.projectsInside(sites).map(\.id) == [a, b])
        }
    }

    @Test func customGroupsKeepThemTogether() throws {
        try with(.custom) { store in
            let sites = try add("sites", to: store)
            store.setGroupsInside(sites, true)
            let a = try add("sites/a", to: store)
            #expect(store.ungroupedEntries.map(\.projectID) == [sites])
            let work = store.createGroup(named: "Work", with: store.entry(for: sites))
            #expect(store.holder(of: a) == sites)
            #expect(store.listedEntries.map(\.projectID) == [sites, a])
            // One put in another group is listed there.
            let mine = store.createGroup(named: "Mine", with: store.entry(for: a))
            #expect(store.holder(of: a) == nil)
            store.move(store.entry(for: a), toGroup: work)
            #expect(store.holder(of: a) == sites)
            #expect(store.groups.first { $0.id == mine }?.entries.isEmpty == true)
            #expect(store.listedEntries.map(\.projectID) == [sites, a])
        }
    }

    @Test func foldingHidesThemAndTheirNumbers() throws {
        try with(.activity) { store in
            let sites = try add("sites", to: store)
            store.setGroupsInside(sites, true)
            let a = try add("sites/a", to: store)
            let b = try add("sites/b", to: store)
            defer { store.setFolded(sites, false) }
            let macs = RemoteMacs()
            #expect(SidebarShortcuts.targets(store: store, macs: macs) == [sites, a, b].map { .local($0) })
            store.setFolded(sites, true)
            store.selectedProjectID = b
            #expect(store.sidebarProjectsInside(sites).hidden.map(\.id) == [a])
            #expect(SidebarShortcuts.targets(store: store, macs: macs) == [sites, b].map { .local($0) })
        }
    }

    @Test func findsReposInsideAFolder() throws {
        let sites = root.appendingPathComponent("sites").path
        for repo in ["b/.git", "a/.git", "a/src", "plain"] {
            try FileManager.default.createDirectory(atPath: sites + "/" + repo, withIntermediateDirectories: true)
        }
        // A worktree's .git is a file.
        try FileManager.default.createDirectory(atPath: sites + "/worktree", withIntermediateDirectories: true)
        try Data("gitdir: elsewhere".utf8).write(to: URL(fileURLWithPath: sites + "/worktree/.git"))
        #expect(ProjectNesting.repos(in: sites) == ["a", "b"])
        #expect(ProjectNesting.repo(named: "a", places: [sites], projects: [sites]) == sites + "/a")
        #expect(ProjectNesting.repo(named: sites + "/b/", places: [], projects: [sites]) == sites + "/b")
        #expect(ProjectNesting.repo(named: "plain", places: [sites], projects: [sites]) == nil)
        #expect(ProjectNesting.repo(named: "a", places: [sites], projects: ["/elsewhere"]) == nil)
        #expect(ProjectNesting.repo(holding: sites + "/a/src", below: sites) == sites + "/a")
        #expect(ProjectNesting.repo(holding: sites + "/plain", below: sites) == nil)
    }
}
