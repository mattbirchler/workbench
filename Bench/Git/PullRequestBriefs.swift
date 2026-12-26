import BenchKit
import Foundation
import Observation

/// Plain-English briefs of pull requests (`PullRequestBrief`), the page's
/// basic review, written when you ask for one by your agent's small
/// model or the one you picked (`ReviewModels`).
///
/// Nothing is written until you ask on the pull request's page. A brief is
/// kept on disk with the commit it describes, so coming back to it asks
/// nothing, and a pull request that has moved on says so and waits for
/// you to ask again. The model sees the diff, the commit subjects, the
/// title, and the issue or ticket the agent started from when there is
/// one, with lockfiles and generated files left out. Nearly every pull
/// request is read whole; only a very big one is cut to a budget.
///
/// Asking again doesn't start over: the model is shown what the last
/// brief raised, so what you'd ticked off stays ticked, and what the new
/// commits dealt with is listed as resolved.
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
        /// The agent that wrote it, like "Claude", with its model when
        /// you picked one.
        var writer: String
        var files: Int
        var commits: Int
        /// Lockfiles, generated files and pictures the model wasn't shown.
        var skipped: [String] = []
        /// Files it saw only part of, because the diff is big.
        var shortened: [String] = []
        /// The concerns you've ticked off, by id.
        var looked: Set<Int> = []
        /// What the agent was asked for, like "#118", when the brief
        /// says whether it did it. Optional, like the two below, so
        /// briefs saved before they existed still open.
        var request: String?
        /// Concerns the brief before this one raised that the pull
        /// request no longer has, by their titles.
        var resolved: [String]?
        /// The concerns you've asked the agent to fix, by id.
        var fixAsked: Set<Int>?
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
        let reviewer = ReviewModels.reviewer(for: .basic)
        let source = RequestSource(project)
        let before = saved[key]
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                await Self.compose(key: key, root: root, pullRequest: pr, baseRef: baseRef, profile: profile, reviewer: reviewer,
                                   source: source, earlier: before?.brief.concerns ?? [])
            }.value
            writing.remove(key)
            switch result {
            case .success(var next):
                // What you ticked off while it was being written counts too.
                if var old = before {
                    if let now = saved[key], now.commit == old.commit { old.looked = now.looked; old.fixAsked = now.fixAsked }
                    Self.carry(from: old, to: &next)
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

    /// Notes that you asked the agent to fix a concern.
    func setFixAsked(concern id: Int, for project: Project, number: Int) {
        let key = Self.key(root: project.url, number: number)
        guard var item = saved[key] else { return }
        item.fixAsked = (item.fixAsked ?? []).union([id])
        remember(item)
    }

    /// Brings what you did with the last brief over to the one that
    /// replaces it. A concern the model says it raised before keeps its
    /// tick. The ones it didn't raise again are listed as resolved,
    /// when the pull request has moved on since.
    nonisolated static func carry(from old: Saved, to next: inout Saved) {
        let sameCommit = old.commit == next.commit
        var raisedAgain: Set<Int> = []
        for concern in next.brief.concerns {
            guard let number = concern.earlier, old.brief.concerns.indices.contains(number - 1) else { continue }
            let was = old.brief.concerns[number - 1]
            raisedAgain.insert(was.id)
            if old.looked.contains(was.id) { next.looked.insert(concern.id) }
            // A fix you asked for and that hasn't come yet is still asked for.
            if sameCommit, old.fixAsked?.contains(was.id) == true { next.fixAsked = (next.fixAsked ?? []).union([concern.id]) }
        }
        func plain(_ concerns: [PullRequestBrief.Concern]) -> [PullRequestBrief.Concern] {
            concerns.map { var concern = $0; concern.earlier = nil; return concern }
        }
        if sameCommit {
            // The same brief again keeps everything, whatever the model said.
            if plain(old.brief.concerns) == plain(next.brief.concerns) {
                next.looked = old.looked
                next.fixAsked = old.fixAsked
            }
            next.resolved = old.resolved
        } else {
            let gone = old.brief.concerns.filter { !raisedAgain.contains($0.id) }.map(\.title)
            next.resolved = gone.isEmpty ? nil : gone
        }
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

    /// Where to read what the agent was asked for: the issue or ticket
    /// its worktree was started from.
    nonisolated enum RequestSource: Sendable {
        case issue(number: Int, title: String?)
        case ticket(identifier: String, title: String?)

        /// Nil for a project nobody started from an issue or a ticket,
        /// and for an agent that was sent to work on a pull request.
        init?(_ project: Project) {
            if let link = project.github, link.kind == .issue {
                self = .issue(number: link.number, title: link.title)
            } else if let link = project.linear {
                self = .ticket(identifier: link.identifier, title: link.title)
            } else {
                return nil
            }
        }
    }

    /// The issue or ticket as it reads now, or just the title kept when
    /// the agent started if it can't be fetched. Nil without either.
    nonisolated static func request(_ source: RequestSource?, root: URL) async -> PullRequestBrief.Request? {
        switch source {
        case nil:
            return nil
        case .issue(let number, let title):
            struct Issue: Decodable {
                var title: String
                var body: String?
            }
            if let data = try? GitHubCLI.run(["issue", "view", "\(number)", "--json", "title,body"], in: root).get(),
               let issue = try? JSONDecoder().decode(Issue.self, from: data) {
                return .init(label: "#\(number)", title: issue.title, body: issue.body ?? "")
            }
            return title.map { .init(label: "#\(number)", title: $0) }
        case .ticket(let identifier, let title):
            if case .success(let ticket) = await LinearIssues.ticket(identifier, anyones: true) {
                return .init(label: identifier, title: ticket.issue.title, body: ticket.description)
            }
            return title.map { .init(label: identifier, title: $0) }
        }
    }

    private nonisolated static func compose(key: String, root: URL, pullRequest pr: PullRequestInfo, baseRef: String?,
                                            profile: ClaudeProfile, reviewer: ReviewModels.Reviewer,
                                            source requestSource: RequestSource?,
                                            earlier: [PullRequestBrief.Concern]) async -> Result<Saved, Failure> {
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
        let request = await request(requestSource, root: root)
        let input = PullRequestBrief.input(title: pr.title, branch: branch, base: baseRef, commits: source.commits, diff: source.diff,
                                           request: request, earlier: earlier)
        let instructions = PullRequestBrief.instructions(request: request != nil, earlier: !earlier.isEmpty)
        let text: String
        // A whole big pull request takes longer to read than a clipped one
        // did, and a model you picked may be a slower one than the quick one.
        switch AgentRunner.run(input.text, instructions: instructions, model: reviewer.model.map { .named($0) } ?? .small,
                               timeout: reviewer.model == nil ? 300 : 600, profile: profile, agent: reviewer.agent) {
        case .success(let reply): text = reply
        case .failure(.notInstalled):
            return .failure(Failure(message: "Your agent isn't installed, so Workbench can't write this. Install it, then try again."))
        case .failure(.timedOut):
            return .failure(Failure(message: "The agent took too long to answer. Try again."))
        case .failure(.couldNotStart), .failure(.failed):
            return .failure(Failure(message: "The agent couldn't write this. Try again, or run it in a terminal to check you're signed in."))
        case .failure(.emptyReply), .failure(.stopped):
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        guard var brief = try? PullRequestBrief.parse(text) else {
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        // Not asked, so nothing it says about that counts.
        if request == nil { brief.asked = nil }
        let files = ReviewDiff(parsing: source.diff).files.count
        return .success(Saved(key: key, number: pr.number, commit: head, brief: brief, writtenAt: .now,
                              writer: reviewer.name, files: files,
                              commits: source.commits.count, skipped: input.skipped, shortened: input.shortened,
                              request: brief.asked == nil ? nil : request?.label))
    }
}
