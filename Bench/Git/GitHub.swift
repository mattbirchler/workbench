import BenchKit
import Foundation
import Observation

/// Runs the GitHub CLI (`gh`), which is how Workbench reads GitHub: no
/// account to connect and no token to keep, since `gh` has its own login.
nonisolated enum GitHubCLI {
    /// Where `gh` is, or nil when it isn't installed.
    static var path: String? {
        #if DEBUG
        // BENCH_GH=<file> stands in for the GitHub CLI, for tests and for
        // drawing the GitHub page with sample issues.
        if let stand = ProcessInfo.processInfo.environment["BENCH_GH"] {
            return FileManager.default.isExecutableFile(atPath: stand) ? stand : nil
        }
        #endif
        return Tools.path("gh")
    }

    /// What `gh` printed, or why it couldn't answer. Blocks: call it off
    /// the main thread.
    static func run(_ arguments: [String], in root: URL?) -> Result<Data, GitHubProblem> {
        guard let gh = path else { return .failure(.noCLI) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = arguments
        process.currentDirectoryURL = root
        var environment = Tools.environment
        // Never stops to ask a question nobody can answer.
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        process.environment = environment
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failure(.other("The GitHub CLI couldn't be started.")) }
        // Read both at once, so a lot of one can't hold up the other.
        let said = DispatchGroup()
        nonisolated(unsafe) var complaint = Data()
        said.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            complaint = errors.fileHandleForReading.readDataToEndOfFile()
            said.leave()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        said.wait()
        guard process.terminationStatus == 0 else {
            return .failure(GitHubProblem.from(stderr: String(decoding: complaint, as: UTF8.self)))
        }
        return .success(data)
    }

    /// The same, off the main thread.
    static func ask(_ arguments: [String], in root: URL?) async -> Result<Data, GitHubProblem> {
        await Task.detached(priority: .userInitiated) { run(arguments, in: root) }.value
    }
}

extension GitHubProblem {
    /// A line for a page that couldn't load.
    var message: String {
        switch self {
        case .noCLI: "The GitHub CLI isn't installed."
        case .signedOut: "The GitHub CLI isn't signed in."
        case .notOnGitHub: "This project has no remote on GitHub."
        case .issuesDisabled: "This repo has issues turned off on GitHub."
        case .other(let said): said
        }
    }
}

/// Who the GitHub CLI is signed in as. Workbench keeps no GitHub login of
/// its own: this only reports `gh`'s.
@MainActor @Observable
final class GitHubAccount {
    static let shared = GitHubAccount()

    enum State: Equatable {
        /// Not asked yet.
        case unknown
        case noCLI
        case signedOut
        /// Signed in. The login is nil when GitHub couldn't be reached to
        /// say whose token it is.
        case connected(String?)
    }

    private(set) var state: State = .unknown
    private(set) var isChecking = false

    /// Your GitHub login, once known.
    var login: String? {
        if case .connected(let login) = state { return login }
        return nil
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    /// Asks `gh` who's signed in. Quick to call again: one check runs at a time.
    func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        switch await GitHubCLI.ask(["api", "user", "--jq", ".login"], in: nil) {
        case .success(let data):
            let login = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            state = .connected(login.isEmpty ? nil : login)
        case .failure(.noCLI):
            state = .noCLI
        case .failure(.signedOut):
            state = .signedOut
        case .failure:
            // GitHub didn't answer. A token on hand still means signed in.
            if case .success = await GitHubCLI.ask(["auth", "token"], in: nil) {
                state = .connected(login)
            } else {
                state = .signedOut
            }
        }
    }

    /// Asks once, the first time anything wants to know.
    func refreshIfUnknown() async {
        if state == .unknown { await refresh() }
    }

    #if DEBUG
    func setForTesting(_ state: State) { self.state = state }
    #endif
}

/// Which GitHub repo each project's folder belongs to, read from its git
/// remotes. A clone of a fork has two, and `gh` is told which to use.
@MainActor @Observable
final class GitHubRepos {
    static let shared = GitHubRepos()

    struct Info: Equatable {
        /// The repo issues and pull requests come from.
        var repo: GitHubRepoName
        /// Every GitHub repo among the folder's remotes, to choose from.
        var choices: [GitHubRepoName] = []
    }

    private(set) var info: [URL: Info] = [:]
    /// Folders looked at already, on GitHub or not.
    private var looked: Set<URL> = []

    func info(for root: URL) -> Info? { info[root.standardizedFileURL] }

    /// True once a folder is known to have a GitHub remote.
    func isOnGitHub(_ root: URL) -> Bool { info(for: root) != nil }

    /// Reads the folder's remotes, once. `again` reads them afresh.
    func look(at root: URL, again: Bool = false) async {
        let key = root.standardizedFileURL
        guard again || looked.insert(key).inserted else { return }
        let listing = await GitClient(root: root).optionalString(["remote", "-v"]) ?? ""
        var choices: [GitHubRepoName] = []
        for found in GitHubRepoName.remotes(in: listing) where !choices.contains(found.repo) { choices.append(found.repo) }
        guard let first = choices.first else {
            info[key] = nil
            return
        }
        var repo = first
        if choices.count > 1 {
            // Whichever `gh` would use: the one set as its default, or its own pick.
            if case .success(let data) = await GitHubCLI.ask(["repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"], in: root),
               let named = GitHubRepoName(slug: String(decoding: data, as: UTF8.self)) {
                repo = named
                if !choices.contains(named) { choices.insert(named, at: 0) }
            }
        }
        info[key] = Info(repo: repo, choices: choices)
    }

    /// Makes `repo` the one `gh` uses in this folder, the way
    /// `gh repo set-default` does. It's saved in the repo's own git config.
    func choose(_ repo: GitHubRepoName, for root: URL) async {
        guard case .success = await GitHubCLI.ask(["repo", "set-default", repo.slug], in: root) else { return }
        let key = root.standardizedFileURL
        if var current = info[key] {
            current.repo = repo
            info[key] = current
        }
    }

    #if DEBUG
    func setForTesting(_ value: Info?, for root: URL) {
        looked.insert(root.standardizedFileURL)
        info[root.standardizedFileURL] = value
    }
    #endif
}

/// A repo's open issues and pull requests, for its GitHub page. Loaded
/// when the page is looked at and kept, so coming back shows the last
/// answer at once while a fresh one loads.
@MainActor @Observable
final class GitHubLists {
    static let shared = GitHubLists()

    struct Lists: Equatable {
        var issues: [GitHubIssue] = []
        var pulls: [GitHubPullRequest] = []
        var loaded: Date?
        var isLoading = false
        /// Why the last try failed. The lists are then the ones before it.
        var problem: GitHubProblem?
        /// The repo has issues turned off. Not a failure: its pull
        /// requests load all the same.
        var issuesDisabled = false
    }

    private var lists: [URL: Lists] = [:]

    func lists(for repo: URL) -> Lists { lists[repo.standardizedFileURL] ?? Lists() }

    /// How many of each a list asks for. A repo with more shows the ones
    /// changed most recently.
    static let limit = 100

    /// Asks GitHub for both lists. A try already under way is left to finish.
    func load(repo: URL) async {
        let key = repo.standardizedFileURL
        guard lists[key]?.isLoading != true else { return }
        lists[key, default: Lists()].isLoading = true
        async let issues = GitHubCLI.ask(["issue", "list", "--state", "open", "--limit", "\(Self.limit)", "--json", GitHubIssue.jsonFields], in: repo)
        async let pulls = GitHubCLI.ask(["pr", "list", "--state", "open", "--limit", "\(Self.limit)", "--json", GitHubPullRequest.jsonFields], in: repo)
        let (issueAnswer, pullAnswer) = await (issues, pulls)
        var current = lists[key] ?? Lists()
        current.isLoading = false
        current.problem = nil
        switch issueAnswer {
        case .success(let data):
            current.issues = GitHubIssue.parseList(data)
            current.issuesDisabled = false
        case .failure(.issuesDisabled):
            current.issues = []
            current.issuesDisabled = true
        case .failure(let problem): current.problem = problem
        }
        switch pullAnswer {
        case .success(let data): current.pulls = GitHubPullRequest.parseList(data)
        case .failure(let problem): current.problem = problem
        }
        if current.problem == nil { current.loaded = Date() }
        lists[key] = current
    }

    /// Loads unless the lists are fresher than `age` seconds.
    func loadIfStale(repo: URL, olderThan age: TimeInterval = 60) async {
        if let loaded = lists(for: repo).loaded, Date().timeIntervalSince(loaded) < age { return }
        await load(repo: repo)
    }

    /// One pull request by number, open or not, for `bench agent --pr`.
    nonisolated static func pull(_ number: Int, repo: URL) async -> Result<GitHubPullRequest, GitHubProblem> {
        switch await GitHubCLI.ask(["pr", "view", "\(number)", "--json", GitHubPullRequest.jsonFields], in: repo) {
        case .success(let data):
            guard let pull = GitHubPullRequest.parseOne(data) else { return .failure(.other("GitHub has no pull request #\(number) here.")) }
            return .success(pull)
        case .failure(let problem):
            return .failure(problem)
        }
    }

    #if DEBUG
    func setForTesting(_ value: Lists, for repo: URL) { lists[repo.standardizedFileURL] = value }
    #endif
}
