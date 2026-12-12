import BenchKit
import Foundation
import Observation

/// Plain-English briefs of pull requests (`PullRequestBrief`), written by
/// your agent's small model when you ask for one.
///
/// Nothing is written until you open a pull request's page. A brief is
/// kept on disk with the commit it describes, so coming back to it asks
/// nothing, and a pull request that has moved on says so and waits for
/// you to ask again. The model only ever sees the diff, the commit
/// subjects and the title, with lockfiles and generated files left out
/// and a big diff cut to a budget, so one brief costs about what a short
/// reply does.
@Observable
final class PullRequestBriefs {
    static let shared = PullRequestBriefs()

    /// A brief and what it was written from.
    nonisolated struct Saved: Codable, Equatable, Sendable {
        var key: String
        var number: Int
        /// The pull request's last commit when this was written.
        var commit: String
        var brief: PullRequestBrief
        var writtenAt: Date
        /// The agent that wrote it, like "Claude".
        var writer: String
        var files: Int
        var commits: Int
        /// Lockfiles, generated files and pictures the model wasn't shown.
        var skipped: [String] = []
        /// Files it saw only part of, because the diff is big.
        var shortened: [String] = []
        /// The concerns you've ticked off, by id.
        var looked: Set<Int> = []
    }

    private(set) var saved: [String: Saved] = [:]
    /// Pull requests being written about now.
    private(set) var writing: Set<String> = []
    /// Why the last try didn't work, by pull request.
    private(set) var problems: [String: String] = [:]

    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var file = BenchPaths.support.appendingPathComponent("pr-briefs.json")
    private static let keep = 60

    private init() { load() }

    /// For tests: briefs kept in a file of their own.
    init(file: URL) {
        self.file = file
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        for item in list {
            saved[item.key] = item
            order.append(item.key)
        }
    }

    nonisolated static func key(root: URL, number: Int) -> String { "\(root.path)#\(number)" }

    func brief(for project: Project, number: Int) -> Saved? {
        saved[Self.key(root: project.url, number: number)]
    }

    func isWriting(for project: Project, number: Int) -> Bool {
        writing.contains(Self.key(root: project.url, number: number))
    }

    func problem(for project: Project, number: Int) -> String? {
        problems[Self.key(root: project.url, number: number)]
    }

    /// Writes the brief for a pull request as it stands on GitHub, in the
    /// background. Does nothing while one is already being written.
    func write(for project: Project, pullRequest pr: PullRequestInfo, baseRef: String?, profile: ClaudeProfile) {
        let key = Self.key(root: project.url, number: pr.number)
        guard !writing.contains(key) else { return }
        writing.insert(key)
        problems[key] = nil
        let root = project.url
        let agent = Agents.backgroundAgent
        let writer = Agents.provider(agent)?.name ?? "your agent"
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                await Self.compose(key: key, root: root, pullRequest: pr, baseRef: baseRef, profile: profile, agent: agent, writer: writer)
            }.value
            writing.remove(key)
            switch result {
            case .success(var next):
                // A new brief of the same commit keeps what you ticked off.
                if let old = saved[key], old.commit == next.commit, old.brief.concerns == next.brief.concerns {
                    next.looked = old.looked
                }
                remember(next)
            case .failure(let problem):
                problems[key] = problem.message
            }
        }
    }

    /// Ticks a concern off, or back on.
    func setLooked(_ looked: Bool, concern id: Int, for project: Project, number: Int) {
        let key = Self.key(root: project.url, number: number)
        guard var item = saved[key] else { return }
        if looked { item.looked.insert(id) } else { item.looked.remove(id) }
        remember(item)
    }

    /// For tests and previews: a brief as if it had been written.
    func setForTesting(_ item: Saved) { remember(item) }

    private func remember(_ item: Saved) {
        saved[item.key] = item
        order.removeAll { $0 == item.key }
        order.append(item.key)
        if order.count > Self.keep {
            for old in order.prefix(order.count - Self.keep) { saved[old] = nil }
            order.removeFirst(order.count - Self.keep)
        }
        let list = order.compactMap { saved[$0] }
        if let data = try? JSONEncoder().encode(list) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    // MARK: Writing one

    nonisolated struct Failure: Error {
        var message: String
    }

    /// What a pull request changed, read from the repository on this Mac.
    nonisolated struct Source: Sendable {
        var diff: String
        /// Commit subjects, oldest first.
        var commits: [String]
    }

    /// The pull request's diff against where it left its base, or nil
    /// when its last commit isn't on this Mac.
    nonisolated static func source(root: URL, head: String, baseRef: String?) async -> Source? {
        let client = GitClient(root: root)
        // Prints the hash when the commit is here, and nothing when it isn't.
        guard await client.optionalString(["rev-parse", "--verify", "--quiet", "\(head)^{commit}"]) != nil else { return nil }
        var base: String?
        for candidate in [baseRef, await client.defaultBase()].compactMap({ $0 }) where base == nil {
            base = await client.optionalString(["merge-base", candidate, head])?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let base, !base.isEmpty else { return nil }
        let diff = (try? await client.string(["diff", base, head, "-M", "--no-color", "--no-ext-diff"])) ?? ""
        let commits = await client.commits(range: "\(base)..\(head)").reversed().map(\.subject)
        return Source(diff: diff, commits: Array(commits))
    }

    private nonisolated static func compose(key: String, root: URL, pullRequest pr: PullRequestInfo, baseRef: String?,
                                            profile: ClaudeProfile, agent: AgentID, writer: String) async -> Result<Saved, Failure> {
        guard let head = pr.headCommit else {
            return .failure(Failure(message: "GitHub hasn't said which commit this pull request ends on yet. Try again in a moment."))
        }
        guard let source = await source(root: root, head: head, baseRef: baseRef) else {
            return .failure(Failure(message: "This pull request has commits that aren't on this Mac yet. Pull the branch, then try again."))
        }
        guard !source.diff.isEmpty else {
            return .failure(Failure(message: "This pull request doesn't change any files."))
        }
        let branch = await GitClient(root: root).currentBranch()
        let input = PullRequestBrief.input(title: pr.title, branch: branch, base: baseRef, commits: source.commits, diff: source.diff)
        let text: String
        switch AgentRunner.run(input.text, instructions: PullRequestBrief.instructions, timeout: 180, profile: profile, agent: agent) {
        case .success(let reply): text = reply
        case .failure(.notInstalled):
            return .failure(Failure(message: "Your agent isn't installed, so Workbench can't write this. Install it, then try again."))
        case .failure(.timedOut):
            return .failure(Failure(message: "The agent took too long to answer. Try again."))
        case .failure(.couldNotStart), .failure(.failed):
            return .failure(Failure(message: "The agent couldn't write this. Try again, or run it in a terminal to check you're signed in."))
        case .failure(.emptyReply):
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        guard let brief = try? PullRequestBrief.parse(text) else {
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        let files = ReviewDiff(parsing: source.diff).files.count
        return .success(Saved(key: key, number: pr.number, commit: head, brief: brief, writtenAt: .now,
                              writer: writer, files: files,
                              commits: source.commits.count, skipped: input.skipped, shortened: input.shortened))
    }
}
