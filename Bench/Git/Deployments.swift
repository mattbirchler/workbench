import AppKit
import Foundation
import Observation

/// Where a merged pull request's deploy stands, as the host (Railway,
/// Vercel, Netlify, Render, and others) reports it to GitHub.
nonisolated struct DeployInfo: Equatable, Sendable {
    enum State: Sendable { case deploying, succeeded, failed }

    var state: State
    var prNumber: Int
    var prTitle: String
    /// Each place the commit deploys to, like "birchfeed / production".
    var environments: [String]
    var failing: [String] = []
    /// The host's page for the deploy: its logs when it failed, the live
    /// site or dashboard otherwise.
    var url: URL?
    var finishedAt: Date?

    var summary: String {
        let places = environments.joined(separator: ", ")
        switch state {
        case .deploying: return "Deploying PR #\(prNumber) to \(places)"
        case .succeeded: return "PR #\(prNumber) deployed to \(places)"
        case .failed: return "PR #\(prNumber) failed to deploy to " + failing.joined(separator: ", ")
        }
    }
}

/// Follows a merged pull request's commit through its deploy, using the
/// GitHub Deployments that hosting services post for each commit they
/// deploy. Repos that never had a deployment are dropped after one look.
@Observable
final class Deployments {
    /// Keyed by the repo's own project (a worktree's parent), so the status
    /// stays visible after the merged worktree is cleaned up.
    private(set) var info: [UUID: DeployInfo] = [:]
    /// Called with the project's id and name when a deploy succeeds or fails.
    @ObservationIgnored var onFinished: ((UUID, String, DeployInfo) -> Void)?

    private struct Watch {
        var repo: String
        var sha: String
        var projectID: UUID
        var name: String
        var prNumber: Int
        var prTitle: String
        var started = Date.now
        /// Set once the deploy has failed. Bench keeps looking while the
        /// failure is on the row, because a host can retry the same commit
        /// or a newer commit can replace it.
        var failedAt: Date?
        var lastFetch = Date.distantPast
    }
    @ObservationIgnored private var watches: [String: Watch] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var timer: Timer?

    /// How long to wait for a host to start deploying the commit.
    private static let startWait: TimeInterval = 10 * 60
    /// How long a deploy can run before Bench stops following it.
    private static let runWait: TimeInterval = 45 * 60
    /// How long a finished deploy stays on the project's row.
    private static let shownSucceeded: TimeInterval = 15 * 60
    private static let shownFailed: TimeInterval = 60 * 60
    /// How often to look again at a deploy that failed.
    private static let failedRecheck: TimeInterval = 60

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Starts following the deploy of a merged PR's commit.
    func watch(projectID: UUID, name: String, pr: PullRequestInfo) {
        guard let sha = pr.mergeCommit, let repo = Self.repo(from: pr.url), watches[sha] == nil else { return }
        watches[sha] = Watch(repo: repo, sha: sha, projectID: projectID, name: name, prNumber: pr.number, prTitle: pr.title)
        fetch(sha)
    }

    /// "owner/repo" from a pull request's address.
    nonisolated static func repo(from url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        return parts[0] + "/" + parts[1]
    }

    private func tick() {
        for (sha, watch) in watches {
            if let failedAt = watch.failedAt {
                if Date.now.timeIntervalSince(failedAt) > Self.shownFailed {
                    watches[sha] = nil
                    continue
                }
                if Date.now.timeIntervalSince(watch.lastFetch) < Self.failedRecheck { continue }
            }
            fetch(sha)
        }
        // Let finished deploys fade from the sidebar after a while.
        for (id, deploy) in info {
            guard let finished = deploy.finishedAt else { continue }
            let shown = deploy.state == .failed ? Self.shownFailed : Self.shownSucceeded
            if Date.now.timeIntervalSince(finished) > shown { info[id] = nil }
        }
    }

    private func fetch(_ sha: String) {
        guard let watch = watches[sha], !inFlight.contains(sha), let gh = PullRequests.ghPath else { return }
        inFlight.insert(sha)
        watches[sha]?.lastFetch = .now
        Task.detached(priority: .utility) {
            let result = Self.load(gh: gh, repo: watch.repo, sha: sha)
            await MainActor.run { [weak self] in
                self?.inFlight.remove(sha)
                self?.apply(result, to: watch)
            }
        }
    }

    private func apply(_ result: LoadResult, to watch: Watch) {
        guard watches[watch.sha] != nil else { return }
        if watch.failedAt != nil {
            applyAfterFailure(result, to: watch)
            return
        }
        let age = Date.now.timeIntervalSince(watch.started)
        switch result {
        case .failed:
            // gh couldn't answer this time (offline, rate limited). Try
            // again next tick, within the same time limits.
            if age > Self.runWait { stop(watch) }
        case .repoNeverDeploys:
            stop(watch)
        case .notStarted:
            if age > Self.startWait { stop(watch) }
        case .replaced:
            // A newer deploy already took this commit's place.
            stop(watch)
        case .environments(let environments):
            var deploy = Self.summarize(environments, prNumber: watch.prNumber, prTitle: watch.prTitle)
            switch deploy.state {
            case .deploying:
                if age > Self.runWait {
                    stop(watch)
                    return
                }
            case .succeeded:
                deploy.finishedAt = .now
                watches[watch.sha] = nil
                onFinished?(watch.projectID, watch.name, deploy)
            case .failed:
                deploy.finishedAt = .now
                watches[watch.sha]?.failedAt = .now
                onFinished?(watch.projectID, watch.name, deploy)
            }
            if info[watch.projectID] != deploy { info[watch.projectID] = deploy }
        }
    }

    /// A failed deploy stays on the row for a while. Meanwhile the host may
    /// retry it, or a newer commit may deploy over it, so keep looking and
    /// let the row follow.
    private func applyAfterFailure(_ result: LoadResult, to watch: Watch) {
        let shown = info[watch.projectID]
        let ours = shown?.prNumber == watch.prNumber
        switch result {
        case .failed, .notStarted, .repoNeverDeploys:
            return
        case .replaced:
            watches[watch.sha] = nil
            if ours, shown?.state == .failed { info[watch.projectID] = nil }
        case .environments(let environments):
            // Something newer (another merge) owns the row now.
            guard ours else {
                watches[watch.sha] = nil
                return
            }
            var deploy = Self.summarize(environments, prNumber: watch.prNumber, prTitle: watch.prTitle)
            switch deploy.state {
            case .failed:
                // Still failed. Keep the time it first failed so it fades
                // on schedule.
                deploy.finishedAt = shown?.finishedAt
            case .deploying:
                // A retry. Follow it like a fresh deploy.
                watches[watch.sha]?.failedAt = nil
                watches[watch.sha]?.started = .now
            case .succeeded:
                deploy.finishedAt = .now
                watches[watch.sha] = nil
                onFinished?(watch.projectID, watch.name, deploy)
            }
            if shown != deploy { info[watch.projectID] = deploy }
        }
    }

    private func stop(_ watch: Watch) {
        watches[watch.sha] = nil
        if info[watch.projectID]?.finishedAt == nil, info[watch.projectID]?.prNumber == watch.prNumber {
            info[watch.projectID] = nil
        }
    }

    // MARK: - Asking GitHub

    /// One place a commit deploys to, and its latest status.
    nonisolated struct Environment: Equatable, Sendable {
        var name: String
        /// pending, queued, in_progress, success, inactive, failure, or
        /// error. Nil before the host posts its first status.
        var state: String?
        var environmentURL: URL?
        var logURL: URL?
        /// Set when the latest status says failure but the environment has
        /// moved on anyway (see `resolveFailure`).
        var resolution: FailureResolution?
    }

    /// Why a "failure" status no longer stands.
    nonisolated enum FailureResolution: Equatable, Sendable {
        /// The host made this deploy the live one: it retired the deploy
        /// that was live before. Railway posts "failure" for a redeploy of a
        /// failed commit even when the redeploy succeeds, so its latest
        /// status can't be taken at its word.
        case live
        /// A newer deploy to the same environment succeeded.
        case replaced
    }

    nonisolated enum LoadResult: Equatable, Sendable {
        case failed
        case repoNeverDeploys
        case notStarted
        /// Every place the commit failed to deploy has since had a newer
        /// deploy succeed, and nothing else is in flight.
        case replaced
        case environments([Environment])
    }

    nonisolated static func summarize(_ environments: [Environment], prNumber: Int, prTitle: String) -> DeployInfo {
        let environments = environments.filter { $0.resolution != .replaced }
        let failing = environments.filter { ["failure", "error"].contains($0.state) && $0.resolution == nil }
        let running = environments.filter {
            $0.resolution == nil && !["failure", "error", "success", "inactive"].contains($0.state ?? "")
        }
        let state: DeployInfo.State = !failing.isEmpty ? .failed : !running.isEmpty ? .deploying : .succeeded
        let url = state == .failed
            ? failing.first.flatMap { $0.logURL ?? $0.environmentURL }
            : environments.lazy.compactMap { $0.environmentURL ?? $0.logURL }.first
        return DeployInfo(state: state, prNumber: prNumber, prTitle: prTitle,
                          environments: environments.map(\.name), failing: failing.map(\.name), url: url)
    }

    /// A deployment in an environment's history and its latest status.
    nonisolated struct HistoryEntry: Equatable, Sendable {
        var id: Int
        var state: String?
        var at: Date?
    }

    /// Decides whether a deploy whose latest status is a failure has been
    /// overtaken. `history` is the environment's deployments, newest first,
    /// with their latest statuses. `attemptStarted` is when this deploy's
    /// latest attempt began (its newest pending, queued or in_progress
    /// status).
    ///
    /// GitHub keeps one live deployment per environment: when a deploy goes
    /// live, the one before it is marked inactive. So
    /// - a newer deployment that succeeded (or has itself since been retired)
    ///   means this one was replaced, and
    /// - the last good deployment before this one going inactive after this
    ///   attempt started means this one went live, whatever its own status
    ///   says.
    nonisolated static func resolveFailure(id: Int, attemptStarted: Date?, history: [HistoryEntry]) -> FailureResolution? {
        let index = history.firstIndex { $0.id == id }
        let newer = history[..<(index ?? history.endIndex)]
        if newer.contains(where: { ["success", "inactive"].contains($0.state) }) { return .replaced }
        guard let index, let attemptStarted else { return nil }
        // The deploy that was live before this one: skip older ones that
        // never went live.
        guard let previous = history[(index + 1)...].first(where: { ["success", "inactive"].contains($0.state) }),
              previous.state == "inactive", let retired = previous.at, retired >= attemptStarted else { return nil }
        return .live
    }

    nonisolated static func load(gh: String, repo: String, sha: String) -> LoadResult {
        guard let deployments = api(gh: gh, "repos/\(repo)/deployments?sha=\(sha)&per_page=30") as? [[String: Any]] else {
            return .failed
        }
        if deployments.isEmpty {
            // Hosts take a few seconds to pick up a push. Keep waiting only
            // if this repo has ever had a deploy.
            guard let any = api(gh: gh, "repos/\(repo)/deployments?per_page=1") as? [[String: Any]] else { return .failed }
            return any.isEmpty ? .repoNeverDeploys : .notStarted
        }
        // Newest first. A redeploy of the same commit replaces the older
        // one for that environment.
        var seen = Set<String>()
        var environments: [Environment] = []
        for deployment in deployments {
            guard let id = deployment["id"] as? Int else { continue }
            let name = deployment["environment"] as? String ?? "deploy"
            guard seen.insert(name).inserted else { continue }
            guard let statuses = api(gh: gh, "repos/\(repo)/deployments/\(id)/statuses?per_page=100") as? [[String: Any]] else {
                return .failed
            }
            var environment = environment(name: name, status: statuses.first)
            if ["failure", "error"].contains(environment.state) {
                guard let history = history(gh: gh, repo: repo, environment: name, through: id) else { return .failed }
                let attempt = statuses.first { ["pending", "queued", "in_progress"].contains($0["state"] as? String) }
                let attemptStarted = (attempt?["created_at"] ?? deployment["created_at"]).flatMap(date)
                environment.resolution = resolveFailure(id: id, attemptStarted: attemptStarted, history: history)
            }
            environments.append(environment)
        }
        // Every failure was overtaken by a newer deploy: nothing to show.
        let replaced = environments.filter { $0.resolution == .replaced }
        if !replaced.isEmpty,
           environments.allSatisfy({ $0.resolution == .replaced || ["success", "inactive"].contains($0.state) }) {
            return .replaced
        }
        return .environments(environments)
    }

    /// The environment's recent deployments, newest first, each with its
    /// latest status. Reads only as far as it needs to: every deployment
    /// newer than `id`, and older ones until one that went live.
    private nonisolated static func history(gh: String, repo: String, environment: String, through id: Int) -> [HistoryEntry]? {
        let name = environment.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? environment
        guard let deployments = api(gh: gh, "repos/\(repo)/deployments?environment=\(name)&per_page=10") as? [[String: Any]] else {
            return nil
        }
        var entries: [HistoryEntry] = []
        for deployment in deployments {
            guard let other = deployment["id"] as? Int else { continue }
            if other == id {
                entries.append(HistoryEntry(id: other, state: "failure", at: nil))
                continue
            }
            guard let statuses = api(gh: gh, "repos/\(repo)/deployments/\(other)/statuses?per_page=1") as? [[String: Any]] else {
                return nil
            }
            let latest = statuses.first
            let entry = HistoryEntry(id: other, state: latest?["state"] as? String, at: (latest?["created_at"]).flatMap(date))
            entries.append(entry)
            // A newer one that went live, or the live one before ours, is
            // all `resolveFailure` needs.
            if ["success", "inactive"].contains(entry.state) { break }
        }
        return entries
    }

    private nonisolated static func date(_ value: Any) -> Date? {
        (value as? String).flatMap { try? Date($0, strategy: .iso8601) }
    }

    nonisolated static func environment(name: String, status: [String: Any]?) -> Environment {
        func url(_ key: String) -> URL? {
            (status?[key] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        }
        return Environment(name: name, state: status?["state"] as? String,
                           environmentURL: url("environment_url"), logURL: url("log_url") ?? url("target_url"))
    }

    private nonisolated static func api(gh: String, _ path: String) -> Any? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = ["api", path]
        process.environment = Tools.environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
