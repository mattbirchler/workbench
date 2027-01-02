import CoreServices
import Foundation
import Observation

/// Keeps a live git snapshot for one project, refreshing when files change.
@Observable
final class RepoMonitor {
    let projectID: UUID
    let client: GitClient
    private(set) var snapshot: GitSnapshot?
    /// Goes up when something shown may have changed: the snapshot did, or
    /// a changed file was written to again (its diff can change while its
    /// line counts don't). Views that reload diffs key on this. A refresh
    /// that finds nothing new leaves it alone, so they don't run git again.
    private(set) var revision = 0
    @ObservationIgnored private(set) var isRefreshing = false
    @ObservationIgnored private(set) var lastRefresh: Date?
    /// While `fetch` asks the remote what's new.
    private(set) var isFetching = false
    /// Why the last `fetch` didn't work, in git's words.
    private(set) var fetchProblem: String?
    /// Local and remote branches, most recently committed first, for the base picker.
    private(set) var branches: [String] = []

    /// nil means auto-detect (origin's default branch, then main/master).
    var baseOverride: String? {
        didSet { if oldValue != baseOverride { refreshSoon(delay: .zero) } }
    }

    /// Whether `baseOverride` was picked by hand, rather than being where
    /// a worktree started. Only a picked one goes before a pull request's.
    @ObservationIgnored private var isBasePicked: Bool

    /// Where the branch's pull request merges, once that's known.
    @ObservationIgnored var pullRequestBase: PullRequestBase? {
        didSet { if oldValue != pullRequestBase, !isBasePicked { refreshSoon(delay: .zero) } }
    }

    /// The base to show as chosen: none while the pull request's is used.
    var chosenBase: String? { snapshot?.baseRef == baseOverride ? baseOverride : nil }

    /// Compares against a base picked by hand, or with nil the usual one.
    func pickBase(_ ref: String?) {
        isBasePicked = ref != nil
        baseOverride = ref
        refreshSoon(delay: .zero)
    }

    @ObservationIgnored private var stream: FSEventStreamRef?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRefresh = false
    /// Paths the file watch reported since the last refresh.
    @ObservationIgnored private var touched: Set<String> = []
    /// Folders (relative, ending in "/") and whether git ignores them, so
    /// build output and installs don't each start a round of git commands.
    @ObservationIgnored private var ignoredFolders: [String: Bool] = [:]

    init(project: Project) {
        projectID = project.id
        client = GitClient(root: project.url)
        baseOverride = project.baseRef
        // Picks from before this was kept: only a worktree starts with one.
        isBasePicked = project.isBasePicked ?? (project.baseRef != nil && !project.isWorktree)
    }

    deinit {
        MainActor.assumeIsolated { stopWatching() }
    }

    // MARK: Refresh

    func refreshSoon(delay: Duration = .milliseconds(250)) {
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func refresh() {
        // Coalesce: if a refresh is running, run exactly one more afterwards.
        guard refreshTask == nil else {
            needsAnotherRefresh = true
            return
        }
        isRefreshing = true
        let client = client
        let base = baseOverride
        let pullRequestBase = isBasePicked ? nil : pullRequestBase
        let touched = touched
        self.touched = []
        refreshTask = Task { [weak self] in
            defer {
                if let self {
                    self.isRefreshing = false
                    self.refreshTask = nil
                    if self.needsAnotherRefresh {
                        self.needsAnotherRefresh = false
                        self.refresh()
                    }
                }
            }
            let files = await self?.filesThatMatter(touched) ?? []
            // Only ignored files changed (build output, node_modules): git
            // wouldn't show anything new.
            if !touched.isEmpty, files.isEmpty { return }
            let result = await client.snapshot(baseOverride: base, pullRequestBase: pullRequestBase)
            guard let self else { return }
            let changedFiles = (result.staged + result.unstaged).map(\.path)
            let rewritten = files.contains { file in changedFiles.contains { file.hasSuffix("/" + $0) } }
            if self.snapshot != result {
                self.snapshot = result
                self.revision += 1
            } else if rewritten {
                self.revision += 1
            }
            self.lastRefresh = .now
        }
    }

    /// The refresh button: asks the remote what's new, then looks at the
    /// repo again. One at a time, and it shows for long enough to be seen.
    func fetch() {
        guard !isFetching else { return }
        isFetching = true
        let client = client
        Task { [weak self] in
            async let shown: Void? = try? Task.sleep(for: .milliseconds(600))
            var problem: String?
            do { _ = try await client.fetch() } catch { problem = "\(error)" }
            self?.refresh()
            self?.loadBranches()
            while let refreshing = self?.refreshTask { await refreshing.value }
            _ = await shown
            self?.fetchProblem = problem
            self?.isFetching = false
        }
    }

    /// The project folder as the file watch may spell it: as given, and
    /// with symlinks resolved (/var is really /private/var).
    @ObservationIgnored private lazy var rootPaths: [String] = {
        let given = client.root.standardizedFileURL.path
        let real = realpath(given, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        }
        return Array(Set([given, real].compactMap { $0 })).map { $0 + "/" }
    }()

    /// The touched paths worth a refresh: anything in git's own folder,
    /// and working files outside folders git ignores. A `.gitignore`
    /// change forgets what was learned about folders.
    private func filesThatMatter(_ touched: Set<String>) async -> Set<String> {
        var working: [String: String] = [:]
        var matter: Set<String> = []
        for path in touched {
            if path.hasSuffix("/.gitignore") { ignoredFolders = [:] }
            guard let root = rootPaths.first(where: { path.hasPrefix($0) }),
                  !path.contains("/.git/"), !path.hasSuffix("/.git") else {
                matter.insert(path)
                continue
            }
            let relative = String(path.dropFirst(root.count))
            guard let slash = relative.lastIndex(of: "/") else {
                matter.insert(path)
                continue
            }
            working[path] = String(relative[...slash])
        }
        let unknown = Set(working.values).filter { ignoredFolders[$0] == nil }
        if !unknown.isEmpty {
            let ignored = await client.ignoredFolders(Array(unknown))
            for folder in unknown { ignoredFolders[folder] = ignored.contains(folder) }
        }
        for (path, folder) in working where ignoredFolders[folder] != true { matter.insert(path) }
        return matter
    }

    // MARK: Watching

    func loadBranches() {
        let client = client
        Task { [weak self] in
            let list = await client.branches()
            if let self, self.branches != list { self.branches = list }
        }
    }

    func startWatching() {
        guard stream == nil else { return }
        refresh()
        loadBranches()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<RepoMonitor>.fromOpaque(info).takeUnretainedValue()
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            // Object database churn (fetch, gc) doesn't change anything we show.
            let relevant = list.prefix(count).filter { !$0.contains("/.git/objects/") && !$0.contains("/.git/logs/") }
            guard !relevant.isEmpty else { return }
            MainActor.assumeIsolated {
                monitor.touched.formUnion(relevant)
                monitor.refreshSoon()
            }
        }
        // A worktree's index and HEAD live in the main repo's .git folder,
        // so watch that too, or commits there wouldn't refresh the panel.
        let paths = ([client.root.path] + (Self.linkedGitDir(client.root).map { [$0] } ?? [])) as CFArray
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
            UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// For a worktree, `.git` is a file that says "gitdir: <path>".
    private static func linkedGitDir(_ root: URL) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent(".git"), encoding: .utf8),
              text.hasPrefix("gitdir: ") else { return nil }
        let path = text.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL.path
    }

    func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

/// One monitor per project, created on demand.
@Observable
final class RepoMonitors {
    // Created lazily from view bodies, so changes here must not invalidate views.
    @ObservationIgnored private var monitors: [UUID: RepoMonitor] = [:]

    func monitor(for project: Project) -> RepoMonitor {
        if let existing = monitors[project.id] { return existing }
        let monitor = RepoMonitor(project: project)
        monitors[project.id] = monitor
        return monitor
    }

    /// The project the main window watches.
    @ObservationIgnored private var focused: UUID?
    /// Projects in windows of their own, watched for as long as they are.
    @ObservationIgnored var windowed: Set<UUID> = [] {
        didSet { if windowed != oldValue { watch() } }
    }

    /// Only the repos on screen are watched: the main window's project and
    /// any in windows of their own. Others refresh when selected.
    func focus(on projectID: UUID?) {
        // A project's own window asking doesn't take the main window's turn.
        if let projectID, windowed.contains(projectID) {
            monitors[projectID]?.startWatching()
            return
        }
        focused = projectID
        watch()
    }

    private func watch() {
        for (id, monitor) in monitors {
            if id == focused || windowed.contains(id) { monitor.startWatching() } else { monitor.stopWatching() }
        }
    }

    func prune(keeping ids: Set<UUID>) {
        for (id, monitor) in monitors where !ids.contains(id) {
            monitor.stopWatching()
            monitors[id] = nil
        }
    }
}
