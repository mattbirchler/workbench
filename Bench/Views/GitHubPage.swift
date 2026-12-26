import BenchKit
import SwiftUI

/// A project's GitHub repo in a tab: its open issues and pull requests,
/// one line each, the way the Tickets page lists Linear's. Point at one
/// to start an agent on it: an issue gets a new branch and worktree, and
/// a pull request gets a worktree on its own branch, to review it, answer
/// its review or fix its checks. One that already has an agent takes you
/// there instead. A number opens it on GitHub.
struct GitHubPage: View {
    enum Section: String { case issues, pulls }

    /// Whose issues or pull requests the list shows.
    enum Scope: String, CaseIterable {
        case all, mine, review

        func title(in section: Section) -> String {
            switch (self, section) {
            case (.all, _): "All Open"
            case (.mine, .issues): "Assigned to Me"
            case (.mine, .pulls): "Opened by Me"
            case (.review, _): "Waiting on My Review"
            }
        }
    }

    @Environment(AppStore.self) private var store
    @Environment(TerminalManager.self) private var terminals
    @Environment(PullRequests.self) private var pullRequests
    let project: Project

    @State private var section: Section
    @State private var scope = Scope.all
    @State private var search = ""
    /// Rows with an agent on its way, by row id.
    @State private var starting: Set<String> = []
    /// Why the last agent couldn't start.
    @State private var startProblem: String?
    @State private var lists = GitHubLists.shared
    @State private var account = GitHubAccount.shared
    @State private var repos = GitHubRepos.shared
    @FocusState private var searchFocused: Bool
    /// The row drawn as if the pointer were on it, for pictures of the page.
    private let pointedAt: String?

    /// Which list each repo's page was last showing, so coming back to
    /// the tab doesn't start over on Issues.
    @MainActor private static var lastSection: [UUID: Section] = [:]

    init(project: Project, section: Section? = nil, pointedAt: String? = nil) {
        self.project = project
        var section = section, pointedAt = pointedAt
        #if DEBUG
        // For pictures of the page in a test copy: BENCH_GITHUB_SECTION=pulls
        // opens on that list, and BENCH_GITHUB_POINT=pull-231 (or issue-41)
        // draws that row as if the pointer were on it.
        let environment = ProcessInfo.processInfo.environment
        section = section ?? environment["BENCH_GITHUB_SECTION"].flatMap(Section.init(rawValue:))
        pointedAt = pointedAt ?? environment["BENCH_GITHUB_POINT"]
        #endif
        self.pointedAt = pointedAt
        _section = State(initialValue: section ?? Self.lastSection[project.parentID ?? project.id] ?? .issues)
    }

    /// The repo's own project: issues and pull requests belong to it, and
    /// new agents branch from it, whichever worktree the tab is open in.
    private var home: Project { store.project(store.rootID(of: project.id)) ?? project }

    private var loaded: GitHubLists.Lists { lists.lists(for: home.url) }

    private var running: GitHubAgent.Running {
        GitHubAgent.running(issues: loaded.issues, pulls: loaded.pulls, parent: home, store: store, pullRequests: pullRequests)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, GitHubLayout.margin)
                .padding(.top, 22)
                .padding(.bottom, 10)
            bar
                .padding(.horizontal, GitHubLayout.margin - 8)
            Rectangle().fill(Theme.Fill.hairline).frame(height: 1)
            if let problem = startProblem ?? staleProblem {
                Text(problem)
                    .font(.ui(size: 12))
                    .foregroundStyle(Theme.Status.failed)
                    .lineLimit(3)
                    .padding(.horizontal, GitHubLayout.margin)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.Status.fill(Theme.Status.failed))
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TerminalTheme.shared.canvas)
        .task(id: home.id) {
            async let who: Void = account.refreshIfUnknown()
            async let where_: Void = repos.look(at: home.url)
            _ = await (who, where_)
            await lists.loadIfStale(repo: home.url)
            #if DEBUG
            // BENCH_GITHUB_OPTIONS=41 opens the New Agent sheet from that issue.
            if let number = ProcessInfo.processInfo.environment["BENCH_GITHUB_OPTIONS"].flatMap(Int.init),
               let issue = loaded.issues.first(where: { $0.number == number }), store.newAgentParentID == nil {
                store.startNewAgent(from: home.id, issue: issue)
            }
            #endif
        }
        .onChange(of: section) { _, now in
            Self.lastSection[home.id] = now
            // Each list has its own choices; one that isn't there falls back.
            if !scopes.contains(scope) { scope = .all }
        }
    }

    /// A failed refresh while the last lists are still showing.
    private var staleProblem: String? {
        guard let problem = loaded.problem, loaded.loaded != nil else { return nil }
        return "Couldn't refresh. \(problem.message)"
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("GitHub")
                .font(.ui(size: Theme.TypeScale.page, weight: .semibold))
                .fixedSize()
            if let info = repos.info(for: home.url) { repoControl(info) }
            Spacer(minLength: 8)
        }
    }

    /// The repo's name, which opens it on GitHub. A clone with more than
    /// one GitHub remote (a fork and where it came from) gets a menu to
    /// choose which one the lists read.
    @ViewBuilder private func repoControl(_ info: GitHubRepos.Info) -> some View {
        if info.choices.count > 1 {
            Menu {
                ForEach(info.choices, id: \.self) { choice in
                    Button {
                        Task {
                            await repos.choose(choice, for: home.url)
                            await lists.load(repo: home.url)
                        }
                    } label: {
                        if choice == info.repo {
                            Label(choice.slug, benchSymbol: "checkmark")
                        } else {
                            Text(verbatim: choice.slug)
                        }
                    }
                }
                Divider()
                Button("Open on GitHub") { NSWorkspace.shared.open(info.repo.url) }
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: info.repo.slug)
                        .font(.ui(size: 13, weight: .medium))
                        .lineLimit(1)
                    Image(benchSymbol: "chevron.up.chevron.down")
                        .font(.ui(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose which repo's issues and pull requests to show")
            .accessibilityLabel("Repository")
            .accessibilityValue(info.repo.slug)
        } else {
            GitHubTextLink(text: info.repo.slug, size: 13, help: "Open \(info.repo.slug) on GitHub") {
                NSWorkspace.shared.open(info.repo.url)
            }
        }
    }

    /// Issues or Pull Requests on the left; whose, refresh and the filter
    /// on the right.
    private var bar: some View {
        HStack(spacing: 10) {
            UnderlineTabs(label: "List", selection: $section, options: [
                (title: loaded.issuesDisabled ? "Issues" : countTitle("Issues", loaded.issues.count), value: Section.issues),
                (title: countTitle("Pull Requests", loaded.pulls.count), value: Section.pulls),
            ])
            Spacer(minLength: 8)
            if loaded.loaded != nil {
                if scopes.count > 1 { scopeMenu }
                if loaded.isLoading {
                    ProgressView().controlSize(.small).frame(width: 26, height: 26)
                } else {
                    Button {
                        startProblem = nil
                        Task { await lists.load(repo: home.url) }
                    } label: {
                        BenchIcon("arrow.clockwise")
                            .font(.ui(size: 12, weight: .medium))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .playsIcons()
                    .foregroundStyle(.secondary)
                    .help("Ask GitHub again")
                    .accessibilityLabel("Refresh")
                }
                searchField
            }
        }
        .padding(.trailing, 8)
        .frame(height: 40)
    }

    private func countTitle(_ name: String, _ count: Int) -> String {
        guard loaded.loaded != nil else { return name }
        return count >= GitHubLists.limit ? "\(name) \(count)+" : "\(name) \(count)"
    }

    /// The choices that make sense: yours only once `gh` has said who you are.
    private var scopes: [Scope] {
        guard account.login != nil else { return [.all] }
        return section == .issues ? [.all, .mine] : [.all, .review, .mine]
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(scopes, id: \.self) { choice in
                Button {
                    scope = choice
                } label: {
                    if choice == scope {
                        Label(choice.title(in: section), benchSymbol: "checkmark")
                    } else {
                        Text(choice.title(in: section))
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(scope.title(in: section))
                    .font(.ui(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(benchSymbol: "chevron.up.chevron.down")
                    .font(.ui(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(section == .issues ? "Choose whose issues to show" : "Choose whose pull requests to show")
        .accessibilityLabel("Showing")
        .accessibilityValue(scope.title(in: section))
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(benchSymbol: "magnifyingglass")
                .font(.ui(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField(section == .issues ? "Filter by title, number or label" : "Filter by title, number or author", text: $search)
                .textFieldStyle(.plain)
                .font(.ui(size: 12))
                .focused($searchFocused)
                .onExitCommand {
                    search = ""
                    searchFocused = false
                }
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(benchSymbol: "xmark.circle.fill")
                        .font(.ui(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 230, height: 26)
        .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .strokeBorder(Color.primary.opacity(searchFocused ? 0.3 : 0.08)))
    }

    // MARK: Lists

    private var shownIssues: [GitHubIssue] {
        loaded.issues.filter { issue in
            guard issue.matches(search) else { return false }
            guard scope == .mine, let login = account.login else { return true }
            return issue.assignees.contains { $0.caseInsensitiveCompare(login) == .orderedSame }
        }
    }

    private var shownPulls: [GitHubPullRequest] {
        loaded.pulls.filter { pull in
            guard pull.matches(search) else { return false }
            switch scope {
            case .all: return true
            case .mine: return pull.isBy(account.login)
            case .review: return pull.wantsReview(from: account.login)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if loaded.loaded == nil {
            if let problem = loaded.problem {
                problemNote(problem)
            } else {
                GitHubNote(symbol: nil, title: "Asking GitHub…", message: "")
            }
        } else if section == .issues {
            let issues = shownIssues
            if loaded.issuesDisabled {
                problemNote(.issuesDisabled)
            } else if loaded.issues.isEmpty {
                GitHubNote(symbol: "checkmark.circle", title: "No Open Issues", message: "Issues opened on this repo show up here, ready to hand to an agent.")
            } else if issues.isEmpty {
                noMatches
            } else {
                let running = running
                let widest = "#\(issues.map(\.number).max() ?? 0)"
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(issues) { issue in
                            let id = "issue-\(issue.number)"
                            GitHubIssueRow(issue: issue, widest: widest, isRunning: running.issues[issue.number] != nil,
                                           isStarting: starting.contains(id), isPointedAt: pointedAt == id,
                                           start: { start(issue) },
                                           options: { store.startNewAgent(from: home.id, issue: issue) },
                                           open: { goTo(running.issues[issue.number]) })
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        } else {
            let pulls = shownPulls
            if loaded.pulls.isEmpty {
                GitHubNote(symbol: "checkmark.circle", title: "No Open Pull Requests", message: "Pull requests opened on this repo show up here, ready for an agent to review.")
            } else if pulls.isEmpty {
                noMatches
            } else {
                let running = running
                let widest = "#\(pulls.map(\.number).max() ?? 0)"
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(pulls) { pull in
                            let id = "pull-\(pull.number)"
                            GitHubPullRow(pull: pull, widest: widest, login: account.login,
                                          isRunning: running.pulls[pull.number] != nil,
                                          isStarting: starting.contains(id), isPointedAt: pointedAt == id,
                                          start: { job in start(pull, job) },
                                          open: { goTo(running.pulls[pull.number]) })
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private var noMatches: some View {
        GitHubNote(symbol: "magnifyingglass", title: "No Matches",
                   message: search.isEmpty ? "Nothing here is \(scope.title(in: section).lowercased())." : "Nothing matches “\(search)”.")
    }

    /// What to do when GitHub couldn't be asked at all.
    @ViewBuilder private func problemNote(_ problem: GitHubProblem) -> some View {
        switch problem {
        case .noCLI:
            GitHubNote(symbol: "shippingbox", title: "Install the GitHub CLI",
                       message: "Workbench reads issues and pull requests through `gh`, GitHub's own command line tool. Install it, sign in with `gh auth login`, then try again.",
                       command: "brew install gh", actionTitle: "Try Again", action: reload)
        case .signedOut:
            GitHubNote(symbol: "person.crop.circle.badge.questionmark", title: "Sign In to GitHub",
                       message: "The GitHub CLI is installed but not signed in. Run this in a terminal, then try again.",
                       command: "gh auth login", actionTitle: "Try Again", action: reload)
        case .notOnGitHub:
            GitHubNote(symbol: "icloud.slash", title: "Not on GitHub",
                       message: "This project has no remote on GitHub, so there are no issues or pull requests to show.")
        case .issuesDisabled:
            GitHubNote(symbol: "info.circle", title: "Issues Are Turned Off",
                       message: "This repo doesn't use GitHub issues. Its pull requests are under Pull Requests.")
        case .other(let said):
            GitHubNote(symbol: "exclamationmark.triangle", title: "Couldn't Ask GitHub", message: said,
                       actionTitle: "Try Again", action: reload)
        }
    }

    private func reload() {
        Task {
            await account.refresh()
            await repos.look(at: home.url, again: true)
            await lists.load(repo: home.url)
        }
    }

    // MARK: Starting agents

    private func goTo(_ id: UUID?) {
        guard let id else { return }
        store.openFromCommandBar(id)
    }

    /// Starts an agent on an issue and stays on the list, so several can
    /// be started one after another.
    private func start(_ issue: GitHubIssue) {
        let id = "issue-\(issue.number)"
        guard starting.insert(id).inserted else { return }
        startProblem = nil
        let parent = home
        Task {
            do {
                try await GitHubAgent.start(issue, parent: parent, select: false, store: store, terminals: terminals)
                Toasts.shared.show("Agent started on #\(issue.number)", subtitle: issue.title, symbol: "sparkle", tone: .success)
            } catch {
                startProblem = "Couldn't start an agent on #\(issue.number). \(error.localizedDescription)"
            }
            starting.remove(id)
        }
    }

    private func start(_ pull: GitHubPullRequest, _ job: GitHubPullRequest.Job) {
        let id = "pull-\(pull.number)"
        guard starting.insert(id).inserted else { return }
        startProblem = nil
        let parent = home
        Task {
            do {
                try await GitHubAgent.start(pull, job: job, parent: parent, select: false, store: store, terminals: terminals)
                let doing = switch job {
                case .review: "Reviewing"
                case .comments: "Addressing comments on"
                case .checks: "Fixing checks on"
                }
                Toasts.shared.show("\(doing) #\(pull.number)", subtitle: pull.title, symbol: "sparkle", tone: .success)
            } catch {
                startProblem = "Couldn't start an agent on #\(pull.number). \(error.localizedDescription)"
            }
            starting.remove(id)
        }
    }
}

private enum GitHubLayout {
    static let margin: CGFloat = 28
    static let rowHeight: CGFloat = 40
}

enum GitHubColors {
    /// GitHub's green for something open.
    static let open = Color(light: Color(.sRGB, red: 0.10, green: 0.50, blue: 0.22), dark: Color(.sRGB, red: 0.25, green: 0.73, blue: 0.31))
    /// A draft's gray.
    static let draft = Color(light: Color(white: 0.45), dark: Color(white: 0.62))

    /// A label's color from GitHub's hex, gray when it gave none.
    static func label(_ hex: String?) -> Color {
        Color(linearHex: hex) ?? Color(white: 0.6)
    }
}

// MARK: Rows

/// One open issue on one line: its mark, its number, the title, then its
/// labels, who has it and when it last changed. Pointing at it brings up
/// Start Agent; a click opens the New Agent sheet filled in, to change
/// the branch or the agent first.
private struct GitHubIssueRow: View {
    let issue: GitHubIssue
    let widest: String
    let isRunning: Bool
    let isStarting: Bool
    var isPointedAt = false
    let start: () -> Void
    let options: () -> Void
    let open: () -> Void
    @State private var isHovering = false
    @State private var isPressed = false

    private var pointed: Bool { isHovering || isPointedAt }

    var body: some View {
        HStack(spacing: 10) {
            Image(benchSymbol: "smallcircle.filled.circle")
                .font(.ui(size: 13, weight: .medium))
                .foregroundStyle(GitHubColors.open)
                .frame(width: 16)
                .accessibilityHidden(true)
            GitHubNumberLink(number: issue.number, widest: widest, url: issue.url, kind: "issue")
            Text(issue.title)
                .font(.ui(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if isRunning { GitHubAgentPill() }
            ViewThatFits(in: .horizontal) {
                details(labels: 3, people: true)
                details(labels: 1, people: true)
                details(labels: 0, people: true)
                details(labels: 0, people: false)
            }
            .opacity(showsActions ? 0 : 1)
        }
        .padding(.horizontal, GitHubLayout.margin)
        .frame(height: GitHubLayout.rowHeight)
        .background(isPressed ? Theme.Fill.pressed : pointed ? Theme.Fill.hover : Color.clear)
        .overlay(alignment: .trailing) { actions.padding(.trailing, GitHubLayout.margin) }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Fill.hairline).frame(height: 1).padding(.leading, GitHubLayout.margin)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: isRunning ? open : options)
        .onPressing { isPressed = $0 }
        .onHover { isHovering = $0 }
        .help(isRunning ? "Go to the agent working on #\(issue.number)" : "")
        .contextMenu {
            if isRunning {
                Button("Go to Agent", action: open)
            } else {
                Button("Start Agent", action: start)
                Button("Start Agent With Options…", action: options)
            }
            Divider()
            Button("Open on GitHub") { NSWorkspace.shared.open(issue.url) }
            Divider()
            Button("Copy Link") { Toasts.shared.copy(issue.url.absoluteString, saying: "Link copied", symbol: "link") }
            Button("Copy Branch Name") { Toasts.shared.copy(issue.branch, saying: "Branch name copied") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Issue \(issue.number), \(issue.title)"))
        .accessibilityValue(isRunning ? "Agent on it" : isStarting ? "Starting" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, isRunning ? open : start)
        .accessibilityAction(named: "Start Agent With Options", options)
        .accessibilityAction(named: "Open on GitHub") { NSWorkspace.shared.open(issue.url) }
    }

    private var showsActions: Bool { isStarting || (pointed && !isRunning) }

    @ViewBuilder private var actions: some View {
        if isStarting {
            GitHubStarting()
        } else if pointed, !isRunning {
            Button("Start Agent", action: start)
                .buttonStyle(.prominent(.small))
                .help("Start an agent on this issue, on a branch named \(issue.branch)")
                .transition(.opacity)
        }
    }

    private func details(labels count: Int, people: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(issue.labels.prefix(count), id: \.self) { label in
                LinearPill(text: label, dot: GitHubColors.label(issue.labelColors[label]))
            }
            if count > 0, issue.labels.count > count {
                LinearPill(text: "+\(issue.labels.count - count)")
                    .help(issue.labels.dropFirst(count).joined(separator: ", "))
            }
            if people, let first = issue.assignees.first {
                LinearPill(text: issue.assignees.count > 1 ? "\(first) +\(issue.assignees.count - 1)" : first, symbol: "person.fill")
                    .help("Assigned to \(issue.assignees.joined(separator: ", "))")
            }
            GitHubDate(date: issue.updated)
        }
        .fixedSize()
    }
}

/// One open pull request on one line: its mark, number and title, then
/// how its checks and review stand, who opened it and when it last
/// changed. Pointing at it brings up the likeliest thing to start an
/// agent on, with the rest in a menu.
private struct GitHubPullRow: View {
    let pull: GitHubPullRequest
    let widest: String
    /// Your GitHub login, once known.
    let login: String?
    let isRunning: Bool
    let isStarting: Bool
    var isPointedAt = false
    let start: (GitHubPullRequest.Job) -> Void
    let open: () -> Void
    @State private var isHovering = false
    @State private var isPressed = false

    private var pointed: Bool { isHovering || isPointedAt }
    private var suggested: GitHubPullRequest.Job { pull.suggestedJob(for: login) }

    var body: some View {
        HStack(spacing: 10) {
            Image(benchSymbol: "arrow.triangle.pull")
                .font(.ui(size: 12, weight: .semibold))
                .foregroundStyle(pull.isDraft ? GitHubColors.draft : GitHubColors.open)
                .frame(width: 16)
                .help(pull.isDraft ? "Draft" : "Open")
                .accessibilityHidden(true)
            GitHubNumberLink(number: pull.number, widest: widest, url: pull.url, kind: "pull request")
            Text(pull.title)
                .font(.ui(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            if pull.isDraft {
                Text("Draft")
                    .font(.ui(size: Theme.TypeScale.meta, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Spacer(minLength: 8)
            if isRunning { GitHubAgentPill() }
            ViewThatFits(in: .horizontal) {
                details(review: true, author: true, size: true)
                details(review: true, author: true, size: false)
                details(review: true, author: false, size: false)
                details(review: false, author: false, size: false)
            }
            .opacity(showsActions ? 0 : 1)
        }
        .padding(.horizontal, GitHubLayout.margin)
        .frame(height: GitHubLayout.rowHeight)
        .background(isPressed ? Theme.Fill.pressed : pointed ? Theme.Fill.hover : Color.clear)
        .overlay(alignment: .trailing) { actions.padding(.trailing, GitHubLayout.margin) }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Fill.hairline).frame(height: 1).padding(.leading, GitHubLayout.margin)
        }
        .contentShape(Rectangle())
        .onTapGesture { if isRunning { open() } }
        .onPressing { isPressed = isRunning && $0 }
        .onHover { isHovering = $0 }
        .help(isRunning ? "Go to the agent on #\(pull.number)" : "")
        .contextMenu {
            if isRunning {
                Button("Go to Agent", action: open)
                Divider()
            }
            jobButtons
            Divider()
            Button("Open on GitHub") { NSWorkspace.shared.open(pull.url) }
            Divider()
            Button("Copy Link") { Toasts.shared.copy(pull.url.absoluteString, saying: "Link copied", symbol: "link") }
            Button("Copy Branch Name") { Toasts.shared.copy(pull.head, saying: "Branch name copied") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Pull request \(pull.number), \(pull.title), \(spoken)"))
        .accessibilityValue(isRunning ? "Agent on it" : isStarting ? "Starting" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { if isRunning { open() } else { start(suggested) } }
        .accessibilityAction(named: "Review") { start(.review) }
        .accessibilityAction(named: "Address Comments") { start(.comments) }
        .accessibilityAction(named: "Fix Checks") { start(.checks) }
        .accessibilityAction(named: "Open on GitHub") { NSWorkspace.shared.open(pull.url) }
    }

    private var showsActions: Bool { isStarting || pointed }

    /// Every job, with words that say an agent does it.
    @ViewBuilder private var jobButtons: some View {
        Button("Review With an Agent") { start(.review) }
        Button("Address Review Comments") { start(.comments) }
        Button("Fix Failing Checks") { start(.checks) }
            .disabled(pull.checks != .failing)
    }

    @ViewBuilder private var actions: some View {
        if isStarting {
            GitHubStarting()
        } else if pointed {
            HStack(spacing: 6) {
                if isRunning {
                    Button("Go to Agent", action: open)
                        .buttonStyle(.secondary(.small))
                } else {
                    Button(suggested.title) { start(suggested) }
                        .buttonStyle(.prominent(.small))
                        .help(help(for: suggested))
                }
                Menu {
                    jobButtons
                    Divider()
                    Button("Open on GitHub") { NSWorkspace.shared.open(pull.url) }
                } label: {
                    Image(benchSymbol: "ellipsis")
                        .font(.ui(size: 11, weight: .bold))
                        .frame(width: 24, height: 22)
                        .background(Theme.Fill.selected, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More an agent can do with this pull request")
                .accessibilityLabel("More")
            }
            .transition(.opacity)
        }
    }

    private func help(for job: GitHubPullRequest.Job) -> String {
        let place = pull.isFromFork ? "a copy of \(pull.forkOwner ?? "the fork")'s branch" : pull.head
        switch job {
        case .review: return "Start an agent on \(place) to read the change and tell you what it finds. Nothing is posted to GitHub."
        case .comments: return "Start an agent on \(place) to make the changes its reviewers asked for"
        case .checks: return "Start an agent on \(place) to find out why the checks fail and fix them"
        }
    }

    private func details(review: Bool, author: Bool, size: Bool) -> some View {
        HStack(spacing: 6) {
            if size, let added = pull.additions, let removed = pull.deletions {
                HStack(spacing: 4) {
                    Text(verbatim: "+\(added)").foregroundStyle(GitHubColors.open)
                    Text(verbatim: "−\(removed)").foregroundStyle(Theme.Status.failed)
                }
                .font(.ui(size: Theme.TypeScale.meta, weight: .medium).monospacedDigit())
                .padding(.trailing, 2)
                .help("\(added) lines added, \(removed) removed")
            }
            checksMark
            if review { reviewPill }
            if author, let name = pull.author {
                LinearPill(text: pull.isBy(login) ? "You" : name, symbol: pull.isFromFork ? "arrow.triangle.branch" : "person.fill")
                    .help(pull.isFromFork ? "Opened by \(name), from a fork" : "Opened by \(name)")
            }
            GitHubDate(date: pull.updated)
        }
        .fixedSize()
    }

    @ViewBuilder private var checksMark: some View {
        switch pull.checks {
        case .passing:
            GitHubStatusPill(text: "Checks", symbol: "checkmark", color: GitHubColors.open)
                .help("All checks passed")
        case .failing:
            GitHubStatusPill(text: pull.failingChecks.count == 1 ? "1 failing" : "\(pull.failingChecks.count) failing", symbol: "xmark",
                             color: Theme.Status.failed)
                .help("Failing: " + pull.failingChecks.joined(separator: ", "))
        case .pending:
            GitHubStatusPill(text: "Running", symbol: "circle.dotted", color: Theme.Status.waiting)
                .help("Checks are still running")
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var reviewPill: some View {
        if pull.wantsReview(from: login) {
            GitHubStatusPill(text: "Your review", symbol: "eye", color: Theme.Status.attention)
                .help("You've been asked to review this")
        } else {
            switch pull.review {
            case .approved:
                GitHubStatusPill(text: "Approved", symbol: "checkmark.seal", color: GitHubColors.open)
            case .changesRequested:
                GitHubStatusPill(text: "Changes requested", symbol: "arrow.uturn.backward", color: Theme.Status.failed)
            case .required, .none:
                EmptyView()
            }
        }
    }

    /// The row's state in words, for VoiceOver.
    private var spoken: String {
        var parts: [String] = []
        if pull.isDraft { parts.append("draft") }
        if let author = pull.author { parts.append("by \(author)") }
        switch pull.checks {
        case .passing: parts.append("checks passed")
        case .failing: parts.append("checks failing")
        case .pending: parts.append("checks running")
        case .none: break
        }
        if pull.wantsReview(from: login) { parts.append("waiting on your review") }
        switch pull.review {
        case .approved: parts.append("approved")
        case .changesRequested: parts.append("changes requested")
        case .required, .none: break
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: Pieces

/// An issue's or pull request's number, which opens it on GitHub. Each
/// one is as wide as the widest, so the titles start in line.
private struct GitHubNumberLink: View {
    let number: Int
    let widest: String
    let url: URL
    let kind: String
    @State private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Text(verbatim: widest)
                .hidden()
                .overlay(alignment: .leading) {
                    Text(verbatim: "#\(number)")
                        .foregroundStyle(isHovering ? .primary : .secondary)
                        .underline(isHovering)
                }
                .font(.ui(size: 12).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .frame(height: GitHubLayout.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help("Open \(kind) #\(number) on GitHub")
    }
}

/// Words that open something on GitHub, underlined under the pointer.
private struct GitHubTextLink: View {
    let text: String
    let size: CGFloat
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: text)
                .font(.ui(size: size, weight: .medium))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .underline(isHovering)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help(help)
    }
}

/// Says an agent is already on a row's issue or pull request.
private struct GitHubAgentPill: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.Status.working).frame(width: 6, height: 6)
            Text("Agent on it")
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .foregroundStyle(Theme.Status.working)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(Theme.Status.fill(Theme.Status.working)))
        .fixedSize()
    }
}

/// How a pull request's checks or review stand, as a small tinted pill.
private struct GitHubStatusPill: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 8.5, weight: .bold))
            Text(text)
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(Capsule().fill(Theme.Status.fill(color)))
        .fixedSize()
    }
}

/// When a row last changed, at the row's trailing edge.
private struct GitHubDate: View {
    let date: Date?

    var body: some View {
        if let date {
            Text(date.formatted(.dateTime.month(.abbreviated).day()))
                .font(.ui(size: Theme.TypeScale.meta).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
                .help("Updated \(date.formatted(date: .abbreviated, time: .shortened))")
        }
    }
}

/// A row whose worktree is being made.
private struct GitHubStarting: View {
    var body: some View {
        HStack(spacing: 7) {
            ProgressView().controlSize(.small)
            Text("Starting…")
                .font(.ui(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

/// What the page says when there's no list: a mark, a line or two, maybe
/// a command to copy, and sometimes something to do about it.
private struct GitHubNote: View {
    let symbol: String?
    let title: String
    let message: String
    /// A command to run in a terminal, shown with a button that copies it.
    var command: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(benchSymbol: symbol)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 2)
            } else {
                ProgressView().controlSize(.small).padding(.bottom, 2)
            }
            Text(title)
                .font(.ui(size: 17, weight: .semibold))
            if !message.isEmpty {
                Text(LocalizedStringKey(message))
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    // No fixedSize: see TicketsNote (BIR-695).
                    .frame(maxWidth: 400)
            }
            if let command {
                HStack(spacing: 10) {
                    Text(verbatim: command)
                        .font(.ui(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        Toasts.shared.copy(command, saying: "Command copied")
                    } label: {
                        BenchIcon("doc.on.doc")
                            .font(.ui(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .playsIcons()
                    .help("Copy this command")
                    .accessibilityLabel("Copy Command")
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                .padding(.top, 4)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.prominent)
                    .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
