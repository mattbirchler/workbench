import Foundation

/// Where a branch stands on its way into the base: one line that says it,
/// and the steps to done with the one it's on. The Mac's Summary draws it as
/// a strip whose steps are also the buttons, and the phone puts the line over
/// its Changes list.
public struct BranchProgress: Equatable, Sendable {
    public enum Step: CaseIterable, Sendable { case commit, push, pullRequest, merge }

    public enum State: Equatable, Sendable {
        case done
        /// The step the branch is waiting on.
        case current
        /// Checks are running. The part of them that has passed.
        case checking(Double)
        case failing
        case upcoming
    }

    public struct Item: Equatable, Sendable {
        public var step: Step
        public var state: State
    }

    public var headline: String
    public var detail: String?
    /// Empty when there's nothing on the branch to take anywhere.
    public var steps: [Item]
    /// True when pulling is what's next, so Pull is the main button.
    public var isToPull = false
    /// "1 to pull", "3 behind main": what else has moved.
    public var notes: [String]

    public init(snapshot: ChangesSnapshot, pullRequest: CompanionPullRequest? = nil, isWaitingToMerge: Bool = false,
                isWorking: Bool = false, deploy: CompanionDeploy? = nil) {
        let base = snapshot.shortBase
        let onBase = snapshot.branch == nil || base == nil || snapshot.branch == base
        let dirty = Set((snapshot.staged + snapshot.unstaged).map(\.path)).count
        // A Mac on an older Bench doesn't send how it stands against the
        // remote, so nothing is claimed about what's pushed.
        let knowsRemote = snapshot.branches != nil
        let ahead = snapshot.aheadOfBase ?? snapshot.commits.count
        let isMerged = pullRequest?.state == .merged
        // The branch on GitHub is often deleted as it merges, which leaves
        // no upstream. That isn't work waiting to be pushed.
        let unpushed = !knowsRemote ? 0 : snapshot.upstream == nil ? (isMerged ? 0 : ahead) : (snapshot.unpushed ?? 0)
        let unpulled = snapshot.unpulled ?? 0
        let behind = onBase || isMerged ? 0 : (snapshot.behindBase ?? 0)

        var current: (step: Step, state: State)?
        if dirty > 0 {
            headline = "\(Self.count(dirty, "file")) to commit"
            detail = isWorking ? "Still being edited"
                : unpushed > 0 ? "Then \(Self.count(unpushed, "commit")) to push"
                : ahead > 0 && !onBase ? "On top of \(Self.count(ahead, "commit"))" : nil
            current = (.commit, .current)
        } else if unpushed > 0 {
            headline = "\(Self.count(unpushed, "commit")) to push"
            detail = "Everything is committed"
            current = (.push, .current)
        } else if let pr = pullRequest {
            // Its number is the link beside this.
            let title = pr.title
            let passed = pr.totalCount > 0 ? "\(pr.passedCount) of \(pr.totalCount) checks passed" : nil
            switch (pr.state, pr.checks) {
            case (.merged, _):
                headline = "Merged into \(base ?? "the base branch")"
                detail = deploy.flatMap { $0.prNumber == pr.number ? Self.deployText($0) : nil } ?? title
            case (.closed, _):
                headline = "Pull request closed"
                detail = title
            case (.draft, _):
                headline = "Draft pull request"
                detail = title
            case (.open, .pending):
                headline = isWaitingToMerge ? "Merging when checks pass" : passed ?? "Checks are running"
                detail = isWaitingToMerge ? passed.map { "\($0) so far" } ?? title : title
                current = (.merge, .checking(pr.totalCount > 0 ? Double(pr.passedCount) / Double(pr.totalCount) : 0))
            case (.open, .failing):
                headline = switch pr.failingNames.count {
                case 0: "Checks are failing"
                case 1: "\(pr.failingNames[0]) is failing"
                default: "\(pr.failingNames.count) checks are failing"
                }
                detail = title
                current = (.merge, .failing)
            case (.open, .passing), (.open, .none):
                headline = "Ready to merge"
                detail = title
                current = (.merge, .current)
            }
        } else if ahead > 0, !onBase {
            headline = "Ready for a pull request"
            detail = Self.count(ahead, "commit") + (knowsRemote ? ", all pushed" : "")
            current = (.pullRequest, .current)
        } else if unpulled > 0 {
            headline = "\(Self.count(unpulled, "commit")) to pull"
            detail = snapshot.upstream.map { "New on \($0)" }
            isToPull = true
        } else if onBase {
            headline = "Up to date"
            detail = snapshot.upstream.flatMap { upstream in snapshot.branch.map { "\($0) matches \(upstream)" } }
        } else {
            headline = "No changes yet"
            detail = base.map { "Nothing here that isn't in \($0)" }
        }

        notes = []
        if unpulled > 0, !isToPull { notes.append("\(unpulled) to pull") }
        if behind > 0, let base { notes.append("\(behind) behind \(base)") }

        // With a pull request there's always something to show, and without
        // one only while the branch has something of its own.
        guard pullRequest != nil || current != nil else {
            steps = []
            return
        }
        let hasPullRequest = pullRequest.map { $0.state != .closed } ?? false
        steps = (onBase && pullRequest == nil ? [.commit, .push] : Step.allCases).map { step in
            if let current, current.step == step { return Item(step: step, state: current.state) }
            let done = switch step {
            case .commit: dirty == 0
            case .push: isMerged && dirty == 0 || knowsRemote && dirty == 0 && unpushed == 0 && snapshot.upstream != nil
            case .pullRequest: hasPullRequest
            case .merge: isMerged && current == nil
            }
            return Item(step: step, state: done ? .done : .upcoming)
        }
    }

    private static func count(_ number: Int, _ word: String) -> String {
        "\(number) \(word)\(number == 1 ? "" : "s")"
    }

    private static func deployText(_ deploy: CompanionDeploy) -> String {
        let to = deploy.place.map { " to \($0)" } ?? ""
        switch deploy.state {
        case .deploying: return "Deploying\(to)"
        case .succeeded: return "Deployed\(to)"
        case .failed: return "Failed to deploy\(to)"
        }
    }
}
