import Foundation

/// An open pull request on a project's GitHub repo, as `gh pr list`
/// reports it. An agent can start from one: to review it, to answer its
/// review, or to fix its checks.
public struct GitHubPullRequest: Equatable, Identifiable, Sendable {
    public enum Checks: String, Equatable, Sendable { case none, pending, passing, failing }

    /// What its reviewers have said so far.
    public enum Review: String, Equatable, Sendable {
        case none, required, approved, changesRequested
    }

    /// What an agent is started on a pull request to do.
    public enum Job: String, CaseIterable, Equatable, Sendable {
        case review, comments, checks

        /// What its button says.
        public var title: String {
            switch self {
            case .review: "Review"
            case .comments: "Address Comments"
            case .checks: "Fix Checks"
            }
        }
    }

    public var number: Int
    public var title: String
    public var url: URL
    /// Who opened it, by login.
    public var author: String?
    public var isDraft: Bool
    /// The branch it would merge, as it's named in the repo it comes from.
    public var head: String
    /// The branch it would merge into.
    public var base: String?
    /// Who owns the repo its branch is in, when that's a fork.
    public var forkOwner: String?
    public var labels: [String]
    public var labelColors: [String: String]
    public var updated: Date?
    public var review: Review
    public var checks: Checks
    public var failingChecks: [String]
    /// The people asked to review it, by login.
    public var reviewers: [String]
    public var additions: Int?
    public var deletions: Int?

    public var id: Int { number }
    public var isFromFork: Bool { forkOwner != nil }

    public init(number: Int, title: String, url: URL, author: String? = nil, isDraft: Bool = false, head: String,
                base: String? = nil, forkOwner: String? = nil, labels: [String] = [], labelColors: [String: String] = [:],
                updated: Date? = nil, review: Review = .none, checks: Checks = .none, failingChecks: [String] = [],
                reviewers: [String] = [], additions: Int? = nil, deletions: Int? = nil) {
        self.number = number
        self.title = title
        self.url = url
        self.author = author
        self.isDraft = isDraft
        self.head = head
        self.base = base
        self.forkOwner = forkOwner
        self.labels = labels
        self.labelColors = labelColors
        self.updated = updated
        self.review = review
        self.checks = checks
        self.failingChecks = failingChecks
        self.reviewers = reviewers
        self.additions = additions
        self.deletions = deletions
    }

    /// What `gh pr list` and `gh pr view` are asked for.
    public static let jsonFields = "number,title,url,author,isDraft,headRefName,baseRefName,headRepositoryOwner,isCrossRepository,labels,updatedAt,reviewDecision,statusCheckRollup,reviewRequests,additions,deletions"

    /// The answer to `gh pr list --json`, in the order GitHub gave.
    public static func parseList(_ data: Data) -> [GitHubPullRequest] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap(parse)
    }

    /// The answer to `gh pr view --json`.
    public static func parseOne(_ data: Data) -> GitHubPullRequest? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap(parse)
    }

    private static func parse(_ json: [String: Any]) -> GitHubPullRequest? {
        guard let number = json["number"] as? Int, let title = json["title"] as? String,
              let url = (json["url"] as? String).flatMap(URL.init(string:)),
              let head = json["headRefName"] as? String, !head.isEmpty else { return nil }
        let labels = GitHubLabels.parse(json["labels"])
        var pr = GitHubPullRequest(number: number, title: title, url: url, head: head)
        pr.author = (json["author"] as? [String: Any])?["login"] as? String
        pr.isDraft = json["isDraft"] as? Bool ?? false
        pr.base = json["baseRefName"] as? String
        if json["isCrossRepository"] as? Bool == true {
            pr.forkOwner = (json["headRepositoryOwner"] as? [String: Any])?["login"] as? String ?? pr.author ?? "fork"
        }
        pr.labels = labels.names
        pr.labelColors = labels.colors
        pr.updated = (json["updatedAt"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
        switch json["reviewDecision"] as? String {
        case "APPROVED": pr.review = .approved
        case "CHANGES_REQUESTED": pr.review = .changesRequested
        case "REVIEW_REQUIRED": pr.review = .required
        default: pr.review = .none
        }
        // People have a login; a team asked to review has a name instead.
        pr.reviewers = (json["reviewRequests"] as? [[String: Any]] ?? []).compactMap { $0["login"] as? String }
        pr.additions = json["additions"] as? Int
        pr.deletions = json["deletions"] as? Int

        var total = 0, pending = 0
        for check in json["statusCheckRollup"] as? [[String: Any]] ?? [] {
            total += 1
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
            case "SUCCESS", "NEUTRAL", "SKIPPED": break
            case "PENDING", "EXPECTED", "": pending += 1
            default: pr.failingChecks.append(name)
            }
        }
        if total > 0 { pr.checks = !pr.failingChecks.isEmpty ? .failing : pending > 0 ? .pending : .passing }
        return pr
    }

    /// The pull request number in "231", "#231" or a pull request's web address.
    public static func number(from text: String) -> Int? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: text), url.scheme != nil, let index = url.pathComponents.firstIndex(of: "pull"),
           index + 1 < url.pathComponents.count {
            text = url.pathComponents[index + 1]
        }
        if text.hasPrefix("#") { text.removeFirst() }
        guard !text.isEmpty, text.allSatisfy(\.isNumber), let number = Int(text), number > 0 else { return nil }
        return number
    }

    /// The local branch an agent works on: the pull request's own, or for
    /// one from a fork, a name that can't land on one of this repo's.
    public var branch: String {
        isFromFork ? "pr-\(number)" : head
    }

    /// Whether it's `login`'s own pull request.
    public func isBy(_ login: String?) -> Bool {
        guard let login, let author else { return false }
        return author.caseInsensitiveCompare(login) == .orderedSame
    }

    /// Whether `login` has been asked to review it.
    public func wantsReview(from login: String?) -> Bool {
        guard let login else { return false }
        return reviewers.contains { $0.caseInsensitiveCompare(login) == .orderedSame }
    }

    /// What an agent would most likely be started on it for, given whose
    /// it is: your own with failing checks or changes asked for gets
    /// those fixed, and anything else gets read.
    public func suggestedJob(for login: String?) -> Job {
        guard isBy(login) else { return .review }
        if checks == .failing { return .checks }
        if review == .changesRequested { return .comments }
        return .review
    }

    /// The first prompt for an agent started on this pull request. Like an
    /// issue's, it points at the pull request rather than quoting it.
    public func prompt(for job: Job) -> String {
        let heading = "pull request #\(number): \(title)\n\(url.absoluteString)"
        switch job {
        case .review:
            return """
            Review \(heading)

            You're on its branch. Read it with `gh pr view \(number) --comments` and `gh pr diff \(number)`, and read the code around what changed. Look for bugs, missing cases and anything that's hard to follow, then tell me what you found, most important first. Don't change any files, and don't post anything to GitHub unless I ask.
            """
        case .comments:
            return """
            Address the review comments on \(heading)

            You're on its branch. Read the reviews with `gh pr view \(number) --comments` and the comments left on lines with `gh api repos/{owner}/{repo}/pulls/\(number)/comments`. Make the changes they ask for, and tell me about any you disagree with instead of making them. Don't reply on GitHub unless I ask.
            """
        case .checks:
            let failing = failingChecks.isEmpty ? "" : " (\(failingChecks.joined(separator: ", ")))"
            return """
            Fix the failing checks on \(heading)

            You're on its branch. See what failed\(failing) with `gh pr checks \(number)`, and read a failed run's output with `gh run view <run id> --log-failed`. Find the cause, fix it, and run the same thing here if you can before you say it's done.
            """
        }
    }

    /// The first prompt for an agent given its own job on this pull
    /// request, in the words of whoever started it.
    public func prompt(saying task: String) -> String {
        """
        Work on pull request #\(number): \(title)
        \(url.absoluteString)

        You're on its branch. Read it with `gh pr view \(number) --comments` before you start.

        \(task.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }

    /// Whether a search matches: by number, title, author, branch or label.
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return true }
        let digits = query.hasPrefix("#") ? String(query.dropFirst()) : query
        if !digits.isEmpty, digits.allSatisfy(\.isNumber), "\(number)".hasPrefix(digits) { return true }
        return title.localizedCaseInsensitiveContains(query) || head.localizedCaseInsensitiveContains(query)
            || author?.localizedCaseInsensitiveContains(query) == true
            || labels.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// Why GitHub couldn't be asked, worked out from what `gh` said.
public enum GitHubProblem: Error, Equatable, Sendable {
    /// The GitHub CLI isn't installed.
    case noCLI
    /// It's installed, but nobody is signed in.
    case signedOut
    /// The folder has no remote on GitHub.
    case notOnGitHub
    /// The repo has issues turned off. Its pull requests are still there.
    case issuesDisabled
    /// Anything else, in `gh`'s words.
    case other(String)

    /// From what `gh` wrote to standard error when it failed.
    public static func from(stderr: String) -> GitHubProblem {
        let text = stderr.lowercased()
        if text.contains("gh auth login") || text.contains("not logged in") || text.contains("authentication") || text.contains("bad credentials") {
            return .signedOut
        }
        if text.contains("no git remotes") || text.contains("not a git repository") || text.contains("known github host")
            || text.contains("could not determine") || text.contains("unable to determine") {
            return .notOnGitHub
        }
        // "the 'owner/name' repository has disabled issues"
        if text.contains("has disabled issues") { return .issuesDisabled }
        let line = stderr.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return .other(line.isEmpty ? "The GitHub CLI didn't answer." : line)
    }
}

/// A repo on GitHub, like "mattbirchler/workbench".
public struct GitHubRepoName: Equatable, Hashable, Sendable {
    public var owner: String
    public var name: String

    public var slug: String { "\(owner)/\(name)" }
    public var url: URL { URL(string: "https://github.com/\(owner)/\(name)")! }

    public init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    /// From "owner/name".
    public init?(slug: String) {
        let parts = slug.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/")
        guard parts.count == 2 else { return nil }
        self.init(owner: String(parts[0]), name: String(parts[1]))
    }

    /// From a remote's address on github.com, in either spelling:
    /// "git@github.com:owner/name.git" or "https://github.com/owner/name".
    public init?(remote: String) {
        let text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: "github.com", options: .caseInsensitive) else { return nil }
        var path = String(text[range.upperBound...])
        guard path.hasPrefix(":") || path.hasPrefix("/") else { return nil }
        path.removeFirst()
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self.init(owner: String(parts[0]), name: String(parts[1]))
    }

    /// The GitHub repos in what `git remote -v` printed, by remote name,
    /// in git's order and without repeats.
    public static func remotes(in listing: String) -> [(remote: String, repo: GitHubRepoName)] {
        var found: [(String, GitHubRepoName)] = []
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard fields.count >= 2, let repo = GitHubRepoName(remote: String(fields[1])) else { continue }
            let name = String(fields[0])
            if !found.contains(where: { $0.0 == name }) { found.append((name, repo)) }
        }
        return found
    }
}
