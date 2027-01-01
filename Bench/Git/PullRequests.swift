import AppKit
import Foundation
import Observation

/// The GitHub pull request for a project's current branch, and its checks.
nonisolated struct PullRequestInfo: Equatable, Sendable {
    enum State: Sendable { case open, draft, merged, closed }
    enum Checks: Sendable { case none, pending, passing, failing }

    var number: Int
    var title: String
    var url: URL
    var state: State
    var checks: Checks
    var passedCount = 0
    var totalCount = 0
    var failingNames: [String] = []
    /// The branch it merges into, without a remote: "main".
    var base: String?
    /// The last commit on the PR's branch, as GitHub knows it.
    var headCommit: String?
    /// The commit the merge made on the base branch, which is what gets
    /// deployed.
    var mergeCommit: String?
    var mergedAt: Date?

    var summary: String {
        var text = "PR #\(number): \(title)"
        switch state {
        case .draft: text += "\nDraft"
        case .merged: text += "\nMerged"
        case .closed: text += "\nClosed"
        case .open: break
        }
        switch checks {
        case .none: break
        case .pending: text += "\nChecks running (\(passedCount) of \(totalCount) passed so far)"
        case .passing: text += "\nAll \(totalCount) checks passed"
        case .failing: text += "\nFailing: " + failingNames.joined(separator: ", ")
        }
        return text
    }
}

/// Asks the GitHub CLI (`gh`) about each project's branch. Projects that
/// aren't on GitHub, or a Mac without `gh`, simply show nothing.
@Observable
final class PullRequests {
    private(set) var info: [UUID: PullRequestInfo] = [:]
    /// Pull requests to merge once their checks pass, by project: the PR's
    /// number and what to send Claude then. Workbench does the waiting, so
    /// Claude isn't stuck watching CI.
    private(set) var mergeWhenReady: [UUID: PendingMerge] = [:]

    struct PendingMerge: Equatable {
        var number: Int
        var prompt: String
    }

    /// Called with the project's id and name when a PR's checks go from
    /// running to passed or failed, and whether it was waiting to merge
    /// (it's merging now if they passed).
    @ObservationIgnored var onChecksFinished: ((UUID, String, PullRequestInfo, _ waitingToMerge: Bool) -> Void)?
    /// Called when a pull request waiting to merge has passed its checks,
    /// with the project's id and the prompt to send Claude.
    @ObservationIgnored var onReadyToMerge: ((UUID, String) -> Void)?
    /// Called once a PR is seen merged, with the repo's own project (a
    /// worktree's parent) and its name. `justNow` is true when it was
    /// open a moment ago, and false for a merge found already done at launch.
    @ObservationIgnored var onMerged: ((UUID, String, PullRequestInfo, _ justNow: Bool) -> Void)?

    private struct Entry {
        var root: URL
        var name: String
        var branch: String
        /// The repo's own project: a worktree's parent, or the project.
        var homeID: UUID
        var repoName: String
        var checked: Date?
        /// When the branch was switched to or its PR or last commit changed.
        /// For a few minutes after, a PR (or its checks) may still be on
        /// the way, so it's checked as often as running checks are.
        var changed: Date
        /// The branch's last commit on GitHub, when everything here is
        /// pushed. A new one can mean a new pull request.
        var pushed: String?
        /// GitHub couldn't be asked last time, so what's shown may be old.
        var failed = false
    }
    @ObservationIgnored private var entries: [UUID: Entry] = [:]
    @ObservationIgnored private var inFlight: Set<UUID> = []
    /// Waiting for a free slot, oldest first.
    @ObservationIgnored private var queued: [UUID] = []
    /// How many `gh` calls run at once. Coming back to the app with dozens
    /// of branches used to start one per branch, all together.
    private static let maxInFlight = 3
    @ObservationIgnored private var timer: Timer?

    nonisolated static var ghPath: String? { GitHubCLI.path }

    init() {
        timer = Timer.repeating(every: 15) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStale() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStale(comingBack: true) }
        }
    }

    /// Merges the project's pull request once its checks pass. Only while
    /// they're running; otherwise there's nothing to wait for.
    func mergeWhenReady(_ projectID: UUID, prompt: String) {
        guard let pr = info[projectID], pr.state == .open, pr.checks == .pending else { return }
        mergeWhenReady[projectID] = PendingMerge(number: pr.number, prompt: prompt)
    }

    func cancelMerge(_ projectID: UUID) {
        mergeWhenReady[projectID] = nil
    }

    /// The branch a project's pull request merges into, and the branch
    /// it's for.
    func base(for projectID: UUID) -> PullRequestBase? {
        guard let pr = info[projectID], let base = pr.base, let branch = entries[projectID]?.branch else { return nil }
        return PullRequestBase(branch: branch, name: base, url: pr.url)
    }

    /// For tests: what GitHub last said about a project's pull request.
    func setInfoForTesting(_ pr: PullRequestInfo?, for projectID: UUID) {
        info[projectID] = pr
    }

    /// Call when a project's branch is known or changes.
    func track(_ project: Project, branch: String?, baseRef: String?, pushed: String? = nil) {
        // First, as the base may be this branch's own pull request's, and
        // a fork's can have the same name.
        if let branch, let entry = entries[project.id], entry.branch == branch {
            guard let pushed, pushed != entry.pushed else { return }
            entries[project.id]?.pushed = pushed
            // What was there at launch isn't a push.
            guard entry.pushed != nil || entry.checked != nil, pushed != info[project.id]?.headCommit else { return }
            entries[project.id]?.changed = .now
            fetch(project.id)
            return
        }
        // The base branch (like main) usually has no PR of its own.
        guard let branch, branch != baseRef?.split(separator: "/").last.map(String.init) else {
            leaveBranch(project.id)
            entries[project.id] = nil
            // Writing nil over nil still tells every view that reads these
            // to redraw, and this runs for each project on its base branch
            // whenever its git status refreshes.
            if info[project.id] != nil { info[project.id] = nil }
            if mergeWhenReady[project.id] != nil { mergeWhenReady[project.id] = nil }
            return
        }
        // A switch to a new branch may be followed by a PR; the branches
        // picked up at launch are just checked as usual.
        let switched = entries[project.id] != nil
        leaveBranch(project.id)
        mergeWhenReady[project.id] = nil
        entries[project.id] = Entry(root: project.url, name: project.name, branch: branch,
                                    homeID: project.parentID ?? project.id, repoName: project.repoName,
                                    changed: switched ? .now : .distantPast, pushed: pushed)
        info[project.id] = nil
        fetch(project.id)
    }

    func forget(keeping ids: Set<UUID>) {
        for id in entries.keys where !ids.contains(id) {
            entries[id] = nil
            info[id] = nil
            mergeWhenReady[id] = nil
        }
    }

    /// Merging often switches the project back to main before the next
    /// check, so look once more at a branch whose PR was still open.
    private func leaveBranch(_ id: UUID) {
        guard let entry = entries[id], let pr = info[id], pr.state == .open || pr.state == .draft,
              let gh = Self.ghPath else { return }
        Task.detached(priority: .utility) {
            guard case .found(let result) = Self.load(gh: gh, root: entry.root, branch: entry.branch) else { return }
            await MainActor.run { [weak self] in self?.noticeMerge(entry, old: pr, new: result) }
        }
    }

    private func noticeMerge(_ entry: Entry, old: PullRequestInfo?, new: PullRequestInfo) {
        guard new.state == .merged, old?.state != .merged else { return }
        // On launch every merged branch shows up as new. Only recent merges
        // can still be deploying.
        if old == nil, new.mergedAt.map({ Date.now.timeIntervalSince($0) > 30 * 60 }) ?? true { return }
        onMerged?(entry.homeID, entry.repoName, new, old != nil)
    }

    /// How long an answer about a branch is good for, or nil when there's
    /// no reason to ask again.
    ///
    /// Running checks, and a PR or checks that may be on their way, are
    /// asked about every 15 seconds even in the background, so Bench can
    /// say when checks finish (and merge one that's waiting). The rest
    /// waits until someone's `looking`: an open PR every minute, a branch
    /// with none every five, and a closed one, which could be reopened,
    /// every half hour. A merged one is done until something new is pushed.
    /// `comingBack` to the app wants fresher answers, but a quick switch
    /// away and back doesn't ask about every branch again.
    static func interval(info: PullRequestInfo?, failed: Bool, pushed: String?, sinceChange: TimeInterval,
                         looking: Bool, comingBack: Bool) -> TimeInterval? {
        // Pushed to since its PR was merged or closed: there may be a new one.
        let movedOn = pushed != nil && pushed != info?.headCommit
        let isDone = info.map { $0.state == .merged || $0.state == .closed } ?? false
        let awaited = info.map { $0.state == .open && $0.checks == .none } ?? true
        if info?.checks == .pending, !isDone { return comingBack ? 30 : 15 }
        if awaited || (isDone && movedOn), sinceChange < 3 * 60 { return comingBack ? 30 : 15 }
        guard looking else { return nil }
        if failed { return comingBack ? 30 : 60 }
        guard let info, !(isDone && movedOn) else { return comingBack ? 60 : 5 * 60 }
        switch info.state {
        case .open, .draft: return comingBack ? 30 : 60
        case .closed: return 30 * 60
        case .merged: return nil
        }
    }

    /// Asks again about the branches whose answers have gone stale.
    private func refreshStale(comingBack: Bool = false) {
        // Workbench can be in front with nobody at the Mac. A paired device
        // showing this Mac counts as somebody.
        let looking = NSApp.isActive && (comingBack || Attention.shared.remoteWatching || !Attention.shared.isUnattended)
        // Running checks first, since they're the ones likely to change.
        let order = entries.sorted { a, b in
            (info[a.key]?.checks == .pending ? 0 : 1) < (info[b.key]?.checks == .pending ? 0 : 1)
        }
        for (id, entry) in order {
            guard let interval = Self.interval(info: info[id], failed: entry.failed, pushed: entry.pushed,
                                               sinceChange: Date.now.timeIntervalSince(entry.changed),
                                               looking: looking, comingBack: comingBack) else { continue }
            if entry.checked.map({ Date.now.timeIntervalSince($0) >= interval }) ?? true {
                fetch(id)
            }
        }
    }

    private func fetch(_ id: UUID) {
        guard let entry = entries[id], !inFlight.contains(id), let gh = Self.ghPath else { return }
        guard inFlight.count < Self.maxInFlight else {
            if !queued.contains(id) { queued.append(id) }
            return
        }
        queued.removeAll { $0 == id }
        inFlight.insert(id)
        Task.detached(priority: .utility) {
            let answer = Self.load(gh: gh, root: entry.root, branch: entry.branch)
            await MainActor.run { [weak self] in
                guard let self else { return }
                inFlight.remove(id)
                while inFlight.count < Self.maxInFlight, !queued.isEmpty { fetch(queued.removeFirst()) }
                // Ignore answers for a branch we've since moved off.
                guard entries[id]?.branch == entry.branch else { return }
                entries[id]?.checked = .now
                let old = info[id], result: PullRequestInfo?
                switch answer {
                case .found(let pr): result = pr
                case .none: result = nil
                case .failed:
                    // Not news: keep what's shown and ask again later.
                    entries[id]?.failed = true
                    return
                }
                entries[id]?.failed = false
                // The first answer for a branch isn't a change.
                if entry.checked != nil, old?.number != result?.number || old?.headCommit != result?.headCommit {
                    entries[id]?.changed = .now
                }
                if old != result { info[id] = result }
                if let result { noticeMerge(entry, old: old, new: result) }
                let wasWaiting = mergeWhenReady[id] != nil
                settleMerge(id, result)
                if let old, let result, old.number == result.number, old.checks == .pending,
                   result.checks == .passing || result.checks == .failing {
                    onChecksFinished?(id, entry.name, result, wasWaiting)
                }
            }
        }
    }

    /// Acts on a pull request waiting to merge, once there's news: sends
    /// the merge when its checks pass, and gives up when they fail, go
    /// away, or the pull request isn't the open one it was. Returns
    /// whether it sent the merge.
    @discardableResult
    func settleMerge(_ id: UUID, _ pr: PullRequestInfo?) -> Bool {
        // No answer (offline, gh hiccup) isn't news. Wait for the next one.
        guard let pending = mergeWhenReady[id], let pr else { return false }
        guard pr.number == pending.number, pr.state == .open else {
            mergeWhenReady[id] = nil
            return false
        }
        switch pr.checks {
        case .pending:
            return false
        case .passing:
            mergeWhenReady[id] = nil
            onReadyToMerge?(id, pending.prompt)
            return true
        case .failing, .none:
            mergeWhenReady[id] = nil
            return false
        }
    }

    /// What GitHub said about a branch.
    nonisolated enum Answer: Equatable, Sendable {
        case found(PullRequestInfo)
        /// It has no pull request, or the repo isn't on GitHub.
        case none
        /// Offline, not signed in, or GitHub had a problem.
        case failed
    }

    /// What it means that `gh pr view` gave up, from what it said.
    nonisolated static func answer(toError text: String) -> Answer {
        ["no pull requests found", "no git remotes found", "none of the git remotes"]
            .contains { text.localizedCaseInsensitiveContains($0) } ? .none : .failed
    }

    private nonisolated static func load(gh: String, root: URL, branch: String) -> Answer {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = ["pr", "view", branch, "--json", "number,title,url,state,isDraft,statusCheckRollup,baseRefName,headRefOid,mergeCommit,mergedAt"]
        process.currentDirectoryURL = root
        process.environment = Tools.environment
        let pipe = Pipe(), errors = Pipe()
        process.standardOutput = pipe
        process.standardError = errors
        do { try process.run() } catch { return .failed }
        // Read after the output: what it says when it fails is a line or
        // two, far less than a pipe holds.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let problem = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return answer(toError: String(decoding: problem, as: UTF8.self)) }
        return parse(data).map(Answer.found) ?? .failed
    }

    nonisolated static func parse(_ data: Data) -> PullRequestInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = json["number"] as? Int,
              let urlString = json["url"] as? String, let url = URL(string: urlString) else { return nil }
        let state: PullRequestInfo.State
        switch json["state"] as? String {
        case "MERGED": state = .merged
        case "CLOSED": state = .closed
        default: state = (json["isDraft"] as? Bool ?? false) ? .draft : .open
        }
        var result = PullRequestInfo(number: number, title: json["title"] as? String ?? "", url: url, state: state, checks: .none)
        result.base = json["baseRefName"] as? String
        result.headCommit = json["headRefOid"] as? String
        result.mergeCommit = (json["mergeCommit"] as? [String: Any])?["oid"] as? String
        result.mergedAt = (json["mergedAt"] as? String).flatMap { try? Date($0, strategy: .iso8601) }

        var pending = 0
        for check in json["statusCheckRollup"] as? [[String: Any]] ?? [] {
            result.totalCount += 1
            let name = check["name"] as? String ?? check["context"] as? String ?? "check"
            // Check runs (GitHub Actions) have status and conclusion; older
            // status contexts have a single state.
            let outcome: String
            if let status = check["status"] as? String {
                outcome = status == "COMPLETED" ? (check["conclusion"] as? String ?? "") : "PENDING"
            } else {
                outcome = check["state"] as? String ?? ""
            }
            switch outcome {
            case "SUCCESS", "NEUTRAL", "SKIPPED": result.passedCount += 1
            case "PENDING", "EXPECTED", "": pending += 1
            default: result.failingNames.append(name)
            }
        }
        if result.totalCount > 0 {
            result.checks = !result.failingNames.isEmpty ? .failing : pending > 0 ? .pending : .passing
        }
        return result
    }
}
