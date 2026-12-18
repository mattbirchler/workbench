import BenchKit
import Foundation

/// What ⌘1 to ⌘9 open: the sidebar's rows, top to bottom, the way they're
/// shown right now. That's this Mac's Pinned, Active, and Recent projects
/// (or, with another Mac's pill picked, that Mac's list), each followed by
/// its agents' worktrees. Inactive projects, folded groups, and merged
/// worktrees folded into one line, don't get a number.
enum SidebarShortcuts {
    enum Target: Hashable {
        case local(UUID)
        case remote(host: String, projectID: UUID)
    }

    /// Every numbered row in order. Only the first nine have a shortcut.
    static func targets(store: AppStore, macs: RemoteMacs) -> [Target] {
        if let host = store.sidebarHost {
            return remoteTargets(host: host, macs: macs)
        }
        var targets: [Target] = []
        for entry in store.numberedEntries {
            if let host = entry.host {
                targets.append(.remote(host: host, projectID: entry.projectID))
                let worktrees = macs.client(for: host)?.snapshot?.worktrees(of: entry.projectID) ?? []
                targets += worktrees.map { .remote(host: host, projectID: $0.id) }
            } else {
                targets.append(.local(entry.projectID))
                // Folded merged worktrees aren't on screen, so they get no number.
                targets += store.sidebarWorktrees(of: entry.projectID).listed.map { .local($0.id) }
            }
        }
        return targets
    }

    /// Another Mac's list, leaving out its Inactive section like this Mac's,
    /// or, with its custom groups, the ones folded away here.
    private static func remoteTargets(host: String, macs: RemoteMacs) -> [Target] {
        guard let snapshot = macs.client(for: host)?.snapshot else { return [] }
        let rows = snapshot.grouped.map { RemoteGroupFolds.shown($0, host: host) }
            ?? snapshot.topLevel.filter { $0.placement != .inactive }
        return rows
            .flatMap { [$0] + snapshot.worktrees(of: $0.id) }
            .map { .remote(host: host, projectID: $0.id) }
    }

    /// The first nine rows' names, for the ⌘1 to ⌘9 menu items. Worked out
    /// once per change and shared: each of the nine items used to work out
    /// the whole list itself every time any project or agent changed.
    /// Items only redraw when a name actually changes.
    @Observable
    final class Titles {
        private(set) var titles: [String] = []
        @ObservationIgnored private let store: AppStore
        @ObservationIgnored private let macs: RemoteMacs
        @ObservationIgnored private var pending = false
        @ObservationIgnored private static var instance: Titles?

        static func shared(store: AppStore, macs: RemoteMacs) -> Titles {
            if let instance, instance.store === store, instance.macs === macs { return instance }
            let made = Titles(store: store, macs: macs)
            instance = made
            return made
        }

        private init(store: AppStore, macs: RemoteMacs) {
            self.store = store
            self.macs = macs
            update()
        }

        private func update() {
            pending = false
            let next = withObservationTracking {
                SidebarShortcuts.targets(store: store, macs: macs).prefix(9)
                    .map { SidebarShortcuts.title(of: $0, store: store, macs: macs) }
            } onChange: { [weak self] in
                Task { @MainActor in self?.updateSoon() }
            }
            if next != titles { titles = next }
        }

        private func updateSoon() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in self?.update() }
        }
    }

    /// Each of the first nine rows and its number, for the hints shown
    /// while Command is held.
    static func numbers(store: AppStore, macs: RemoteMacs) -> [Target: Int] {
        var numbers: [Target: Int] = [:]
        for (index, target) in targets(store: store, macs: macs).prefix(9).enumerated() {
            numbers[target] = index + 1
        }
        return numbers
    }

    /// Opens the row at `index` (0 for ⌘1).
    static func select(at index: Int, store: AppStore, macs: RemoteMacs) {
        let all = targets(store: store, macs: macs)
        guard all.indices.contains(index) else { return }
        select(all[index], store: store)
    }

    /// Opens the next row (`offset` 1) or the one before (-1), past the
    /// ninth too, wrapping at the ends. ⌥⇥ and ⌥⇧⇥.
    static func step(by offset: Int, store: AppStore, macs: RemoteMacs) {
        let current: Target? = store.selectedRemote.map { .remote(host: $0.host, projectID: $0.projectID) }
            ?? store.selectedProjectID.map { .local($0) }
        guard let next = stepped(from: current, in: targets(store: store, macs: macs), by: offset) else { return }
        select(next, store: store)
    }

    /// The row `offset` away from `current`. From a project that has no row
    /// (one in Inactive, a folded group, or none at all), forward goes to
    /// the top and back to the bottom.
    static func stepped(from current: Target?, in all: [Target], by offset: Int) -> Target? {
        guard !all.isEmpty else { return nil }
        guard let index = current.flatMap({ all.firstIndex(of: $0) }) else {
            return offset > 0 ? all.first : all.last
        }
        let count = all.count
        return all[((index + offset) % count + count) % count]
    }

    private static func select(_ target: Target, store: AppStore) {
        switch target {
        case .local(let id):
            store.selectedProjectID = id
        case .remote(let host, let id):
            store.selectedRemote = RemoteSelection(host: host, projectID: id)
        }
    }

    /// The row's name for its menu item: a worktree goes by its branch.
    static func title(of target: Target, store: AppStore, macs: RemoteMacs) -> String {
        switch target {
        case .local(let id):
            guard let project = store.project(id) else { return "Project" }
            return project.isWorktree ? (project.branch ?? project.name) : project.name
        case .remote(let host, let id):
            if let project = macs.client(for: host)?.snapshot?.projects.first(where: { $0.id == id }) {
                return project.isWorktree ? (project.branch ?? project.name) : project.name
            }
            return store.pins.first { $0.host == host && $0.projectID == id }?.name ?? "Project"
        }
    }
}
