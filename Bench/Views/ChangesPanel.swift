import BenchKit
import SwiftUI

/// The right-hand panel: git status, changes against a base, and commits.
struct ChangesPanel: View {
    @Environment(AppStore.self) private var store
    @Environment(RepoMonitors.self) private var monitors
    @Environment(TerminalManager.self) private var terminals
    @Environment(ClaudeActions.self) private var actions
    @Environment(PullRequests.self) private var pullRequests
    @Environment(ProjectIcons.self) private var icons
    @AppStorage(LastTurn.shownKey) private var showsLastTurn = true
    let project: Project
    /// How many of the files this project's Claude edited in each other
    /// project are still changed there.
    @State private var stillChanged: [UUID: Int] = [:]

    var body: some View {
        let monitor = monitors.monitor(for: project)
        let elsewhere = terminals.editsInOtherProjects(from: project)
        Group {
            if let snapshot = monitor.snapshot {
                if snapshot.isRepository {
                    ChangesList(
                        snapshot: snapshot.changesSnapshot(branches: monitor.branches, chosenBase: project.baseRef),
                        selectedDiffID: store.selectedDiff?.id,
                        openDiff: { store.openDiff($0, in: project.id) },
                        refresh: {
                            monitor.refresh()
                            monitor.loadBranches()
                        },
                        chooseBase: { ref in
                            store.setBaseRef(ref, for: project.id)
                            monitor.baseOverride = ref
                        },
                        actions: actions.all,
                        pullRequest: pullRequests.info[project.id],
                        isWaitingToMerge: pullRequests.mergeWhenReady[project.id] != nil,
                        otherProjects: otherProjects(elsewhere),
                        lastTurn: lastTurn
                    ) { file in
                        menu(for: file)
                    } keepDiff: { file in
                        store.openDiff(file, in: project.id, keep: true)
                    } openFile: { file in
                        store.openFile(file.path, in: project.id)
                    } revealFile: { file in
                        NSWorkspace.shared.activateFileViewerSelecting([project.url.appendingPathComponent(file.path)])
                    } openCommit: { commit in
                        store.openReview(.commit(commit), in: project.id)
                    } reviewBranch: {
                        store.openReview(.branch(snapshot.branch), in: project.id)
                    } reviewLatestTurn: {
                        guard let tab = TurnReview.latestClaudeTab(in: project, terminals: terminals) else { return }
                        store.openTurnReview(.turn(nil, inTab: tab), in: project.id)
                    } reviewPullRequest: { pr in
                        store.openPullRequestReview(pr, in: project.id, baseRef: snapshot.baseRef)
                    } runAction: { prompt in
                        terminals.sendToClaude(prompt, in: project, send: true)
                    } mergeWhenReady: { prompt in
                        pullRequests.mergeWhenReady(project.id, prompt: prompt)
                    } cancelMerge: {
                        pullRequests.cancelMerge(project.id)
                    }
                } else {
                    // The inspector shows the files instead; this only
                    // shows for a moment if a repository goes away.
                    EmptyState(title: "Not a Git Repository", message: project.name, symbol: "folder", size: .compact)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { monitors.focus(on: project.id) }
        .onChange(of: project.id) { _, id in monitors.focus(on: id) }
        .task(id: EditsKey(project: project.id, edits: elsewhere, refreshed: monitor.revision)) {
            // Again now and then, since a commit over there changes nothing here.
            while !Task.isCancelled {
                await Attention.shared.untilOnScreen()
                await countStillChanged(elsewhere)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The files the agent edited here in its latest turn: the agent tab
    /// whose prompt came last, and the files it edited since that prompt.
    /// nil when no agent has edited anything in this project yet.
    private var lastTurn: LastTurnFiles? {
        guard showsLastTurn else { return nil }
        let latest = project.tabs.filter { $0.kind == .agent }
            .compactMap { terminals.existingSession($0.id) }
            .compactMap { session in session.details?.promptAt.map { (session, $0) } }
            .max { $0.1 < $1.1 }
        guard let (session, prompt) = latest else { return nil }
        let root = (project.path as NSString).standardizingPath
        let prefix = root.hasSuffix("/") ? root : root + "/"
        // A second of slack, since the prompt's time comes from a hook
        // file and the edits' from the transcript.
        let since = prompt.addingTimeInterval(-1)
        let paths = session.editedFiles.compactMap { path, at -> String? in
            guard at >= since, path.hasPrefix(prefix) else { return nil }
            return String(path.dropFirst(prefix.count))
        }
        return paths.isEmpty ? nil : LastTurnFiles(paths: Set(paths), startedAt: prompt)
    }

    private struct EditsKey: Equatable {
        let project: UUID
        let edits: [UUID: [String: Date]]
        let refreshed: Int
    }

    /// The other projects Claude edited from here, with what's still changed.
    private func otherProjects(_ elsewhere: [UUID: [String: Date]]) -> [OtherProjectChanges] {
        elsewhere.compactMap { id, files -> OtherProjectChanges? in
            guard let other = store.project(id) else { return nil }
            let count = stillChanged[id] ?? files.count
            guard count > 0 else { return nil }
            return OtherProjectChanges(id: id, name: other.name, icon: AnyView(ProjectIcon(project: other, image: icons.image(for: other), size: 14)),
                                       files: count, lastEdit: files.values.max() ?? .distantPast) {
                store.selectedProjectID = id
            }
        }
        .sorted { $0.lastEdit > $1.lastEdit }
    }

    /// Asks git in each other project which of the edited files still
    /// differ, so a project drops off once its changes are committed. A
    /// folder that isn't a repository counts the files that still exist.
    private func countStillChanged(_ elsewhere: [UUID: [String: Date]]) async {
        var counts: [UUID: Int] = [:]
        for (id, files) in elsewhere {
            guard let other = store.project(id) else { continue }
            let prefix = other.path.hasSuffix("/") ? other.path : other.path + "/"
            let relative = files.keys.map { String($0.dropFirst(prefix.count)) }
            if let changed = await GitClient(root: other.url).changedPaths(among: relative) {
                counts[id] = changed.count
            } else {
                counts[id] = files.keys.filter { FileManager.default.fileExists(atPath: $0) }.count
            }
        }
        if !Task.isCancelled, counts != stillChanged { stillChanged = counts }
    }

    /// The same actions as a file in the Files tab, plus its diff. A
    /// deleted file is only in git now, so it can't be opened or shown.
    @ViewBuilder
    private func menu(for file: FileChange) -> some View {
        let exists = file.kind != .deleted
        Button("Show Changes") { store.openDiff(file, in: project.id) }
        if exists {
            Button("Open") { store.openFile(file.path, in: project.id) }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([project.url.appendingPathComponent(file.path)])
            }
        }
        Divider()
        CopyPathButtons(path: file.path, root: project.path)
    }
}

/// Branch, files, and commits, for a project on this Mac or another one.
/// Each caller says what clicking a file, refreshing, and picking a base do.
struct ChangesList<FileMenu: View>: View {
    let snapshot: ChangesSnapshot
    var selectedDiffID: String?
    let openDiff: (FileChange) -> Void
    /// nil hides the refresh button.
    var refresh: (() -> Void)?
    /// nil shows the base without a menu to change it.
    var chooseBase: ((String?) -> Void)?
    /// The Claude action buttons under the branch: Commit, Push, Open PR,
    /// and any you added. Shown when `runAction` is set.
    var actions: [ClaudeAction] = []
    /// The pull request for this branch. It gets its own row under Remote,
    /// a link to it on GitHub, and takes Open PR's place.
    var pullRequest: PullRequestInfo?
    /// Merge is waiting for this pull request's checks to pass.
    var isWaitingToMerge = false
    /// Other projects this project's Claude edited, with changes still
    /// there. Shown under this project's own changes.
    var otherProjects: [OtherProjectChanges] = []
    /// What the agent edited in its latest turn. With it, chips over the
    /// list switch between every change and just that turn's.
    var lastTurn: LastTurnFiles?
    @ViewBuilder let fileMenu: (FileChange) -> FileMenu
    /// Double-clicking a file keeps its diff open in its own tab.
    var keepDiff: ((FileChange) -> Void)?
    /// The buttons a row shows on hover. nil hides each one.
    var openFile: ((FileChange) -> Void)?
    var revealFile: ((FileChange) -> Void)?
    /// Clicking a commit opens it on a review page. nil leaves commits as text.
    var openCommit: ((Commit) -> Void)?
    /// "Review All" on the base section opens the branch's whole change set.
    var reviewBranch: (() -> Void)?
    /// "Review" beside the Last turn chip opens what the agent's most
    /// recent turn changed, on one page. nil hides it.
    var reviewLatestTurn: (() -> Void)?
    /// "Review" beside Merge opens the pull request's page, which explains
    /// it in plain words. nil hides it.
    var reviewPullRequest: ((PullRequestInfo) -> Void)?
    /// Sends an action's filled-in prompt to Claude; returns why it
    /// couldn't. nil (a Mac you're only watching) hides the buttons.
    var runAction: ((String) -> String?)?
    /// Merge While checks are running: Workbench sends the prompt once they
    /// pass. nil leaves Merge greyed out until then.
    var mergeWhenReady: ((String) -> Void)?
    var cancelMerge: (() -> Void)?

    @State private var collapsed: Set<String> = []
    /// Folders closed in the tree, as "section/path".
    @State private var collapsedFolders: Set<String> = []
    @AppStorage(ChangesListStyle.key) private var listStyle = ChangesListStyle.list
    /// Whether the list shows every change or only the latest turn's.
    @State private var showsLastTurn = false
    /// Why the last action didn't reach Claude, shown under the buttons.
    @State private var actionProblem: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if lastTurn != nil || !allChangedPaths.isEmpty {
                listBar
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if let error = snapshot.error {
                        Text(error).font(.ui(size: 10)).foregroundStyle(Theme.Status.failed).padding(10)
                    }
                    if snapshot.staged.isEmpty && snapshot.unstaged.isEmpty && snapshot.againstBase.isEmpty {
                        EmptyStateScaffold(title: "No Changes",
                                           message: "Edits in this project show up here as they happen.",
                                           size: .compact) {
                            ChangesEmptyIllustration(appeared: $0, branch: snapshot.branch)
                        }
                        .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
                        .padding(.vertical, 28)
                    }
                    fileSection("Staged", key: "staged", files: scoped(snapshot.staged))
                    fileSection("Unstaged", key: "unstaged", files: scoped(snapshot.unstaged))
                    fileSection("Against \(snapshot.baseRef ?? "base")", key: "base", files: scoped(snapshot.againstBase))
                    otherProjectsSection
                    commitsSection
                }
                .padding(.bottom, 12)
            }
        }
        // The panel moves as one. A pull request row, a note under the
        // buttons, or a whole section coming or going takes everything
        // below along with it, rather than the list jumping while the new
        // piece fades in. Animated from out here because the header and
        // the list are siblings: an animation inside one never moves the
        // other.
        .animation(Theme.Motion.layout, value: pullRequest?.number)
        .animation(Theme.Motion.layout, value: isWaitingToMerge)
        .animation(Theme.Motion.layout, value: actionProblem)
        .animation(Theme.Motion.layout, value: lastTurn != nil || !allChangedPaths.isEmpty)
        .animation(Theme.Motion.layout, value: [scoped(snapshot.staged).isEmpty, scoped(snapshot.unstaged).isEmpty,
                                                scoped(snapshot.againstBase).isEmpty])
    }

    // MARK: Header

    /// Branch, how it stands against the base and the remote, and what
    /// Claude can do next. Each status row starts with an icon in the same
    /// column, so every name lines up: the branch and the base it merges
    /// into, then the remote, then any pull request. Under them, every
    /// action as a button in a two-column grid, with the likely next step
    /// filled in.
    private var header: some View {
        // Re-render every 30s so "4m ago" stays current.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 7) {
                branchRow(now: context.date)
                // A Mac on an older Bench doesn't send upstream details,
                // so don't claim the branch isn't pushed.
                if snapshot.branches != nil {
                    remoteRow(now: context.date)
                }
                if let pullRequest {
                    pullRequestRow(pullRequest)
                }
                if let runAction, !actions.isEmpty {
                    let items = actionItems(run: runAction)
                    if !items.isEmpty {
                        ActionsGrid(items: items, suggested: suggestedAction(in: items))
                            .padding(.top, 3)
                    }
                    if isWaitingToMerge, let pullRequest {
                        Text(Self.waitingText(pullRequest))
                            .font(.ui(size: Theme.TypeScale.meta))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let actionProblem {
                        Text(actionProblem)
                            .font(.ui(size: Theme.TypeScale.meta))
                            .foregroundStyle(Theme.Status.failed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.ui(size: 11))
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
    }

    /// "⑂ feature → main ▾ … 2 ahead": the branch, the base it's compared
    /// against (a menu to change it), and how far apart they are.
    private func branchRow(now: Date) -> some View {
        HStack(spacing: 5) {
            RowIcon("arrow.triangle.branch", tint: Theme.accent)
            Text(snapshot.branch ?? "No branch")
                .font(.ui(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(snapshot.branch ?? "")
            Image(benchSymbol: "arrow.right")
                .font(.ui(size: 8, weight: .semibold))
                .foregroundStyle(.tertiary)
            BasePicker(current: snapshot.baseRef, shortName: shortBase, chosen: snapshot.chosenBase,
                       branches: snapshot.branches ?? [], choose: chooseBase)
            Spacer(minLength: 6)
            baseStatus
                .fixedSize()
            if snapshot.branches == nil {
                freshness(now: now)
            }
        }
        .lineLimit(1)
    }

    /// "☁ origin in sync … 20h ago ↻": the remote, how the branch stands
    /// against it, and when it was last fetched.
    private func remoteRow(now: Date) -> some View {
        HStack(spacing: 5) {
            RowIcon("cloud")
            if let remote = snapshot.remoteName {
                Text(remote)
                    .fontWeight(.medium)
                    .lineLimit(1)
                remoteStatus
                    .fixedSize()
            } else {
                Text("Not pushed yet").foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            freshness(now: now)
        }
        .help(snapshot.upstream.map { "Tracking \($0)" } ?? "This branch has no upstream yet")
    }

    /// The pull request's number, a link to it, and where its checks stand.
    private func pullRequestRow(_ pr: PullRequestInfo) -> some View {
        HStack(spacing: 5) {
            RowIcon("arrow.triangle.pull")
            Button { NSWorkspace.shared.open(pr.url) } label: {
                HStack(spacing: 3) {
                    Text(verbatim: "#\(pr.number)").fontWeight(.medium)
                    Image(benchSymbol: "arrow.up.right").font(.ui(size: 8, weight: .semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.link)
            .accessibilityLabel("Open pull request \(pr.number) on GitHub")
            pullRequestStatus(pr)
            Spacer(minLength: 0)
        }
        .help("#\(pr.number) \(pr.title). Click the number to open it on GitHub.")
    }

    /// "20h ago ↻": when the remote was last fetched, and a button to
    /// refresh, or just the time on a Mac you're only watching.
    @ViewBuilder
    private func freshness(now: Date) -> some View {
        let ago = shortFreshness(now: now)
        if let refresh {
            Button(action: refresh) {
                HStack(spacing: 4) {
                    if let ago { Text(ago) }
                    Image(benchSymbol: "arrow.clockwise")
                }
                .font(.ui(size: Theme.TypeScale.meta))
                .foregroundStyle(.secondary)
                .fixedSize()
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(freshnessHelp(now: now, refreshable: true))
            .accessibilityLabel("Refresh")
        } else if let ago {
            Text(ago)
                .font(.ui(size: Theme.TypeScale.meta))
                .foregroundStyle(.secondary)
                .fixedSize()
                .help(freshnessHelp(now: now, refreshable: false))
        }
    }

    /// "2 of 3 checks passed", "checks failing", "merged": where the pull
    /// request stands, with the same mark the sidebar uses.
    private func pullRequestStatus(_ pr: PullRequestInfo) -> some View {
        let text: String
        var symbol: (name: String, color: Color)?
        switch pr.state {
        case .merged:
            text = "merged"
            symbol = ("checkmark.circle.fill", Theme.Status.merged)
        case .closed:
            text = "closed"
        case .open, .draft:
            let prefix = pr.state == .draft ? "draft, " : ""
            symbol = PullRequestDisplay.checksSymbol(pr.checks)
            switch pr.checks {
            case .none: text = pr.state == .draft ? "draft" : "open"
            case .pending:
                text = prefix + (pr.totalCount > 0 ? "\(pr.passedCount) of \(pr.totalCount) checks passed" : "checks running")
            case .passing: text = prefix + "checks passed"
            case .failing: text = prefix + "checks failing"
            }
        }
        return HStack(spacing: 4) {
            if let symbol {
                Image(benchSymbol: symbol.name)
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(symbol.color)
            }
            Text(text)
                .foregroundStyle(pr.checks == .failing && pr.state != .merged && pr.state != .closed
                                 ? AnyShapeStyle(Theme.Status.failed) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
    }

    /// "3 ahead · 1 behind", only the parts that aren't zero.
    @ViewBuilder
    private var baseStatus: some View {
        if let ahead = snapshot.aheadOfBase, let behind = snapshot.behindBase {
            if ahead == 0 && behind == 0 {
                Text("up to date").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 4) {
                    if ahead > 0 { Count(ahead, "ahead") }
                    if ahead > 0 && behind > 0 { Dot() }
                    if behind > 0 { Count(behind, "behind") }
                }
                .lineLimit(1)
            }
        }
    }

    /// "2 to push · 1 to pull", "in sync", or "not pushed yet".
    @ViewBuilder
    private var remoteStatus: some View {
        if snapshot.remoteName == nil || snapshot.upstream == nil {
            Text("not pushed yet").foregroundStyle(.secondary)
        } else if let unpushed = snapshot.unpushed, let unpulled = snapshot.unpulled {
            if unpushed == 0 && unpulled == 0 {
                Text("in sync").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 4) {
                    if unpushed > 0 { Count(unpushed, "to push") }
                    if unpushed > 0 && unpulled > 0 { Dot() }
                    if unpulled > 0 { Count(unpulled, "to pull") }
                }
                .lineLimit(1)
            }
        }
    }

    /// "4m ago" for the last fetch, beside the refresh arrow.
    private func shortFreshness(now: Date) -> String? {
        if let fetched = snapshot.lastFetch { return CommitRow.relative(fetched, now: now) }
        if snapshot.upstream != nil { return "never fetched" }
        return nil
    }

    /// "Fetched 4m ago. Forked from main 2d ago. Click to refresh."
    private func freshnessHelp(now: Date, refreshable: Bool) -> String {
        var parts: [String] = []
        if let fetched = snapshot.lastFetch {
            parts.append("Fetched \(CommitRow.relative(fetched, now: now)).")
        } else if snapshot.upstream != nil {
            parts.append("Never fetched.")
        }
        if let base = snapshot.baseRef, let forked = snapshot.forkedAt, snapshot.branch != base {
            parts.append("Forked from \(shortBase ?? base) \(CommitRow.relative(forked, now: now)).")
        }
        if refreshable { parts.append("Click to refresh.") }
        return parts.joined(separator: " ")
    }

    // MARK: Actions

    /// The Claude actions as items for the actions row. Commit greys out on
    /// a clean tree and Push when everything's pushed. Open PR hides on the
    /// base branch and once there is a pull request, which the PR row
    /// links to. Merge shows only for an open pull request, and follows its checks.
    /// Review shows for any open pull request: before Merge, or last when
    /// the Merge action has been deleted.
    private func actionItems(run: @escaping (String) -> String?) -> [ActionItem] {
        var items = listedItems(run: run)
        if let review = reviewItem, !items.contains(where: { $0.id == review.id }) { items.append(review) }
        return items
    }

    /// "Review" for an open pull request, which opens the page explaining it.
    private var reviewItem: ActionItem? {
        guard let reviewPullRequest, let pr = pullRequest, pr.state == .open || pr.state == .draft else { return nil }
        return ActionItem(id: "review-pull-request", title: "Review", symbol: "doc.text.magnifyingglass",
                          help: "Explains what merging #\(pr.number) does and what to check first, in plain English") {
            reviewPullRequest(pr)
        }
    }

    private func listedItems(run: @escaping (String) -> String?) -> [ActionItem] {
        actions.flatMap { action -> [ActionItem] in
            let prompt = action.filledPrompt(branch: snapshot.branch, base: shortBase, pullRequest: pullRequest?.number)
            let id = action.id.uuidString
            switch action.role {
            case .merge:
                guard let pr = pullRequest, pr.state == .open || pr.state == .draft else { return [] }
                // Read what it does, then merge it: Review sits just before Merge.
                return [reviewItem].compactMap { $0 } + [mergeItem(action, id: id, pr: pr, prompt: prompt, run: run)]
            // Once there's a pull request, the PR row above links to it.
            case .pullRequest where pullRequest != nil || snapshot.branch == nil || snapshot.branch == shortBase:
                return []
            default:
                return [ActionItem(id: id, title: action.name, symbol: action.symbol, help: "Asks the agent: \(prompt)",
                                   disabled: !isAvailable(action)) { actionProblem = run(prompt) }]
            }
        }
    }

    /// Merge, by the pull request's checks: straight away once they've
    /// passed (or there are none), Merge When Ready while they run, and Fix
    /// Checks when they fail.
    private func mergeItem(_ action: ClaudeAction, id: String, pr: PullRequestInfo, prompt: String,
                           run: @escaping (String) -> String?) -> ActionItem {
        let checks = PullRequestDisplay.checksText(pr)
        if pr.state == .draft {
            return ActionItem(id: id, title: action.name, symbol: action.symbol, help: "#\(pr.number) is a draft",
                              disabled: true) {}
        }
        switch pr.checks {
        case .pending where isWaitingToMerge:
            return ActionItem(id: id, title: "Cancel Merge", symbol: "xmark.circle",
                              help: "Stop waiting to merge #\(pr.number)") { cancelMerge?() }
        case .pending:
            return ActionItem(id: id, title: mergeWhenReady == nil ? action.name : "Merge When Ready",
                              symbol: action.symbol,
                              help: "\(checks ?? "Checks running"). Workbench waits for them to pass, then asks the agent: \(prompt)",
                              disabled: mergeWhenReady == nil) {
                actionProblem = nil
                mergeWhenReady?(prompt)
            }
        case .failing:
            let fix = ClaudeAction.fixChecksPrompt(pullRequest: pr.number, failing: pr.failingNames)
            return ActionItem(id: id, title: "Fix Checks", symbol: "wrench.and.screwdriver",
                              help: "\(checks ?? "Checks failing"). Asks the agent: \(fix)") { actionProblem = run(fix) }
        case .passing, .none:
            return ActionItem(id: id, title: action.name, symbol: action.symbol,
                              help: "Asks the agent: \(prompt)") { actionProblem = run(prompt) }
        }
    }

    /// "Merges #42 when checks pass (3 of 5 so far)."
    static func waitingText(_ pr: PullRequestInfo) -> String {
        let progress = pr.totalCount > 0 ? " (\(pr.passedCount) of \(pr.totalCount) so far)" : ""
        return "Merges #\(pr.number) when its checks pass\(progress)."
    }

    private func isAvailable(_ action: ClaudeAction) -> Bool {
        switch action.role {
        case .commit:
            return !(snapshot.staged.isEmpty && snapshot.unstaged.isEmpty)
        case .push:
            // A Mac on an older Bench doesn't say, so don't grey it out.
            guard snapshot.branches != nil, snapshot.branch != nil else { return snapshot.branch != nil }
            if snapshot.upstream == nil { return true }
            return (snapshot.unpushed ?? 1) > 0
        case .pullRequest, .merge, .custom:
            return true
        }
    }

    /// The button worth filling in: the step the branch is waiting on.
    /// Commit while there are uncommitted changes, then Push, then Open PR,
    /// then Merge or Fix Checks. Custom actions are never picked, since
    /// only you know when they're due.
    private func suggestedAction(in items: [ActionItem]) -> String? {
        let available = Set(items.filter { !$0.disabled }.map(\.id))
        let byRole = { (role: ClaudeAction.Role) in
            actions.first { $0.role == role }.map(\.id.uuidString).flatMap { available.contains($0) ? $0 : nil }
        }
        if !(snapshot.staged.isEmpty && snapshot.unstaged.isEmpty) { return byRole(.commit) }
        let unpushed = snapshot.upstream == nil ? (snapshot.aheadOfBase ?? 0) : (snapshot.unpushed ?? 0)
        if unpushed > 0, let push = byRole(.push) { return push }
        if let pr = byRole(.pullRequest), (snapshot.aheadOfBase ?? 0) > 0 { return pr }
        if let pullRequest, pullRequest.state == .open, pullRequest.checks != .pending || isWaitingToMerge {
            return byRole(.merge)
        }
        return nil
    }

    /// The base without its remote: "main" for "origin/main". The full
    /// name stays in the picker's menu and tooltip.
    private var shortBase: String? {
        guard let base = snapshot.baseRef else { return nil }
        for remote in [snapshot.remoteName, "origin"].compactMap({ $0 }) where base.hasPrefix(remote + "/") {
            return String(base.dropFirst(remote.count + 1))
        }
        return base
    }

    // MARK: Scope

    /// Every changed file, counted once even when it's in two sections.
    private var allChangedPaths: Set<String> {
        Set((snapshot.staged + snapshot.unstaged + snapshot.againstBase).map(\.path))
    }

    /// The latest turn's files that are still changed.
    private func turnFilesStillChanged(_ turn: LastTurnFiles) -> Int {
        allChangedPaths.intersection(turn.paths).count
    }

    /// True while the list is narrowed to the latest turn, which it only
    /// is while that turn has files still changed.
    private var isShowingLastTurn: Bool {
        guard showsLastTurn, let lastTurn else { return false }
        return turnFilesStillChanged(lastTurn) > 0
    }

    private func scoped(_ files: [FileChange]) -> [FileChange] {
        guard isShowingLastTurn, let lastTurn else { return files }
        return files.filter { lastTurn.paths.contains($0.path) }
    }

    /// "All changes 7 · Last turn 2 · 3m ago … Review ☰": switches the
    /// list between everything and what the agent's latest turn touched,
    /// and between a flat list and a folder tree.
    private var listBar: some View {
        HStack(spacing: 6) {
            if let lastTurn {
                scopeChips(lastTurn)
            }
            Spacer(minLength: 4)
            if lastTurn != nil, let reviewLatestTurn {
                Button("Review", action: reviewLatestTurn)
                    .buttonStyle(.link)
                    .font(.ui(size: 11))
                    .fixedSize()
                    .help("What the agent's latest turn changed, on one page")
            }
            ListStyleToggle(style: $listStyle)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private func scopeChips(_ turn: LastTurnFiles) -> some View {
        let still = turnFilesStillChanged(turn)
        return TimelineView(.periodic(from: .now, by: 30)) { context in
            // A narrow panel drops "3m ago" before it cuts the chips short.
            ViewThatFits(in: .horizontal) {
                scopeChipRow(turn, still: still, detail: CommitRow.relative(turn.startedAt, now: context.date))
                scopeChipRow(turn, still: still, detail: nil)
            }
        }
    }

    private func scopeChipRow(_ turn: LastTurnFiles, still: Int, detail: String?) -> some View {
        HStack(spacing: 6) {
            ScopeChip(title: "All changes", count: allChangedPaths.count, isSelected: !isShowingLastTurn) {
                showsLastTurn = false
            }
            ScopeChip(title: "Last turn", count: still, detail: detail, isSelected: isShowingLastTurn) {
                showsLastTurn = true
            }
            .disabled(still == 0)
            .help(still == 0 ? "The files the agent's latest turn edited are all committed or unchanged"
                             : "Only the files the agent edited in its latest turn")
        }
    }

    // MARK: Files

    @ViewBuilder
    private func fileSection(_ title: String, key: String, files: [FileChange]) -> some View {
        if !files.isEmpty {
            Section {
                Fold(isOpen: !collapsed.contains(key)) {
                    // A stack of its own, so the section folds as one piece. Lazy,
                    // since a big branch can change hundreds of files.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        switch listStyle {
                        case .list: groupedRows(files)
                        case .tree: treeRows(files, section: key)
                        }
                    }
                    // A file arriving or leaving as the agent works takes the rest along.
                    .animation(Theme.Motion.state, value: files.map(\.id))
                }
            } header: {
                DisclosureHeader(title: title, count: files.count, insets: Self.headerInsets,
                                 isCollapsed: collapsed.contains(key)) {
                    if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
                } trailing: {
                    if key == "base", let reviewBranch {
                        Button("Review All", action: reviewBranch)
                            .buttonStyle(.link)
                            .font(.ui(size: 11))
                            .help("Every change on this branch on one page")
                    }
                    TotalsLabel(files: files)
                }
                .background(Self.headerBackground)
            }
        }
    }

    /// The flat list: a quiet header per folder, its files under it.
    @ViewBuilder
    private func groupedRows(_ files: [FileChange]) -> some View {
        ForEach(groupByDirectory(files), id: \.directory) { group in
            if !group.directory.isEmpty {
                HStack {
                    Text(group.directory)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                    Text("\(group.files.count)")
                }
                .font(.ui(size: 10))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 2)
                .help(group.directory)
            }
            ForEach(group.files) { file in
                fileRow(file, depth: nil)
            }
        }
    }

    /// The tree: folders that open and close, files indented under them.
    @ViewBuilder
    private func treeRows(_ files: [FileChange], section: String) -> some View {
        let closed = Set(collapsedFolders.compactMap { key -> String? in
            key.hasPrefix(section + "/") ? String(key.dropFirst(section.count + 1)) : nil
        })
        ForEach(ChangesTree(files).rows(collapsed: closed)) { row in
            switch row.content {
            case .folder(let name, let path, let count, let additions, let deletions):
                let key = "\(section)/\(path)"
                FolderRow(name: name, path: path, depth: row.depth, fileCount: count,
                          additions: additions, deletions: deletions,
                          isExpanded: !collapsedFolders.contains(key)) {
                    if collapsedFolders.contains(key) { collapsedFolders.remove(key) } else { collapsedFolders.insert(key) }
                }
            case .file(let file):
                fileRow(file, depth: row.depth)
            }
        }
    }

    private func fileRow(_ file: FileChange, depth: Int?) -> some View {
        FileRow(file: file, isSelected: selectedDiffID == file.id, depth: depth,
                openFile: file.kind == .deleted ? nil : openFile.map { open in { open(file) } },
                reveal: file.kind == .deleted ? nil : revealFile.map { reveal in { reveal(file) } }) {
            openDiff(file)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { keepDiff?(file) })
        .contextMenu { fileMenu(file) }
    }

    private static var headerInsets: EdgeInsets { EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12) }

    /// Section headers pin to the top while the list scrolls, so they need
    /// an opaque background in the panel's color.
    @ViewBuilder private static var headerBackground: some View {
        if let panel = TerminalTheme.shared.panel { panel } else { Rectangle().fill(.background) }
    }

    private struct DirectoryGroup {
        var directory: String
        var files: [FileChange]
    }

    private func groupByDirectory(_ files: [FileChange]) -> [DirectoryGroup] {
        var order: [String] = []
        var groups: [String: [FileChange]] = [:]
        for file in files {
            if groups[file.directory] == nil { order.append(file.directory) }
            groups[file.directory, default: []].append(file)
        }
        return order.map { DirectoryGroup(directory: $0, files: groups[$0] ?? []) }
    }

    // MARK: Other projects

    @ViewBuilder
    private var otherProjectsSection: some View {
        if !otherProjects.isEmpty {
            Section {
                Fold(isOpen: !collapsed.contains("elsewhere")) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(otherProjects) { other in
                            OtherProjectRow(other: other)
                        }
                    }
                }
            } header: {
                DisclosureHeader(title: "Also Changed", count: otherProjects.count, insets: Self.headerInsets,
                                 isCollapsed: collapsed.contains("elsewhere")) {
                    if collapsed.contains("elsewhere") { collapsed.remove("elsewhere") } else { collapsed.insert("elsewhere") }
                }
                .help("Other projects the agent edited from this one")
                .background(Self.headerBackground)
            }
        }
    }

    // MARK: Commits

    @ViewBuilder
    private var commitsSection: some View {
        if !snapshot.commits.isEmpty {
            Section {
                Fold(isOpen: !collapsed.contains("commits")) {
                    // Re-render every 30s so "4m ago" stays current.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(snapshot.commits) { commit in
                                if let openCommit {
                                    Button { openCommit(commit) } label: {
                                        CommitRow(commit: commit, now: context.date)
                                    }
                                    .buttonStyle(CommitRowStyle())
                                } else {
                                    CommitRow(commit: commit, now: context.date)
                                }
                            }
                        }
                    }
                }
            } header: {
                DisclosureHeader(title: "Commits", count: snapshot.commits.count, insets: Self.headerInsets,
                                 isCollapsed: collapsed.contains("commits")) {
                    if collapsed.contains("commits") { collapsed.remove("commits") } else { collapsed.insert("commits") }
                }
                .background(Self.headerBackground)
            }
        }
    }
}

// MARK: - Pieces

/// One Claude action, ready to show as a button or a menu item.
private struct ActionItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var help: String
    var disabled = false
    let perform: () -> Void
}

/// Every action, two to a row so they line up whatever their names. An
/// odd one out at the end takes the whole row. The suggested one is filled
/// with the app's neutral accent.
private struct ActionsGrid: View {
    let items: [ActionItem]
    let suggested: String?

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { start in
                GridRow {
                    button(items[start])
                        .gridCellColumns(start + 1 < items.count ? 1 : 2)
                    if start + 1 < items.count {
                        button(items[start + 1])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func button(_ item: ActionItem) -> some View {
        let isSuggested = item.id == suggested && !item.disabled
        let label = Button(action: item.perform) {
            Label(item.title, benchSymbol: item.symbol)
        }
        .disabled(item.disabled)
        .help(item.help)
        if isSuggested {
            label.buttonStyle(.prominent(.small, fullWidth: true))
        } else {
            label.buttonStyle(.secondary(.small, fullWidth: true))
        }
    }
}

/// The files the agent edited in a project during its latest turn,
/// relative to the project's folder, and when that turn began.
/// The setting for what the last turn changed: the card under a finished
/// turn in the chat, and the Last turn filter here. On unless turned off.
enum LastTurn {
    static let shownKey = "showsLastTurnChanges"
}

struct LastTurnFiles: Equatable {
    var paths: Set<String>
    var startedAt: Date
}

/// One of the chips over the file list that pick what it shows.
private struct ScopeChip: View {
    let title: String
    let count: Int
    var detail: String?
    let isSelected: Bool
    let select: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 4) {
                Text(title).fontWeight(isSelected ? .semibold : .regular)
                Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(.secondary)
                if let detail {
                    Text(verbatim: "· \(detail)").foregroundStyle(.tertiary)
                }
            }
            .font(.ui(size: 11))
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(isSelected ? Theme.accent.opacity(0.22)
                                       : isHovering && isEnabled ? Theme.Fill.hover : Theme.Fill.hover.opacity(0.6)))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A status row's leading icon, in a fixed-width column so the names
/// after it line up from row to row.
private struct RowIcon: View {
    let name: String
    var tint: Color?
    init(_ name: String, tint: Color? = nil) { self.name = name; self.tint = tint }

    var body: some View {
        Image(benchSymbol: name)
            .font(.ui(size: 10.5))
            .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
            .frame(width: 15)
    }
}

private struct Dot: View {
    var body: some View { Text("·").foregroundStyle(.tertiary) }
}

/// "3 ahead": the number weighted, the word quiet.
private struct Count: View {
    let number: Int
    let word: String
    init(_ number: Int, _ word: String) { self.number = number; self.word = word }

    var body: some View {
        (Text("\(number)").fontWeight(.semibold) + Text(" \(word)"))
            .foregroundStyle(number > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .monospacedDigit()
            .rolls(with: number)
    }
}

private struct FileRow: View {
    let file: FileChange
    let isSelected: Bool
    /// The row's level in the tree view. nil for the flat list.
    var depth: Int?
    var openFile: (() -> Void)?
    var reveal: (() -> Void)?
    let action: () -> Void
    @State private var isHovering = false

    private var showsActions: Bool { isHovering && (openFile != nil || reveal != nil) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if depth != nil {
                    // The column a folder's chevron takes.
                    Color.clear.frame(width: 10, height: 1)
                }
                Image(benchSymbol: FileIcon.symbol(for: file.fileName))
                    .font(.ui(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(file.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .strikethrough(file.kind == .deleted, color: .secondary)
                Spacer(minLength: 6)
                if showsActions {
                    // In place of the counts while the pointer is on the row.
                    HStack(spacing: 2) {
                        if let openFile {
                            RowAction(symbol: "doc.text", help: "Open the whole file", action: openFile)
                        }
                        if let reveal {
                            RowAction(symbol: "folder", help: "Show in Finder", action: reveal)
                        }
                    }
                } else if file.isBinary {
                    Text("binary").font(.ui(size: 10)).foregroundStyle(.secondary)
                } else {
                    LineCounts(additions: file.additions, deletions: file.deletions)
                }
                KindBadge(kind: file.kind)
            }
            // The same text size and row height as a row in the Files panel.
            .font(.ui(size: Theme.TypeScale.meta))
            .frame(height: 16)
            // 6pt of this used to be row padding; now it's the inset outside the fill.
            .padding(.leading, depth.map { FolderRow.leading(depth: $0) } ?? 12)
            .padding(.trailing, 6)
            .padding(.vertical, 3)
            .inspectorRow(isSelected: isSelected, isHovering: isHovering)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
    }
}

/// A folder in the tree view: a chevron to open or close it, its name,
/// and, while it's closed, how many files changed inside and by how much.
private struct FolderRow: View {
    let name: String
    let path: String
    let depth: Int
    let fileCount: Int
    let additions: Int
    let deletions: Int
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var isHovering = false

    /// 6pt in from the panel's edge at the top level, like the Files panel's tree.
    static func leading(depth: Int) -> CGFloat { 2 + CGFloat(depth) * 12 }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(benchSymbol: "chevron.right")
                    .font(.ui(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    // At once, like the rows under it and the Files tree.
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)
                Image(benchSymbol: "folder.fill")
                    .font(.ui(size: 10))
                    .foregroundStyle(Theme.accent.opacity(0.75))
                    .frame(width: 14)
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 6)
                if !isExpanded {
                    // The files inside are hidden, so their totals stand in.
                    LineCounts(additions: additions, deletions: deletions)
                }
                Text(verbatim: "\(fileCount)")
                    .font(.ui(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .font(.ui(size: Theme.TypeScale.meta))
            .frame(height: 16)
            .padding(.leading, Self.leading(depth: depth))
            .padding(.trailing, 6)
            .padding(.vertical, 3)
            .inspectorRow(isSelected: false, isHovering: isHovering)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(path)
        .accessibilityLabel("\(name), \(fileCount) \(fileCount == 1 ? "file" : "files")")
        .accessibilityValue(isExpanded ? "Open" : "Closed")
    }
}

/// The switch over the Changes list between a flat list and a folder tree.
private struct ListStyleToggle: View {
    @Binding var style: ChangesListStyle
    @State private var isHovering = false

    private var help: String { style == .list ? "Show as a tree" : "Show as a list" }

    var body: some View {
        Button {
            style = style == .list ? .tree : .list
        } label: {
            Image(benchSymbol: style == .list ? "list.bullet.indent" : "list.bullet")
                .font(.ui(size: 11))
                .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(isHovering ? Theme.Fill.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Another project Claude edited from this one, for the Changes panel.
struct OtherProjectChanges: Identifiable {
    let id: UUID
    let name: String
    let icon: AnyView
    /// How many of the files it edited there are still changed.
    let files: Int
    let lastEdit: Date
    let open: () -> Void
}

/// One project in Also Changed: its icon, name, and file count. Clicking
/// opens that project and its changes.
private struct OtherProjectRow: View {
    let other: OtherProjectChanges
    @State private var isHovering = false

    var body: some View {
        Button(action: other.open) {
            HStack(spacing: 6) {
                other.icon
                    .frame(width: 14, height: 14)
                Text(other.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text(other.files == 1 ? "1 file" : "\(other.files) files")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Image(benchSymbol: "arrow.right")
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(isHovering ? 1 : 0.5)
            }
            .font(.ui(size: Theme.TypeScale.meta))
            .frame(height: 16)
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 3)
            .inspectorRow(isSelected: false, isHovering: isHovering)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help("Open \(other.name) to see its changes")
    }
}

/// A small icon button inside a file row.
private struct RowAction: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 10))
                .frame(width: 18, height: 16)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(isHovering ? Theme.Fill.pressed : Theme.Fill.hover))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct KindBadge: View {
    let kind: ChangeKind

    var body: some View {
        Text(letter)
            .font(.ui(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(kind.color)
            .frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(kind.color, lineWidth: 1))
            .help(label)
    }

    private var letter: String {
        switch kind {
        case .untracked: "U"
        case .conflicted: "!"
        default: kind.rawValue
        }
    }

    private var label: String {
        switch kind {
        case .modified: "Modified"
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .copied: "Copied"
        case .untracked: "Untracked"
        case .conflicted: "Conflicted"
        case .typeChanged: "Type changed"
        }
    }
}

struct LineCounts: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: 4) {
            if additions > 0 { Text("+\(additions)").foregroundStyle(Theme.Status.done).rolls(with: additions) }
            if deletions > 0 { Text("−\(deletions)").foregroundStyle(Theme.Status.failed).rolls(with: deletions) }
        }
        .font(.ui(size: 10).monospacedDigit())
    }
}

private struct TotalsLabel: View {
    let files: [FileChange]

    var body: some View {
        LineCounts(
            additions: files.reduce(0) { $0 + $1.additions },
            deletions: files.reduce(0) { $0 + $1.deletions }
        )
    }
}

/// A commit row that can be clicked, lit on hover like a file row.
private struct CommitRowStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(Color.primary.opacity(configuration.isPressed ? 0.1 : isHovering ? 0.05 : 0))
            .onHover { isHovering = $0 }
    }
}

private struct CommitRow: View {
    let commit: Commit
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(commit.subject)
                .lineLimit(1)
                .truncationMode(.tail)
            HStack(spacing: 6) {
                Text(commit.shortHash).font(.caption.monospaced())
                Text(Self.relative(commit.date, now: now))
                    .font(.ui(size: 10))
                Spacer(minLength: 0)
                LineCounts(additions: commit.additions, deletions: commit.deletions)
            }
            .foregroundStyle(.secondary)
        }
        .font(.ui(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(commit.body.isEmpty ? commit.subject : "\(commit.subject)\n\n\(commit.body)")
    }

    /// Compact relative time: "just now", "4m ago", "3h ago", "2d ago", then a date.
    static func relative(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3600))h ago"
        case ..<(86_400 * 7): return "\(Int(seconds / 86_400))d ago"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

/// The base's name, with a menu of branches to compare against when the
/// caller can change it.
private struct BasePicker: View {
    let current: String?
    var shortName: String? = nil
    let chosen: String?
    let branches: [String]
    let choose: ((String?) -> Void)?

    var body: some View {
        if let choose {
            Menu {
                Button {
                    choose(nil)
                } label: {
                    if chosen == nil { Label("Default branch", benchSymbol: "checkmark") } else { Text("Default branch") }
                }
                Divider()
                ForEach(branches.prefix(40), id: \.self) { branch in
                    Button {
                        choose(branch)
                    } label: {
                        if chosen == branch { Label(branch, benchSymbol: "checkmark") } else { Text(branch) }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    label
                    Image(benchSymbol: "chevron.down")
                        .font(.ui(size: 7.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            // Line the name up with the row's label; the menu otherwise
            // sits a point low.
            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 1 }
            .help("Comparing against \(current ?? "the default branch"). Click to change.")
        } else {
            label
                .help("Comparing against \(current ?? "the default branch")")
        }
    }

    private var label: some View {
        Text(shortName ?? current ?? "base")
            .fontWeight(.medium)
            .lineLimit(1)
    }
}

#if DEBUG
/// The Changes list drawn to PNGs in light and dark, from sample data with
/// and without the header details an older Mac leaves out.
/// BENCH_RENDER_CHANGES=<folder>.
enum ChangesListPreview {
    static func render(to folder: URL) {
        _ = NSApplication.shared
        let file = { (path: String, kind: ChangeKind, add: Int, del: Int) in
            FileChange(path: path, kind: kind, additions: add, deletions: del, section: .unstaged)
        }
        var full = ChangesSnapshot(
            branch: "sim-realism", baseRef: "origin/main",
            unstaged: [file("src/sim/race.ts", .modified, 2, 1), file("src/sim/raceControl.test.ts", .modified, 9, 0)],
            againstBase: [file("docs/plans/2026-11-02-sim-realism.md", .added, 146, 0), file("scripts/realism.ts", .added, 163, 0),
                          file("src/sim/incidents.ts", .modified, 2, 2), file("src/sim/offs.ts", .modified, 17, 9)],
            commits: [Commit(hash: "abc1234def", shortHash: "abc1234", subject: "Race control rules", body: "", author: "", date: .now.addingTimeInterval(-3600))],
            aheadOfBase: 5, behindBase: 0, forkedAt: .now.addingTimeInterval(-2 * 86_400), upstream: nil,
            lastFetch: .now.addingTimeInterval(-32 * 60), branches: ["main", "origin/main"], chosenBase: nil)
        draw(full, name: "changes-full", folder: folder)
        full.upstream = "origin/sim-realism"; full.unpushed = 2; full.unpulled = 0
        draw(full, name: "changes-pushed", folder: folder)
        let old = ChangesSnapshot(branch: full.branch, baseRef: full.baseRef, unstaged: full.unstaged,
                                  againstBase: full.againstBase, commits: full.commits)
        draw(old, name: "changes-older-mac", folder: folder)
        let clean = ChangesSnapshot(branch: "main", baseRef: "origin/main", aheadOfBase: 0, behindBase: 0,
                                    upstream: "origin/main", unpushed: 0, unpulled: 0,
                                    lastFetch: .now.addingTimeInterval(-20 * 3600), branches: ["main", "origin/main"], chosenBase: nil)
        draw(clean, name: "changes-clean", folder: folder)
        var nested = full
        nested.unstaged += [file("Bench/Views/ChangesPanel.swift", .modified, 120, 14), file("Bench/Views/ChangesTree.swift", .added, 98, 0),
                            file("BenchTests/ChangesTreeTests.swift", .added, 66, 0)]
        draw(nested, name: "changes-list", folder: folder)
        draw(nested, name: "changes-tree", folder: folder, style: .tree)
    }

    private static func draw(_ snapshot: ChangesSnapshot, name: String, folder: URL, style: ChangesListStyle = .list) {
        // The style from a store of its own, so drawing doesn't change the app's setting.
        let defaults = UserDefaults(suiteName: "ChangesListPreview")!
        defaults.set(style.rawValue, forKey: ChangesListStyle.key)
        var view = ChangesList(snapshot: snapshot, openDiff: { _ in }, refresh: {}, chooseBase: { _ in }) { _ in EmptyView() }
        view.actions = ClaudeAction.defaults + [ClaudeAction(name: "Pull", prompt: "Pull", symbol: "arrow.down.circle"),
                                                ClaudeAction(name: "Make merge", prompt: "Merge")]
        view.runAction = { _ in nil }
        view.reviewLatestTurn = {}
        if !snapshot.unstaged.isEmpty {
            view.lastTurn = LastTurnFiles(paths: Set(snapshot.unstaged.map(\.path)), startedAt: .now.addingTimeInterval(-180))
        }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let host = NSHostingView(rootView: view.frame(width: 300, height: 520).background(Color(nsColor: .windowBackgroundColor))
                .defaultAppStorage(defaults))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.setFrameSize(NSSize(width: 300, height: 520))
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
        }
    }
}
#endif
