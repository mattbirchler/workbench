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
    @Environment(PortScanner.self) private var scanner
    @Environment(Deployments.self) private var deployments
    @AppStorage(LastTurn.shownKey) private var showsLastTurn = true
    @AppStorage(CodeChangesStyle.key) private var changesStyle = CodeChangesStyle.standard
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
                        snapshot: snapshot.changesSnapshot(branches: monitor.branches, chosenBase: monitor.chosenBase),
                        selectedDiffID: store.openDiff(in: project.id)?.id,
                        openDiff: { store.openDiff($0, in: project.id) },
                        refresh: { monitor.fetch() },
                        isFetching: monitor.isFetching,
                        fetchProblem: monitor.fetchProblem,
                        chooseBase: { ref in
                            store.setBaseRef(ref, for: project.id)
                            monitor.pickBase(ref)
                        },
                        actions: actions.all,
                        pullRequest: pullRequests.info[project.id],
                        isWaitingToMerge: pullRequests.mergeWhenReady[project.id] != nil,
                        otherProjects: otherProjects(elsewhere),
                        lastTurn: lastTurn,
                        summary: summary,
                        place: project.id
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
                        store.openPullRequestReview(pr, in: project.id)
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

    /// What the panel leads with when changes show as a summary, or nil
    /// when they show in detail.
    private var summary: ChangesSummary? {
        guard changesStyle == .summary else { return nil }
        return ChangesSummary(
            projectID: project.id,
            recap: terminals.lastFinish(for: project).map { .init(summary: $0.summary, closing: $0.closing, at: $0.at) },
            isWorking: [.working, .remoteWorking].contains(terminals.activity(for: project)),
            workingSince: terminals.activeSince(for: project)?.since,
            checklist: terminals.checklist(for: project),
            agents: terminals.agents(for: project),
            // Kept by the repo's own project, which outlives the worktree.
            deploy: deployments.info[project.parentID ?? project.id],
            servers: scanner.servers(for: project),
            pages: ArtifactLibrary.shared.links(for: project).toTry(),
            stopServers: scanner.stop)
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
                store.go(to: id)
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
    /// Fetches from the remote. nil hides the refresh button.
    var refresh: (() -> Void)?
    var isFetching = false
    /// Why the last fetch from the button didn't work.
    var fetchProblem: String?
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
    /// Set to lead with what got done instead of the files, which are then
    /// a click away.
    var summary: ChangesSummary?
    /// The project, to tell a commit from a switch to another one.
    var place: UUID?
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
    /// Whether the summary has been clicked through to the files.
    @State private var showsFiles = false
    /// The hashes of the commits listed: all of them, except that one just
    /// made joins once the stripes above have turned solid. nil before the
    /// first look.
    @State private var listedCommits: Set<String>?
    /// Counts the changes to them, so a wait doesn't end over a later one.
    @State private var listings = 0
    /// The ones just made, which arrive with a wash of green.
    @State private var newCommits: Set<String> = []
    @Environment(\.motionLevel) private var motionLevel

    var body: some View {
        Group {
            if let summary, !showsFiles {
                summaryPage(summary)
            } else {
                filesPage
            }
        }
        .onChange(of: CommitMark(snapshot, place: place), initial: true) { old, new in listCommits(from: old, to: new) }
        // Another project, or a new choice in Settings, starts at the top.
        .onChange(of: summary?.projectID) { showsFiles = false }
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

    private func listCommits(from old: CommitMark, to new: CommitMark) {
        listings += 1
        guard listedCommits != nil, old.isCommitted(in: new), Flourish.plays(motionLevel) else {
            listedCommits = Set(new.commits)
            newCommits = []
            return
        }
        let listing = listings
        // Summary's bar goes first. The full list has no bar to wait for.
        let wait = summary == nil || showsFiles ? 0 : CommitSeal.seconds * Flourish.slowdown
        Task {
            try? await Task.sleep(for: .seconds(wait))
            guard listings == listing else { return }
            newCommits = Set(new.commits).subtracting(old.commits)
            withAnimation(CommitSeal.settle) { listedCommits = Set(new.commits) }
        }
    }

    /// The branch and every changed file, or in Summary just the files,
    /// with a way back.
    private var filesPage: some View {
        VStack(spacing: 0) {
            if let summary {
                // The files take the summary's place, but not the checklist's.
                if let checklist = summary.checklist {
                    ChecklistSection(items: checklist)
                    Divider()
                }
                if let agents = summary.agents {
                    AgentsSection(agents: agents)
                    Divider()
                }
                SummaryBackBar { showsFiles = false }
            } else {
                header
            }
            Divider()
            if lastTurn != nil || !allChangedPaths.isEmpty {
                listBar
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    errorText
                    if allChangedPaths.isEmpty { noChanges }
                    fileSection("Staged", key: "staged", files: scoped(snapshot.staged))
                    fileSection("Unstaged", key: "unstaged", files: scoped(snapshot.unstaged))
                    fileSection("Against \(snapshot.baseRef ?? "base")", key: "base", files: scoped(snapshot.againstBase))
                    // The summary has these two itself.
                    if summary == nil {
                        otherProjectsSection
                        commitsSection
                    }
                }
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = snapshot.error {
            Text(error).font(.ui(size: 10)).foregroundStyle(Theme.Status.failed).padding(10)
        }
    }

    private var noChanges: some View {
        EmptyStateScaffold(title: "No Changes",
                           message: "Edits in this project show up here as they happen.",
                           size: .compact) {
            ChangesEmptyIllustration(appeared: $0, branch: snapshot.branch)
        }
        .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
        .padding(.vertical, 28)
    }

    // MARK: Summary

    /// The agent first: what it's doing, or what it last did. Then the
    /// branch as one block, from its name to its next step. Then what there
    /// is to try, and the commits.
    private func summaryPage(_ summary: ChangesSummary) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                errorText
                if SummaryAgent.hasContent(summary) {
                    SummaryAgent(summary: summary)
                    Divider()
                }
                Section {
                    if !allChangedPaths.isEmpty {
                        SummaryNumbers(snapshot: snapshot, mark: CommitMark(snapshot, place: place)) { showsFiles = true }
                    }
                    branchProgress(summary)
                    Divider()
                    if !summary.servers.isEmpty || !summary.pages.isEmpty {
                        tryIt(summary)
                        Divider()
                    }
                } header: {
                    // Stays at the top while its block scrolls.
                    // Re-render every 30s so "4m ago" stays current.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        branchTitle { freshness(now: context.date) }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                    .background(Self.headerBackground)
                }
                otherProjectsSection
                commitsSection
            }
            .padding(.bottom, 12)
        }
        .animation(Theme.Motion.layout, value: SummaryAgent.hasContent(summary))
        .animation(Theme.Motion.layout, value: summary.isWorking)
        .animation(Theme.Motion.layout, value: summary.checklist == nil)
        .animation(Theme.Motion.layout, value: summary.agents == nil)
        .animation(Theme.Motion.layout, value: summary.recap)
        .animation(Theme.Motion.layout, value: allChangedPaths.isEmpty)
        .animation(Theme.Motion.layout, value: summary.servers.map(\.id))
        .animation(Theme.Motion.layout, value: summary.pages.map(\.id))
    }

    /// "3 commits to push" over the steps to done, whatever else moved, and any
    /// buttons that aren't one of the steps.
    private func branchProgress(_ summary: ChangesSummary) -> some View {
        let progress = BranchProgress(snapshot: snapshot, pullRequest: pullRequest, isWaitingToMerge: isWaitingToMerge,
                                      isWorking: summary.isWorking, deploy: summary.deploy)
        let buttons = runAction.map { stepButtons(run: $0, showsSteps: !progress.steps.isEmpty) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.headline)
                        .font(.ui(size: Theme.TypeScale.title, weight: .semibold))
                        .lineLimit(2)
                        .fades(with: progress.headline)
                    if let detail = progress.detail {
                        Text(detail)
                            .font(.ui(size: Theme.TypeScale.bodySmall))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .help(detail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let pullRequest { pullRequestLink(pullRequest) }
            }
            if !progress.steps.isEmpty {
                BranchSteps(steps: progress.steps, actions: buttons?.steps ?? [:])
            }
            if let pull = buttons?.pull, progress.isToPull {
                Button(action: pull.perform) { Label(pull.title, benchSymbol: pull.symbol) }
                    .buttonStyle(.prominent(.regular, fullWidth: true))
                    .help(pull.help)
            }
            if !progress.notes.isEmpty {
                Text(progress.notes.joined(separator: " · "))
                    .font(.ui(size: Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
            }
            if let buttons, case let others = buttons.others.filter({ !progress.isToPull || $0.id != buttons.pull?.id }), !others.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(others) { item in
                        Button(action: item.perform) { Label(item.title, benchSymbol: item.symbol) }
                            .buttonStyle(.secondary(.small))
                            .disabled(item.disabled)
                            .help(item.help)
                    }
                }
            }
            if let actionProblem {
                Text(actionProblem)
                    .font(.ui(size: Theme.TypeScale.meta))
                    .foregroundStyle(Theme.Status.failed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .animation(Theme.Motion.layout, value: progress)
    }

    /// The branch you're on, as the title of the panel: its name in full
    /// size beside a mark, with the base it merges into (a menu to change
    /// it) underneath. The mark is solid off the default branch and quiet
    /// on it, so which of the two you're on shows without reading.
    private func branchTitle<Trailing: View>(@ViewBuilder trailing: () -> Trailing) -> some View {
        let onBase = snapshot.branch != nil && snapshot.branch == shortBase
        let stands = NotableBranch.pick(snapshot.branch, base: snapshot.baseRef) != nil
        return HStack(spacing: 9) {
            Image(benchSymbol: "arrow.triangle.branch")
                .font(.ui(size: 14, weight: .semibold))
                .foregroundStyle(stands ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 30)
                .background(stands ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(snapshot.branch ?? "No branch")
                    .font(.ui(size: Theme.TypeScale.title, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(snapshot.branch ?? "")
                    .accessibilityLabel(snapshot.branch.map { "On branch \($0)" } ?? "No branch")
                HStack(spacing: 4) {
                    // On main itself "into main" would say nothing.
                    Text(onBase ? "vs" : "into")
                        .foregroundStyle(.secondary)
                    BasePicker(current: snapshot.baseRef, shortName: onBase ? nil : shortBase, chosen: snapshot.chosenBase,
                               hasPullRequest: pullRequest?.base != nil, branches: snapshot.branches ?? [], choose: chooseBase)
                    Spacer(minLength: 6)
                    trailing()
                }
                .font(.ui(size: Theme.TypeScale.bodySmall))
                .lineLimit(1)
            }
        }
    }

    /// The buttons that are steps, and the rest: Review, your own, and
    /// Merge When Ready, which is worth its own words while checks run.
    /// With no steps showing, whatever can still be pressed joins the rest.
    private func stepButtons(run: @escaping (String) -> String?, showsSteps: Bool)
        -> (steps: [BranchProgress.Step: ActionItem], pull: ActionItem?, others: [ActionItem]) {
        let items = actionItems(run: run)
        var steps: [BranchProgress.Step: ActionItem] = [:]
        for (step, role) in [(BranchProgress.Step.commit, ClaudeAction.Role.commit), (.push, .push), (.pullRequest, .pullRequest), (.merge, .merge)] {
            guard let id = actions.first(where: { $0.role == role })?.id.uuidString else { continue }
            steps[step] = items.first { $0.id == id }
        }
        let pullID = actions.first { $0.role == .pull }?.id.uuidString
        let taken = Set(steps.values.map(\.id))
        let isChecking = pullRequest?.state == .open && pullRequest?.checks == .pending
        let others = items.filter { item in
            if !taken.contains(item.id) { return true }
            if !showsSteps { return !item.disabled }
            return isChecking && item.id == steps[.merge]?.id && !item.disabled
        }
        return (steps, items.first { $0.id == pullID }, others)
    }

    /// The project's running servers and today's pages.
    private func tryIt(_ summary: ChangesSummary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Try it")
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 3)
            ForEach(summary.servers) { server in
                ServerRow(server: server, projectID: summary.projectID) { summary.stopServers([server.port]) }
            }
            ForEach(summary.pages) { ArtifactRow(link: $0, opensInTabs: summary.opensInTabs) }
        }
        .padding(.bottom, 6)
    }

    // MARK: Header

    /// Branch, how it stands against the base and the remote, and what
    /// Claude can do next: the branch as the title, over the base it merges
    /// into, then a row for the remote and one for any pull request. Under them, every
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

    /// The branch and its base, and how far apart they are.
    private func branchRow(now: Date) -> some View {
        branchTitle {
            baseStatus
                .fixedSize()
            if snapshot.branches == nil {
                freshness(now: now)
            }
        }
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

    /// "#42 ↗", which opens the pull request on GitHub.
    private func pullRequestLink(_ pr: PullRequestInfo) -> some View {
        Button { NSWorkspace.shared.open(pr.url) } label: {
            HStack(spacing: 3) {
                Text(verbatim: "#\(pr.number)").fontWeight(.medium)
                Image(benchSymbol: "arrow.up.right").font(.ui(size: 8, weight: .semibold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.link)
        .fixedSize()
        .pointerStyle(.link)
        .help("#\(pr.number) \(pr.title). Click to open it on GitHub.")
        .accessibilityLabel("Open pull request \(pr.number) on GitHub")
    }

    /// The pull request's number, a link to it, and where its checks stand.
    private func pullRequestRow(_ pr: PullRequestInfo) -> some View {
        HStack(spacing: 5) {
            RowIcon("arrow.triangle.pull")
            pullRequestLink(pr)
            pullRequestStatus(pr)
            Spacer(minLength: 0)
        }
        .help("#\(pr.number) \(pr.title). Click the number to open it on GitHub.")
    }

    /// "20h ago ↻": when the remote was last fetched, and a button to fetch
    /// again, or just the time on a Mac you're only watching. While it
    /// fetches a spinner takes the arrow's place.
    @ViewBuilder
    private func freshness(now: Date) -> some View {
        let ago = shortFreshness(now: now)
        if let refresh {
            Button(action: refresh) {
                HStack(spacing: 4) {
                    if isFetching {
                        Text("Fetching…")
                    } else if fetchProblem != nil {
                        Text("Couldn't fetch").foregroundStyle(Theme.Status.failed)
                    } else if let ago {
                        Text(ago)
                    }
                    BenchIcon("arrow.clockwise")
                        .opacity(isFetching ? 0 : 1)
                        .overlay { if isFetching { ProgressView().controlSize(.mini) } }
                }
                .font(.ui(size: Theme.TypeScale.meta))
                .foregroundStyle(.secondary)
                .fixedSize()
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderlessIcon)
            .allowsHitTesting(!isFetching)
            .help(freshnessHelp(now: now, refreshable: true))
            .accessibilityLabel(isFetching ? "Fetching" : "Fetch")
            .accessibilityValue(isFetching ? "" : fetchProblem != nil ? "Couldn't fetch" : ago ?? "")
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

    /// "Fetched 4m ago. Forked from main 2d ago. Click to fetch again."
    private func freshnessHelp(now: Date, refreshable: Bool) -> String {
        var parts: [String] = []
        if refreshable, let fetchProblem { parts.append("Couldn't fetch: \(fetchProblem)\n") }
        if let fetched = snapshot.lastFetch {
            parts.append("Fetched \(CommitRow.relative(fetched, now: now)).")
        } else if snapshot.upstream != nil {
            parts.append("Never fetched.")
        }
        if let base = snapshot.baseRef, let forked = snapshot.forkedAt, snapshot.branch != base {
            parts.append("Forked from \(shortBase ?? base) \(CommitRow.relative(forked, now: now)).")
        }
        if refreshable { parts.append("Click to fetch again.") }
        return parts.joined(separator: " ")
    }

    // MARK: Actions

    /// The Claude actions as items for the actions row. Commit greys out on
    /// a clean tree and Push when everything's pushed. Pull shows only while
    /// there are commits to pull. Open PR hides on the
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
            let prompt = action.filledPrompt(branch: snapshot.branch, base: pullRequest?.base ?? shortBase, pullRequest: pullRequest?.number)
            let id = action.id.uuidString
            switch action.role {
            case .merge:
                guard let pr = pullRequest, pr.state == .open || pr.state == .draft else { return [] }
                // Read what it does, then merge it: Review sits just before Merge.
                return [reviewItem].compactMap { $0 } + [mergeItem(action, id: id, pr: pr, prompt: prompt, run: run)]
            // Once there's a pull request, the PR row above links to it.
            case .pullRequest where pullRequest != nil || snapshot.branch == nil || snapshot.branch == shortBase:
                return []
            case .pull where (snapshot.unpulled ?? 0) == 0:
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
        case .pull, .pullRequest, .merge, .custom:
            return true
        }
    }

    /// The button worth filling in: the step the branch is waiting on.
    /// Commit while there are uncommitted changes, then Push, then Open PR,
    /// then Merge or Fix Checks, and Pull when none of those is due. Custom actions are never picked, since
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
        // Hidden unless there's something to pull.
        return byRole(.pull)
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
            let (written, generated) = files.splitByGenerated
            Section {
                Fold(isOpen: !collapsed.contains(key)) {
                    // A stack of its own, so the section folds as one piece. Lazy,
                    // since a big branch can change hundreds of files.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        switch listStyle {
                        case .list: groupedRows(written)
                        case .tree: treeRows(written, section: key)
                        }
                        if !generated.isEmpty { generatedRows(generated, section: key) }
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
                        .help(generated.isEmpty || written.isEmpty ? "" : "Not counting \(GeneratedFiles.title(for: generated).lowercased())")
                }
                .background(Self.headerBackground)
            }
        }
    }

    /// Snapshots, lockfiles and the like, last in their section under a
    /// row that opens and closes them, with their own counts.
    @ViewBuilder
    private func generatedRows(_ files: [FileChange], section: String) -> some View {
        // No folder's path is empty, so this can't be one's key.
        let key = "\(section)/"
        let title = GeneratedFiles.title(for: files)
        let totals = ChangeTotals(files)
        let isOpen = !collapsedFolders.contains(key)
        FolderRow(name: title, path: "Written by tools, so counted apart from the rest", depth: 0, fileCount: files.count,
                  additions: totals.additions, deletions: totals.deletions, isExpanded: isOpen, isGenerated: true) {
            if isOpen { collapsedFolders.insert(key) } else { collapsedFolders.remove(key) }
        }
        .padding(.top, 4)
        if isOpen {
            switch listStyle {
            case .list: groupedRows(files)
            case .tree: treeRows(files, section: section, depth: 1)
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
    private func treeRows(_ files: [FileChange], section: String, depth: Int = 0) -> some View {
        let closed = Set(collapsedFolders.compactMap { key -> String? in
            key.hasPrefix(section + "/") ? String(key.dropFirst(section.count + 1)) : nil
        })
        ForEach(ChangesTree(files).rows(collapsed: closed)) { row in
            switch row.content {
            case .folder(let name, let path, let count, let additions, let deletions):
                let key = "\(section)/\(path)"
                FolderRow(name: name, path: path, depth: depth + row.depth, fileCount: count,
                          additions: additions, deletions: deletions,
                          isExpanded: !collapsedFolders.contains(key)) {
                    if collapsedFolders.contains(key) { collapsedFolders.remove(key) } else { collapsedFolders.insert(key) }
                }
            case .file(let file):
                fileRow(file, depth: depth + row.depth)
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
        let commits = snapshot.commits.filter { listedCommits?.contains($0.hash) ?? true }
        if !commits.isEmpty {
            let isOpen = !collapsed.contains("commits")
            Section {
                Fold(isOpen: isOpen) {
                    // Re-render every 30s so "4m ago" stays current.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(commits) { commit in
                                Group {
                                    if let openCommit {
                                        Button { openCommit(commit) } label: {
                                            CommitRow(commit: commit, now: context.date)
                                        }
                                        .buttonStyle(CommitRowStyle())
                                    } else {
                                        CommitRow(commit: commit, now: context.date)
                                    }
                                }
                                .background { if newCommits.contains(commit.hash) { CommitWash(color: TerminalTheme.shared.added) } }
                                .transition(CommitArrival())
                            }
                        }
                    }
                }
            } header: {
                DisclosureHeader(title: "Commits", count: commits.count, insets: Self.headerInsets,
                                 isCollapsed: !isOpen) {
                    if collapsed.contains("commits") { collapsed.remove("commits") } else { collapsed.insert("commits") }
                }
                .background(Self.headerBackground)
            }
        }
    }
}

// MARK: - Pieces

/// One Claude action, ready to show as a button or a menu item.
struct ActionItem: Identifiable {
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
    /// The row over a section's generated files, which isn't a folder. Its
    /// counts stay while it's open, since the section's leave them out.
    var isGenerated = false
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
                if !isGenerated {
                    Image(benchSymbol: "folder.fill")
                        .font(.ui(size: 10))
                        .foregroundStyle(Theme.accent.opacity(0.75))
                        .frame(width: 14)
                }
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 6)
                if !isExpanded || isGenerated {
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
            BenchIcon(symbol)
                .font(.ui(size: 10))
                .frame(width: 18, height: 16)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(isHovering ? Theme.Fill.pressed : Theme.Fill.hover))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .playsIcons()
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

/// A section's line counts, without its generated files unless they're
/// all there is.
private struct TotalsLabel: View {
    let files: [FileChange]

    var body: some View {
        let lead = files.headline
        LineCounts(additions: lead.additions, deletions: lead.deletions)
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

struct CommitRow: View {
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
        date.shortAgo(now: now)
    }
}

/// The base's name, with a menu of branches to compare against when the
/// caller can change it.
private struct BasePicker: View {
    let current: String?
    var shortName: String? = nil
    let chosen: String?
    /// Whether the branch has a pull request, whose base is the usual one.
    var hasPullRequest = false
    let branches: [String]
    let choose: ((String?) -> Void)?

    var body: some View {
        if let choose {
            Menu {
                Button {
                    choose(nil)
                } label: {
                    let usual = hasPullRequest ? "Pull request's base" : "Default branch"
                    if chosen == nil { Label(usual, benchSymbol: "checkmark") } else { Text(usual) }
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
        var snapped = full
        snapped.unstaged += [file("src/sim/__snapshots__/race.test.ts.snap", .modified, 4020, 12)]
        draw(snapped, name: "changes-generated-list", folder: folder)
        draw(snapped, name: "changes-generated-tree", folder: folder, style: .tree)
        draw(snapped, name: "summary-generated-both", folder: folder, summary: ChangesSummary(projectID: UUID()))
        snapped.againstBase = []
        draw(snapped, name: "summary-generated", folder: folder, summary: ChangesSummary(projectID: UUID()))
        snapped.unstaged = [file("src/__snapshots__/race.test.ts.snap", .modified, 4020, 12), file("package-lock.json", .modified, 310, 95)]
        draw(snapped, name: "summary-generated-only", folder: folder, summary: ChangesSummary(projectID: UUID()))
        let recap = ChangesSummary.Recap(text: "Added race control rules and tests for them. All 214 tests pass.", at: .now.addingTimeInterval(-240))
        drawSummaries(full, clean: clean, recap: recap, to: folder)
        // Without recaps, the opening of the agent's own reply.
        let reply = "[PR #301](https://github.com) is merged into `main`, and the new build is in `/Applications`. I deleted the branch on GitHub and locally.\n\nWorkbench is still running the old copy, so **quit and reopen it** to get the new step buttons."
        draw(clean, name: "summary-reply", folder: folder,
             summary: ChangesSummary(projectID: UUID(), recap: .init(summary: "", closing: reply, at: .now.addingTimeInterval(-1020))))
    }

    /// Summary at each step, from an agent at work to a merged branch.
    private static func drawSummaries(_ full: ChangesSnapshot, clean: ChangesSnapshot, recap: ChangesSummary.Recap, to folder: URL) {
        let done = ChangesSummary(projectID: UUID(), recap: recap)
        var dirty = full
        dirty.total = ChangeTotals(files: 6, additions: 339, deletions: 12)
        draw(dirty, name: "summary-working", folder: folder,
             summary: ChangesSummary(projectID: UUID(), isWorking: true, workingSince: .now.addingTimeInterval(-134)))
        let checklist = [
            ChecklistItem(id: "1", title: "Write the race control rules", status: .completed),
            ChecklistItem(id: "2", title: "Test them against last season", status: .inProgress),
            ChecklistItem(id: "3", title: "Show the flags on the timeline", status: .pending),
        ]
        let page = ArtifactLink(url: "https://claude.ai/artifact/sample", title: "Race control: before and after", updated: .now.addingTimeInterval(-1500))
        var fresh = dirty
        fresh.againstBase = []; fresh.commits = []; fresh.total = nil
        draw(fresh, name: "summary-checklist", folder: folder,
             summary: ChangesSummary(projectID: UUID(), isWorking: true, workingSince: .now.addingTimeInterval(-164),
                                     checklist: checklist, pages: [page]))
        let split = ChangesSummary(projectID: UUID(), recap: recap, checklist: checklist, pages: [page])
        draw(dirty, name: "summary-checklist-split", folder: folder, summary: split)
        // The branch's name stays at the top, over what scrolls under it.
        var long = dirty
        long.commits = (1...12).map { Commit(hash: "abc\($0)", shortHash: "abc123\($0)", subject: "Race control rules, part \($0)", body: "", author: "", date: .now) }
        draw(long, name: "summary-scrolled", folder: folder, summary: split, scrolledBy: 270)
        draw(dirty, name: "summary-commit", folder: folder, summary: done)
        var behind = dirty
        behind.behindBase = 3; behind.unpulled = 1
        draw(behind, name: "summary-behind", folder: folder, summary: done)
        var committed = full
        committed.unstaged = []
        committed.unpushed = 3
        draw(committed, name: "summary-push", folder: folder, summary: done)
        committed.unpushed = 0
        draw(committed, name: "summary-open", folder: folder, summary: done)
        func pullRequest(_ state: PullRequestInfo.State, _ checks: PullRequestInfo.Checks, passed: Int, failing: [String] = []) -> PullRequestInfo {
            PullRequestInfo(number: 42, title: "Race control rules", url: URL(string: "https://github.com")!, state: state,
                            checks: checks, passedCount: passed, totalCount: 5, failingNames: failing)
        }
        draw(committed, name: "summary-checks", folder: folder, summary: done, pullRequest: pullRequest(.open, .pending, passed: 3))
        draw(committed, name: "summary-failing", folder: folder, summary: done, pullRequest: pullRequest(.open, .failing, passed: 4, failing: ["lint"]))
        draw(committed, name: "summary-ready", folder: folder, summary: done, pullRequest: pullRequest(.open, .passing, passed: 5))
        var merged = done
        merged.deploy = DeployInfo(state: .deploying, prNumber: 42, prTitle: "", environments: ["production"])
        draw(committed, name: "summary-merged", folder: folder, summary: merged, pullRequest: pullRequest(.merged, .passing, passed: 5))
        draw(clean, name: "summary-clean", folder: folder, summary: done)
        var toPull = clean
        toPull.unpulled = 4
        draw(toPull, name: "summary-pull", folder: folder, summary: done)
        draw(toPull, name: "changes-pull", folder: folder)
        var main = clean
        main.unstaged = full.unstaged
        draw(main, name: "summary-main", folder: folder, summary: done)
        var huge = dirty
        huge.total = ChangeTotals(files: 1204, additions: 128_406, deletions: 91_220)
        draw(huge, name: "summary-huge", folder: folder, summary: done)
    }

    /// The default theme's colors, so a light picture isn't drawn with the
    /// dark theme's.
    private static func useTheme(dark: Bool) {
        let theme = dark ? BuiltInTheme.defaultDark : .defaultLight
        func color(_ rgb: TerminalColors.RGB) -> NSColor { NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }
        TerminalTheme.shared.setForTesting(background: color(theme.background), foreground: color(theme.foreground),
                                           ansi: theme.palette.map(color), cursor: color(theme.cursor))
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
    }

    private static func draw(_ snapshot: ChangesSnapshot, name: String, folder: URL, style: ChangesListStyle = .list,
                             summary: ChangesSummary? = nil, pullRequest: PullRequestInfo? = nil, scrolledBy: CGFloat = 0) {
        // The style from a store of its own, so drawing doesn't change the app's setting.
        let defaults = UserDefaults(suiteName: "ChangesListPreview")!
        defaults.set(style.rawValue, forKey: ChangesListStyle.key)
        var view = ChangesList(snapshot: snapshot, openDiff: { _ in }, refresh: {}, chooseBase: { _ in }) { _ in EmptyView() }
        view.actions = ClaudeAction.defaults + [ClaudeAction(name: "Tidy", prompt: "Tidy", symbol: "wand.and.stars"),
                                                ClaudeAction(name: "Make merge", prompt: "Merge")]
        view.runAction = { _ in nil }
        view.reviewLatestTurn = {}
        view.summary = summary
        view.pullRequest = pullRequest
        view.reviewPullRequest = { _ in }
        view.mergeWhenReady = { _ in }
        if !snapshot.unstaged.isEmpty {
            view.lastTurn = LastTurnFiles(paths: Set(snapshot.unstaged.map(\.path)), startedAt: .now.addingTimeInterval(-180))
        }
        // For the pages under Try it. From a file that isn't there, so it's empty.
        let store = AppStore(fileURL: folder.appendingPathComponent("no-state.json"))
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            useTheme(dark: mode == "dark")
            let host = NSHostingView(rootView: view.frame(width: 300, height: 520).background(TerminalTheme.shared.panel ?? .clear)
                .environment(store)
                .defaultAppStorage(defaults))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.setFrameSize(NSSize(width: 300, height: 520))
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            if scrolledBy > 0, let scroll = scrollView(in: host) {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: scrolledBy))
                scroll.reflectScrolledClipView(scroll.contentView)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
        }
    }
}
#endif
