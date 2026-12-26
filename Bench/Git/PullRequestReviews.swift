import BenchKit
import Foundation
import Observation

/// Deep reviews of pull requests (`PullRequestReview`): an adversarial
/// read by the model you picked for them (`ReviewModels`), or your
/// agent's strongest, hunting for security holes, slow paths and bugs.
///
/// One is only written when you ask, since it reads a lot and costs a lot
/// more than a brief. The agent runs in the project's folder, where it can
/// read any file to follow the code past the diff but can't change any
/// (`AgentRunner.review`). Like a brief, a review is kept on disk with the
/// commit it describes, and asking again shows the model what the last
/// one found: findings you set aside stay set aside, and the ones the new
/// commits dealt with are listed as resolved.
@Observable
final class PullRequestReviews {
    static let shared = PullRequestReviews()

    /// A review and what it was written from.
    nonisolated struct Saved: Codable, Equatable, Sendable {
        var key: String
        var number: Int
        /// The pull request's last commit when this was written.
        var commit: String
        var review: PullRequestReview
        var writtenAt: Date
        /// How long the agent took.
        var seconds: Int
        /// The agent and model that wrote it, like "Claude Fable".
        var writer: String
        var files: Int
        var commits: Int
        /// Lockfiles, generated files and pictures the model wasn't shown.
        var skipped: [String] = []
        /// Files it saw only part of in the diff.
        var shortened: [String] = []
        /// The findings you've asked the agent to fix, by id.
        var fixAsked: Set<Int> = []
        /// The findings you've said aren't worth fixing, by id.
        var dismissed: Set<Int> = []
        /// Findings the review before this one raised that the pull
        /// request no longer has, by their titles.
        var resolved: [String]?
    }

    private(set) var saved: [String: Saved] = [:]
    /// When each review being written now was started.
    private(set) var writing: [String: Date] = [:]
    /// Why the last try didn't work, by pull request.
    private(set) var problems: [String: String] = [:]

    @ObservationIgnored private var stoppers: [String: AgentRunner.Stopper] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var file = BenchPaths.support.appendingPathComponent("pr-reviews.json")
    private static let keep = 40

    private init() { load() }

    /// For tests: reviews kept in a file of their own.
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

    func review(for project: Project, number: Int) -> Saved? {
        saved[PullRequestBriefs.key(root: project.url, number: number)]
    }

    /// When the review being written now was started, or nil.
    func started(for project: Project, number: Int) -> Date? {
        writing[PullRequestBriefs.key(root: project.url, number: number)]
    }

    func problem(for project: Project, number: Int) -> String? {
        problems[PullRequestBriefs.key(root: project.url, number: number)]
    }

    /// Reviews the pull request as it stands on GitHub, in the background.
    /// Does nothing while one is already being written.
    func write(for project: Project, pullRequest pr: PullRequestInfo, baseRef: String?, profile: ClaudeProfile) {
        let key = PullRequestBriefs.key(root: project.url, number: pr.number)
        guard writing[key] == nil else { return }
        writing[key] = .now
        problems[key] = nil
        let stopper = AgentRunner.Stopper()
        stoppers[key] = stopper
        let root = project.url
        let reviewer = ReviewModels.reviewer(for: .deep)
        let source = PullRequestBriefs.RequestSource(project)
        let before = saved[key]
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                await Self.compose(key: key, root: root, pullRequest: pr, baseRef: baseRef, profile: profile, reviewer: reviewer,
                                   source: source, earlier: before?.review.findings ?? [], stopper: stopper)
            }.value
            writing[key] = nil
            stoppers[key] = nil
            switch result {
            case .success(var next):
                // What you did while it was being written counts too.
                if let old = saved[key] ?? before { Self.carry(from: old, to: &next) }
                remember(next)
            case .failure(let problem):
                problems[key] = problem.message
            }
        }
    }

    /// Stops the review being written now. Nothing is saved.
    func stop(for project: Project, number: Int) {
        stoppers[PullRequestBriefs.key(root: project.url, number: number)]?.stop()
    }

    /// Notes that you asked the agent to fix these findings.
    func setFixAsked(_ ids: Set<Int>, for project: Project, number: Int) {
        let key = PullRequestBriefs.key(root: project.url, number: number)
        guard var item = saved[key] else { return }
        item.fixAsked.formUnion(ids)
        item.dismissed.subtract(ids)
        remember(item)
    }

    /// Sets a finding aside as not worth fixing, or brings it back.
    func setDismissed(_ dismissed: Bool, finding id: Int, for project: Project, number: Int) {
        let key = PullRequestBriefs.key(root: project.url, number: number)
        guard var item = saved[key] else { return }
        if dismissed { item.dismissed.insert(id) } else { item.dismissed.remove(id) }
        remember(item)
    }

    /// Brings what you did with the last review over to the one that
    /// replaces it. A finding the model says it raised before stays set
    /// aside, and stays asked for while the pull request hasn't moved.
    /// The ones it didn't raise again are listed as resolved, when the
    /// pull request has moved on since.
    nonisolated static func carry(from old: Saved, to next: inout Saved) {
        let sameCommit = old.commit == next.commit
        var raisedAgain: Set<Int> = []
        for finding in next.review.findings {
            guard let number = finding.earlier, old.review.findings.indices.contains(number - 1) else { continue }
            let was = old.review.findings[number - 1]
            raisedAgain.insert(was.id)
            if old.dismissed.contains(was.id) { next.dismissed.insert(finding.id) }
            if sameCommit, old.fixAsked.contains(was.id) { next.fixAsked.insert(finding.id) }
        }
        if sameCommit {
            next.resolved = old.resolved
        } else {
            let gone = old.review.findings.filter { !raisedAgain.contains($0.id) }.map(\.title)
            next.resolved = gone.isEmpty ? nil : gone
        }
    }

    /// For tests and previews: a review as if it had been written.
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

    private nonisolated static func compose(key: String, root: URL, pullRequest pr: PullRequestInfo, baseRef: String?,
                                            profile: ClaudeProfile, reviewer: ReviewModels.Reviewer,
                                            source requestSource: PullRequestBriefs.RequestSource?,
                                            earlier: [PullRequestReview.Finding],
                                            stopper: AgentRunner.Stopper) async -> Result<Saved, PullRequestBriefs.Failure> {
        typealias Failure = PullRequestBriefs.Failure
        guard let head = pr.headCommit else {
            return .failure(Failure(message: "GitHub hasn't said which commit this pull request ends on yet. Try again in a moment."))
        }
        guard let source = await PullRequestBriefs.source(root: root, head: head, baseRef: baseRef) else {
            return .failure(Failure(message: "This pull request has commits that aren't on this Mac yet. Pull the branch, then try again."))
        }
        guard !source.diff.isEmpty else {
            return .failure(Failure(message: "This pull request doesn't change any files."))
        }
        let branch = await GitClient(root: root).currentBranch()
        let request = await PullRequestBriefs.request(requestSource, root: root)
        let input = PullRequestReview.input(title: pr.title, branch: branch, base: baseRef, commits: source.commits,
                                            diff: source.diff, request: request, earlier: earlier)
        let started = Date.now
        let text: String
        switch AgentRunner.review(input.text, instructions: PullRequestReview.instructions(earlier: !earlier.isEmpty),
                                  in: root, timeout: 20 * 60, profile: profile, agent: reviewer.agent, model: reviewer.model,
                                  stopper: stopper) {
        case .success(let reply): text = reply
        case .failure(.stopped):
            return .failure(Failure(message: "You stopped the review. Nothing was saved."))
        case .failure(.notInstalled):
            return .failure(Failure(message: "Your agent isn't installed, so Workbench can't review this. Install it, then try again."))
        case .failure(.timedOut):
            return .failure(Failure(message: "The review took more than 20 minutes, so Workbench stopped it. Try again."))
        case .failure(.couldNotStart), .failure(.failed):
            return .failure(Failure(message: "The agent couldn't review this. Try again, or run it in a terminal to check you're signed in."))
        case .failure(.emptyReply):
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        guard let review = try? PullRequestReview.parse(text) else {
            return .failure(Failure(message: "The agent's answer couldn't be read. Try again."))
        }
        return .success(Saved(key: key, number: pr.number, commit: head, review: review, writtenAt: .now,
                              seconds: Int(Date.now.timeIntervalSince(started)), writer: reviewer.name,
                              files: ReviewDiff(parsing: source.diff).files.count, commits: source.commits.count,
                              skipped: input.skipped, shortened: input.shortened))
    }
}
