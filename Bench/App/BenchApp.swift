import BenchKit
import SwiftUI

@main
enum BenchMain {
    static func main() {
        // See TestHost: the test host must not act like the app.
        if TestHost.isRunning { TestHostApp.main() } else { BenchApp.main() }
    }
}

struct BenchApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var store: AppStore
    @State private var terminals: TerminalManager
    @State private var monitors: RepoMonitors
    @State private var files: FileListMonitors
    @State private var updater: Updater
    @State private var shortcuts: TabShortcuts
    @State private var claudeActions = ClaudeActions()
    @State private var icons: ProjectIcons
    @State private var ports: PortScanner
    @State private var reviewComments = ReviewComments()
    @State private var previews: PreviewPages
    @State private var pullRequests: PullRequests
    @State private var deployments: Deployments
    @State private var cleaner: WorktreeCleaner
    @State private var worktreeScanner: WorktreeScanner
    @State private var companion: Companion
    @State private var requests: ProjectRequests
    @State private var feedbackAgent: FeedbackAgent
    @State private var offlineQueue: OfflineQueue
    @State private var remoteMacs: RemoteMacs
    @State private var whatsNew = WhatsNew()
    @State private var automations: Automations

    init() {
        // Before anything reads its files or settings: an import staged in
        // Settings > General, put in place now so the running app couldn't
        // save over it.
        SettingsTransfer.applyPending()
        // Before any panel reads it, and after an import that may have set it.
        CodeChangesStyle.settle()
        // First, so a crash anywhere in launch is reported next time.
        Analytics.start()
        // Before any window or terminal exists, so they start in the right look.
        AppAppearance.shared.apply()
        #if DEBUG
        // Crashes here, to check crash reports reach PostHog: launch with
        // BENCH_CRASH=1 BENCH_ANALYTICS=1, then again without BENCH_CRASH.
        if ProcessInfo.processInfo.environment["BENCH_CRASH"] != nil {
            fatalError("BENCH_CRASH test crash")
        }
        #endif
        let info = Bundle.main.infoDictionary
        ChatTiming.start(file: BenchPaths.support.appendingPathComponent("chat-timing.log"),
                         version: "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        #if DEBUG
        // Writes every part of the setup to a settings file, then quits.
        if let path = ProcessInfo.processInfo.environment["BENCH_EXPORT_SETTINGS"] {
            let data = try? SettingsTransfer.export(Set(SettingsTransfer.Section.allCases))
            try? data?.write(to: URL(fileURLWithPath: path))
            exit(data == nil ? 1 : 0)
        }
        // Prints the recap for a transcript's latest turn, then quits.
        if let path = ProcessInfo.processInfo.environment["BENCH_RECAP"] {
            let turn = Recaps.turn(transcript: path)
            print(turn?.text ?? "No turn found")
            print("\nUsed tools: \(turn?.usedTools ?? false)\nRecap: \(turn.flatMap { Recaps.write($0.text, profile: ClaudeAccounts.mainProfile) } ?? "none")")
            exit(0)
        }
        // Prints what Usage counts by model, then quits.
        if ProcessInfo.processInfo.environment["BENCH_USAGE_REPORT"] != nil {
            UsageLedger.printReport()
            exit(0)
        }
        // Draws the Usage page to PNGs in this folder, light and dark, then quits.
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_USAGE"] {
            UsageView.renderForTesting(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_EMPTY_STATES"] {
            EmptyStatesPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_PICKUP_SHEET"] {
            TicketsPagePreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_SENDTASKS_SHEET"] {
            SendTasksSheetPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_REMOTE"],
           let file = ProcessInfo.processInfo.environment["BENCH_RENDER_REMOTE_SNAPSHOT"] {
            RemoteRowsPreview.render(to: URL(fileURLWithPath: folder), snapshotFile: URL(fileURLWithPath: file))
            exit(0)
        }
        // BENCH_DARK=1 starts a test copy in dark mode, for screenshots.
        if ProcessInfo.processInfo.environment["BENCH_DARK"] != nil {
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_CHANGES"] {
            ChangesListPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_CODE"],
           let file = ProcessInfo.processInfo.environment["BENCH_RENDER_CODE_FILE"] {
            SyntaxColorsPreview.render(to: URL(fileURLWithPath: folder), file: URL(fileURLWithPath: file))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_REVIEW"],
           let repo = ProcessInfo.processInfo.environment["BENCH_RENDER_REVIEW_REPO"] {
            ReviewPreview.render(to: URL(fileURLWithPath: folder), repo: repo)
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_PR_BRIEF"] {
            PullRequestBriefPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_ALERTS"] {
            BenchAlertPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_TABS"] {
            TabStripPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_DICTATION"] {
            DictationPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_COMPOSER"] {
            ComposerPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let seconds = ProcessInfo.processInfo.environment["BENCH_COMPOSER_RIG"].flatMap(Double.init) {
            ComposerRig.run(every: seconds)
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_WORKLOG"] {
            WorkLogPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_STEPS"] {
            StepsBarPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_ROWS"] {
            LocalRowsPreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_THEME"] {
            ThemePreview.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        if let folder = ProcessInfo.processInfo.environment["BENCH_RENDER_ACTIVITY_THEMES"] {
            ThemePreview.renderActivity(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        #endif
        Task.detached(priority: .userInitiated) { Tools.resolveIfNeeded() }
        let store = AppStore()
        ArtifactLinks.store = store
        WebLinks.store = store
        ClipboardFeedback.onCopy = { message, symbol in
            Toasts.shared.show(message, symbol: symbol, tone: .neutral, dedupeKey: "copy")
        }
        Analytics.launched([
            "projects": store.projects.filter { $0.parentID == nil }.count,
            "agents": store.projects.filter { $0.isWorktree && !$0.isExternalWorktree }.count,
            "welcome_seen": !store.showsWelcome,
            "chat_view_default": AppStore.newClaudeTabsShowChat,
            "code_changes_style": UserDefaults.standard.string(forKey: CodeChangesStyle.key) ?? "none",
        ])
        SidebarLayout.registerDefault(hasProjects: !store.projects.isEmpty)
        store.startClock()
        ClaudeAccounts.shared.start()
        // Read the Codex account list before anything reads Codex's
        // sessions. Its sign-ins are checked only once Codex is offered.
        if Agents.isOffered(.codex) { CodexAccounts.shared.start() } else { _ = CodexAccounts.shared }
        // Hooks you agreed to install, brought up to date with this version.
        Task.detached(priority: .utility) { Agents.updateInstalledHooks() }
        let terminals = TerminalManager(store: store)
        store.isBusy = { [weak terminals] id in terminals?.isClaudeBusy(inProject: id) ?? false }
        store.tabIsWorking = { [weak terminals] id in terminals?.tabIsWorking(id) ?? false }
        _store = State(initialValue: store)
        _terminals = State(initialValue: terminals)
        let macs = RemoteMacs()
        _remoteMacs = State(initialValue: macs)
        // The Mac you chose to open to. One of its projects opens once it
        // has connected (see OpensRemoteProject).
        store.sidebarHost = macs.launchHost
        // An agent on another Mac needs you: the same tone and banner as
        // one on this Mac, by the same rules (see `setClaudeState`).
        macs.onWaiting = { [weak store, weak terminals, weak macs] host, alert in
            guard let store, let terminals, let macs else { return }
            let key = RemoteMacs.key(host: host, projectID: alert.projectID)
            let open = macs.openTabs[key]
            let isLooking = NSApp.isActive && !store.showsPage
                && store.selectedRemote == RemoteSelection(host: host, projectID: alert.projectID)
                && (open == nil || open == .session(alert.sessionID))
            if !isLooking { Chime.play(.needsYou) }
            if !NSApp.isActive {
                terminals.notifier.notifyRemoteWaiting(mac: macs.name(for: host), host: host, alert: alert)
                NSApp.requestUserAttention(.informationalRequest)
            }
        }
        macs.onWaitingEnded = { [weak terminals] sessionID in terminals?.notifier.clear(tabID: sessionID) }
        terminals.notifier.openRemote = { [weak store, weak macs] host, projectID, sessionID in
            guard let store, let macs, macs.client(for: host) != nil else { return }
            macs.openTabs[RemoteMacs.key(host: host, projectID: projectID)] = .session(sessionID)
            store.selectedRemote = RemoteSelection(host: host, projectID: projectID)
            NSApp.activate()
        }
        let pullRequests = PullRequests()
        pullRequests.onChecksFinished = { [weak terminals] projectID, project, pr, waiting in
            terminals?.notifier.notifyChecks(project: project, projectID: projectID, pr: pr, waitingToMerge: waiting)
        }
        pullRequests.onReadyToMerge = { [weak terminals, weak store] projectID, prompt in
            guard let project = store?.project(projectID) else { return }
            _ = terminals?.sendToClaude(prompt, in: project, send: true)
        }
        let deployments = Deployments()
        pullRequests.onMerged = { [weak deployments] projectID, name, pr, justNow in
            deployments?.watch(projectID: projectID, name: name, pr: pr)
            // A merge you were waiting on gets a word, like checks and deploys do.
            if justNow {
                Toasts.shared.show("\(name) #\(pr.number) merged",
                                   subtitle: pr.title,
                                   symbol: "arrow.triangle.merge",
                                   tone: .merged,
                                   dedupeKey: "pr-merged-\(projectID)-\(pr.number)")
            }
        }
        deployments.onFinished = { [weak terminals] projectID, project, deploy in
            terminals?.notifier.notifyDeploy(project: project, projectID: projectID, deploy: deploy)
        }
        _pullRequests = State(initialValue: pullRequests)
        _deployments = State(initialValue: deployments)
        let cleaner = WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests)
        _cleaner = State(initialValue: cleaner)
        store.isMergedAndIdle = { [weak cleaner, weak store, weak terminals] id in
            guard cleaner?.waiting[id] != nil, let project = store?.project(id), let terminals else { return false }
            return ![.working, .remoteWorking, .waiting].contains(terminals.activity(for: project))
        }
        _worktreeScanner = State(initialValue: WorktreeScanner(store: store))
        let monitors = RepoMonitors()
        let files = FileListMonitors()
        _files = State(initialValue: files)
        let icons = ProjectIcons()
        _monitors = State(initialValue: monitors)
        // A project in a window of its own keeps its repo watched.
        store.onWindowedChanged = { [weak monitors] ids in monitors?.windowed = ids }
        _icons = State(initialValue: icons)
        let shortcuts = TabShortcuts()
        let ports = PortScanner()
        _shortcuts = State(initialValue: shortcuts)
        _ports = State(initialValue: ports)
        let snapshots = CompanionSnapshots(
            store: store, terminals: terminals, pullRequests: pullRequests, deployments: deployments, monitors: monitors, files: files, icons: icons,
            cleaner: cleaner, shortcuts: shortcuts, ports: ports)
        let companion = Companion(snapshots: snapshots)
        _companion = State(initialValue: companion)
        let feedbackAgent = FeedbackAgent(store: store, terminals: terminals, cleaner: cleaner)
        feedbackAgent.notifyPhone = { [weak companion] title, body, projectID, tabID in
            guard companion?.isEnabled == true else { return }
            companion?.push.notify(title: title, body: body, projectID: projectID, sessionID: tabID)
        }
        _feedbackAgent = State(initialValue: feedbackAgent)
        // Prompts the phone queued while this Mac was asleep.
        let offlineQueue = OfflineQueue(
            token: { [weak companion] in companion?.token },
            isEnabled: { [weak companion] in companion?.isEnabled == true },
            relayURL: QueueRelay.urlForBuild(),
            start: { [weak store] prompt in
                guard let store, let parent = store.project(store.rootID(of: prompt.projectID)) else { return nil }
                guard OfflineQueue.isGitFolder(parent.url) else { throw OfflineQueue.NotGit() }
                return try await snapshots.startAgent(parentID: prompt.projectID, prompt: prompt.prompt, branch: "", base: nil, fromQueue: true)
            },
            folder: BenchPaths.support.appendingPathComponent("OfflineQueue", isDirectory: true))
        offlineQueue.notifyPhone = { [weak companion] title, body, projectID, tabID in
            guard companion?.isEnabled == true else { return }
            companion?.push.notify(title: title, body: body, projectID: projectID, sessionID: tabID)
        }
        companion.onTokenWillChange = { [weak offlineQueue] old in
            Task { await offlineQueue?.drain(oldToken: old) }
        }
        companion.onTurnedOn = { [weak offlineQueue] in
            Task { await offlineQueue?.check() }
        }
        companion.onPhoneConnected = { [weak offlineQueue] in
            Task { await offlineQueue?.phoneConnected() }
        }
        offlineQueue.onFailure = { [weak terminals] failures in
            guard let first = failures.first else { return }
            terminals?.notifier.notifyQueuedFailures(count: failures.count, firstReason: first.reason)
        }
        terminals.notifier.openQueuedPrompts = { [weak offlineQueue] in
            offlineQueue?.showsFailedPrompts = true
            NSApp.activate()
        }
        offlineQueue.start()
        _offlineQueue = State(initialValue: offlineQueue)
        let runner = BenchCommandRunner(store: store, terminals: terminals, snapshots: snapshots)
        runner.discardFeedback = { [weak feedbackAgent] folder in
            feedbackAgent?.discard(folder: folder) ?? (false, "Workbench isn't ready.")
        }
        runner.notify = { [weak store, weak terminals, weak companion] request in
            guard let store, let terminals, let companion else { return (false, "Workbench isn't ready.") }
            return Self.notify(request, store: store, terminals: terminals, companion: companion)
        }
        runner.tailscalePort = { [weak companion] port in
            guard let companion else { return (false, "Workbench isn't ready.") }
            guard let port else { return (true, "Tailscale Serve listens on port \(companion.servePort).") }
            guard companion.isEnabled else {
                return (false, "Turn on \"Let my iPhone and other Macs connect\" in Workbench's settings first.")
            }
            guard Tailscale.isInstalled else { return (false, "Tailscale isn't installed on this Mac.") }
            guard port != companion.servePort else { return (true, "Tailscale Serve already listens on port \(port). Nothing changed.") }
            if let problem = await companion.setServePort(port) {
                return (false, "Still on port \(companion.servePort). Port \(port) didn't work: \(problem)")
            }
            if let error = companion.tailscaleError {
                return (false, "Port \(port) is saved, but Tailscale isn't ready: \(error)")
            }
            return (true, "Tailscale Serve now listens on port \(port). Pair your devices again with the new code in Settings › Remote Access.")
        }
        runner.phones = { [weak companion] in
            guard let companion, companion.isEnabled else { return nil }
            return companion.push.devices.map(\.name)
        }
        let automations = Automations()
        automations.start = { [weak store, weak terminals] automation, due in
            guard let store, let terminals else { throw Automations.Problem(message: "Workbench isn't ready.") }
            return try await AutomationRunner.start(automation, due: due, store: store, terminals: terminals)
        }
        automations.look = { [weak store, weak terminals] run in
            guard let store, let terminals else { return .working }
            return AutomationRunner.sight(of: run, store: store, terminals: terminals)
        }
        automations.percentUsed = { [weak store] automation in
            // Only Claude's plan is known well enough to hold a run back.
            guard let store, (automation.agent ?? Agents.standard.id) == .claude else { return nil }
            let usage = ClaudeAccounts.shared.monitor(for: store.claudeAccountID(for: automation.projectID)).usage
            let now = Date()
            return usage?.limits.filter { !$0.isPerModel && $0.dollars == nil && $0.resetsAt.map { $0 > now } != false }.map(\.percent).max()
        }
        automations.tidy = { [weak store, weak terminals] run in
            guard let store, let terminals else { return false }
            return await AutomationRunner.tidy(run, store: store, terminals: terminals, snapshots: snapshots)
        }
        automations.announce = { [weak store, weak terminals, weak companion] title, message in
            guard let store, let terminals, let companion, let message = NotifyRequest.trimmed(message) else { return }
            _ = Self.notify(NotifyRequest(title: title, message: message), store: store, terminals: terminals, companion: companion)
        }
        companion.server.automations = automations
        automations.begin()
        _automations = State(initialValue: automations)
        runner.automations = automations
        let previews = PreviewPages()
        _previews = State(initialValue: previews)
        runner.pages = PageControl(store: store, previews: previews)
        previews.driving.interrupt = { [weak terminals] tabID in _ = terminals?.interrupt(tabID: tabID) }
        previews.permissions.announce = { [weak store, weak terminals, weak companion] request, tabID, projectID in
            let title = "\(request.agent) wants to use a browser tab"
            terminals?.notifier.notifyMessage(title: title, body: "\(request.site) in \(request.projectName). Open the tab to allow or deny it.",
                                              tabID: tabID, projectID: projectID)
            // The iPhone hears too, and opens the agent's conversation,
            // where the same question is waiting.
            guard let store, let companion, companion.isEnabled, let agentTab = request.agentTab else { return }
            companion.push.notify(title: title, body: "\(request.site) in \(request.projectName). Open it to allow or deny.",
                                  projectID: store.projects.first { $0.tabs.contains { $0.id == agentTab } }?.id, sessionID: agentTab, kind: .messages)
        }
        // Paired devices hear who's using a tab, and what's being asked, as it happens.
        companion.server.previews = previews
        previews.driving.changed = { [weak companion] in companion?.server.sendNow() }
        previews.permissions.changed = { [weak companion] in companion?.server.sendNow() }
        let requests = ProjectRequests(runner: runner)
        _requests = State(initialValue: requests)
        AppDelegate.terminals = terminals
        AppDelegate.store = store
        AppDelegate.icons = icons
        _updater = State(initialValue: Updater(terminals: terminals))
        // Before any tab starts, so kept tabs know whether to join a session.
        SessionKeeper.prepare()
        // Bring every Claude conversation back, once the window is up.
        _ = RestartRecovery.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak terminals] in terminals?.resumeClaudeTabs() }
        #if DEBUG
        // For testing restarts: BENCH_QUIT_AFTER=<seconds> quits the normal
        // way, as an update does, without asking.
        // For testing tab closing: BENCH_CLOSE_TAB_AFTER=<seconds> closes
        // the selected project's current tab, as its close button does.
        if let seconds = ProcessInfo.processInfo.environment["BENCH_CLOSE_TAB_AFTER"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak store] in
                guard let store, let project = store.projects.first(where: { $0.id == store.selectedProjectID }),
                      let tabID = project.selectedTabID else { return }
                store.closeTab(tabID, in: project.id)
            }
        }
        if let seconds = ProcessInfo.processInfo.environment["BENCH_QUIT_AFTER"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                AppDelegate.skipsQuitConfirmation = true
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    /// `bench notify`: a banner on this Mac, a push to paired phones, or
    /// both. The project the command ran in gives the title and where a
    /// tap goes. Asking for the phone outright skips the per-project
    /// "notify my phone" switch, since this is an explicit request.
    static func notify(_ request: NotifyRequest, store: AppStore, terminals: TerminalManager, companion: Companion) -> (ok: Bool, message: String) {
        let project = request.tabID.flatMap { tabID in store.projects.first { $0.tabs.contains { $0.id == tabID } } }
        let title = request.title ?? project?.name ?? "Workbench"
        let wantsMac = request.target != .phone
        let wantsPhone = request.target != .mac
        let phones = companion.isEnabled ? companion.push.devices : []
        if request.target == .phone, phones.isEmpty {
            return (false, companion.isEnabled
                    ? "No iPhone is paired with Workbench, so there's nowhere to send it."
                    : "The iPhone companion is off in Workbench's settings, so there's nowhere to send it.")
        }
        var done: [String] = []
        if wantsMac {
            terminals.notifier.notifyMessage(title: title, body: request.message, tabID: request.tabID, projectID: project?.id)
            done.append("shown on this Mac")
        }
        if wantsPhone, !phones.isEmpty {
            companion.push.notify(title: title, body: request.message, projectID: project?.id, sessionID: request.tabID, kind: .messages)
            done.append("sent to " + phones.map(\.name).formatted(.list(type: .and)))
        }
        var message = "Notification " + done.formatted(.list(type: .and)) + "."
        if wantsPhone, phones.isEmpty, request.target == .both {
            message += " No iPhone is paired with Workbench, so nothing went there."
        }
        return (true, message)
    }

    /// Lets go of what closed tabs and removed projects had, from
    /// whichever window is open.
    private var tidying: Tidying {
        Tidying(store: store, terminals: terminals, monitors: monitors, files: files, previews: previews, pullRequests: pullRequests)
    }

    /// Everything the window's views read from the environment.
    private var shared: SharedEnvironment {
        SharedEnvironment(store: store, terminals: terminals, monitors: monitors, files: files, icons: icons, ports: ports,
                          reviewComments: reviewComments, previews: previews, pullRequests: pullRequests,
                          deployments: deployments, cleaner: cleaner, remoteMacs: remoteMacs, updater: updater,
                          whatsNew: whatsNew, shortcuts: shortcuts, claudeActions: claudeActions, companion: companion,
                          feedbackAgent: feedbackAgent, offlineQueue: offlineQueue, automations: automations)
    }

    var body: some Scene {
        Window("Workbench", id: MainWindow.id) {
            ContentView()
                .showsPicturesOverWindow()
                .showsToasts(inWindow: nil)
                .modifier(shared)
                .onAppear {
                    // A link that asks for a new window gets a tab beside its own.
                    previews.openInNewTab = { [store] url, tabID in
                        guard let projectID = store.projectID(ofTab: tabID) else { return }
                        store.openBrowserTab(url, in: projectID, after: tabID)
                    }
                    // Kept chats are outside this hierarchy, and are given
                    // the same things by hand.
                    KeptChats.shared.environment = shared
                }
                // A merged PR is the cue to clean up its agent's worktree.
                .onChange(of: pullRequests.info) { cleaner.sweep() }
                .modifier(tidying)
                .windowMinimumSize(fitting: store)
        }
        .defaultSize(width: 1440, height: 900)
        // No toolbar: the columns draw the top band themselves (WindowChrome).
        .windowStyle(.hiddenTitleBar)
        .commands {
            BenchCommands(store: store, terminals: terminals, macs: remoteMacs, previews: previews, pullRequests: pullRequests)
            UpdateCommands(updater: updater)
        }

        // A project in a window of its own (see ProjectWindows). Not
        // brought back at the next launch: every project starts in the
        // main window, where the sidebar can find it.
        WindowGroup("Project", id: ProjectWindows.id, for: UUID.self) { $projectID in
            if let projectID {
                ProjectWindowView(projectID: projectID)
                    .showsPicturesOverWindow()
                    .showsToasts(inWindow: projectID)
                    // Here too: the main window can be closed while these stay.
                    .modifier(tidying)
                    .modifier(shared)
            }
        }
        .defaultSize(width: 1100, height: 800)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .commands { SaveAndCloseCommands(store: store, terminals: terminals) }

        Window("What's New", id: "whats-new") {
            WhatsNewView()
                .tint(Theme.accent)
                .environment(whatsNew)
        }
        .defaultSize(width: 560, height: 680)
        .windowResizability(.contentMinSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("Send Feedback", id: "feedback") {
            FeedbackView()
                .tint(Theme.accent)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("Keyboard Shortcuts", id: "keyboard-shortcuts") {
            KeyboardShortcutsView()
        }
        .windowResizability(.contentMinSize)
        .defaultPosition(.center)
        Window("Acknowledgements", id: "acknowledgements") {
            AcknowledgementsView()
        }
        .windowResizability(.contentMinSize)
        .defaultPosition(.center)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var terminals: TerminalManager?
    static weak var store: AppStore?
    static weak var icons: ProjectIcons?
    private var menuBarItem: MenuBarItem?
    /// A `MenuBarActivity`, on macOS 27.3 and later. Untyped so it can be
    /// stored on older systems too.
    private var menuBarActivity: AnyObject?
    /// Set once you've already agreed to a restart, so quitting doesn't ask again.
    static var skipsQuitConfirmation = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIconManager.shared.applyAtLaunch()
        HangWatchdog.shared.start()
        Dictation.shared.start()
        syncMenuBarItem()
        // The setting can change from Settings or from an imported settings
        // file, so the icon follows the preference itself.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncMenuBarItem() }
        }
    }

    /// Shows or hides the menu bar icon to match its setting.
    @MainActor
    private func syncMenuBarItem() {
        let wanted = MenuBarItem.isShown
        if wanted, menuBarItem == nil, let store = Self.store, let terminals = Self.terminals {
            menuBarItem = MenuBarItem(store: store, terminals: terminals)
        } else if !wanted, let item = menuBarItem {
            item.remove()
            menuBarItem = nil
        }
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *) {
            let wanted = MenuBarActivity.isShown
            if wanted, menuBarActivity == nil, let store = Self.store, let terminals = Self.terminals {
                menuBarActivity = MenuBarActivity(store: store, terminals: terminals, icons: Self.icons)
            } else if !wanted, let activity = menuBarActivity as? MenuBarActivity {
                activity.remove()
                menuBarActivity = nil
            }
        }
        #endif
    }

    /// Closing the window leaves Workbench running, as Mac apps do. Its
    /// terminals belong to TerminalManager, not the window, so they keep
    /// going; the Dock icon (or the menu bar icon, if it's on) brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock icon. With nothing on screen SwiftUI reopens the
    /// main window by itself, but a smaller window left open (What's New,
    /// Send Feedback) or a project's own counts as something on screen, and
    /// then the click did nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !sender.isHidden, MainWindow.open != nil,
              MainWindow.needsReopening(MainWindow.window, hasVisibleWindows: hasVisibleWindows) else { return true }
        MainWindow.bringForward()
        return false
    }

    /// The Dock icon's menu lists the app's windows by itself, except the
    /// ones SwiftUI keeps out of that list: the main window and the small
    /// ones. Without them here, a minimized one had no name to pick.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for window in DockMenu.unlisted(sender.windows) {
            let item = NSMenuItem(title: DockMenu.title(of: window), action: #selector(showWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = window
            menu.addItem(item)
        }
        return menu
    }

    @objc private func showWindow(_ item: NSMenuItem) {
        guard let window = item.representedObject as? NSWindow else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Unsaved edits in file tabs are asked about however the quit
        // came, an update's relaunch included: they'd be gone for good.
        let drafts = FileDrafts.shared
        guard drafts.confirmLosing(drafts.edited) else { return .terminateCancel }
        let remoteDrafts = RemoteFileDrafts.shared
        guard remoteDrafts.confirmLosing(remoteDrafts.edited, quitting: true) else { return .terminateCancel }
        guard !Self.skipsQuitConfirmation, let terminals = Self.terminals else { return .terminateNow }
        let kept = terminals.tabsKeptThroughQuit()
        guard terminals.quitInterruptsWork(keeping: kept) else { return .terminateNow }
        let alert = BenchAlert()
        alert.messageText = "Quit Workbench?"
        alert.informativeText = Self.interruptionText(terminals.busyTabNames(skipping: kept), action: "Quitting")
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    /// Quits and ends kept Claude tabs too, for when Keep Working is on but
    /// you want everything stopped. Asks first if that interrupts work.
    static func quitCompletely() {
        SessionKeeper.endsSessionsAtQuit = true
        NSApp.terminate(nil)
        // Still running, so the quit was cancelled.
        SessionKeeper.endsSessionsAtQuit = false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.store?.flushSave()
        if let terminals = Self.terminals { RestartRecovery.shared.recordQuit(terminals: terminals) }
        // Keep Working was turned off while some tabs were kept.
        SessionKeeper.endForQuit()
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *) { (menuBarActivity as? MenuBarActivity)?.endForQuit() }
        #endif
    }

    /// What a quit or restart would stop, by name, and what happens after.
    static func interruptionText(_ busy: (claude: [String], programs: [String]), action: String) -> String {
        var parts: [String] = []
        if !busy.claude.isEmpty {
            parts.append(busy.claude.count == 1
                ? "An agent is busy in \(list(busy.claude)). \(action) stops it there, and when Workbench opens again that tab offers to continue where it left off."
                : "Agents are busy in \(list(busy.claude)). \(action) stops them there, and when Workbench opens again those tabs offer to continue where they left off.")
        }
        if !busy.programs.isEmpty {
            parts.append("A program is running in \(list(busy.programs)), and \(action.lowercased()) stops it.")
        }
        parts.append("Your conversations, drafts, and queued messages are kept.")
        return parts.joined(separator: "\n\n")
    }

    private static func list(_ names: [String]) -> String {
        let shown = names.count > 4 ? Array(names.prefix(3)) + ["\(names.count - 3) more"] : names
        guard shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
    }
}

/// Save and Close Tab. On the project windows' scene and not with the rest
/// of the menus: a `WindowGroup` brings its own Close (⌘W) and Close All
/// for this part of the File menu, and they win over a replacement made on
/// any other scene, taking ⌘S and Close Tab away.
private struct SaveAndCloseCommands: Commands {
    let store: AppStore
    let terminals: TerminalManager

    private var actions: AppActions { AppActions(store: store, terminals: terminals) }

    var body: some Commands {
        CommandGroup(replacing: .saveItem) {
            // Never turned off: the menu bar only looks again when it's
            // opened, so ⌘S after typing would find Save still off and do
            // nothing. With nothing to save, it does nothing.
            Button("Save") { actions.saveFile() }
                .keyboardShortcut("s")
            Button("Close Tab") { actions.closeTab() }
                .keyboardShortcut("w")
        }
    }
}

struct BenchCommands: Commands {
    let store: AppStore
    let terminals: TerminalManager
    let macs: RemoteMacs
    let previews: PreviewPages
    let pullRequests: PullRequests
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(SidebarLayout.key) private var sidebarLayout = SidebarLayout.standard
    @AppStorage(SessionKeeper.enabledKey) private var keepsWorking = false
    @AppStorage(LiveActivitySetting.key) private var showsLiveActivity = false
    /// True while a chat is on screen. Otherwise the text size items stay
    /// off, so the terminal gets ⌘+, ⌘− and ⌘0 for its own font.
    @FocusedValue(\.showsChat) private var showsChat

    private var actions: AppActions { AppActions(store: store, terminals: terminals) }

    var body: some Commands {
        // The menu bar panel has no scene of its own to open windows from.
        let _ = MainWindow.open = { [openWindow] in openWindow(id: "main") }
        let _ = ProjectWindows.open = { [openWindow] id in openWindow(id: ProjectWindows.id, value: id) }
        let _ = ProjectWindows.dismiss = { [dismissWindow] id in dismissWindow(id: ProjectWindows.id, value: id) }
        // Settings is a page in the main window rather than its own window.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: "main")
                actions.openSettings()
                NSApp.activate()
            }
            .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            // The New Tab page; from there, ⌘T again starts Claude.
            Button("New Tab") { actions.newTab() }
                .keyboardShortcut("t")
            Button("New \(Agents.standard.name) Tab") { actions.newTab(.agent) }
            Button("New Shell Tab") { actions.newTab(.shell) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("New Browser Tab") { actions.newBrowserTab() }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(!actions.canOpenBrowserTab)
            // The address field of the browser tab on screen, or a new one.
            Button("Open Location…") { actions.openLocation(in: previews) }
                .keyboardShortcut("l")
                .disabled(!actions.canOpenBrowserTab)
            Button("Split Right") { actions.split(.sideBySide) }
                .keyboardShortcut("d")
                .disabled(!actions.canSplit)
            Button("Split Down") { actions.split(.stacked) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!actions.canSplit)
            Button("New Agent on a Branch…") { store.startNewAgent() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!store.hasProjectOnScreen || actions.frontIsServer)
            Button("Brain Dump…") { actions.startSendTasks() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Linear Tickets") { actions.openLinear() }
                .disabled(!actions.canOpenLinear)
            Button("GitHub Issues and Pull Requests") { actions.openGitHub() }
                .disabled(!actions.canOpenGitHub)
            Divider()
            // One item whose name follows the window in front.
            Button(actions.projectWindowTitle) { actions.toggleProjectWindow() }
                .keyboardShortcut("n", modifiers: [.command, .control])
                .disabled(!actions.canToggleProjectWindow)
            Button("Add Project…") { ProjectPicker.present(store: store) }
                .keyboardShortcut("o")
            Button {
                actions.openInEditor()
            } label: {
                EditorMenuTitle()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!actions.canOpenInEditor)
        }
        // With Keep Working on, a plain quit leaves Claude tabs running.
        CommandGroup(after: .appTermination) {
            if keepsWorking {
                Button("Quit Workbench Completely") { AppDelegate.quitCompletely() }
            }
        }
        CommandGroup(before: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: "keyboard-shortcuts") }
                .keyboardShortcut("/")
            Button("Send Feedback…") { openWindow(id: "feedback") }
            Button("Welcome to Workbench") { store.showsWelcome = true }
        }
        CommandGroup(after: .sidebar) {
            Button("Go to Project or Action…") {
                guard !store.showsWelcome else { return }
                store.toggleCommandBar()
            }
            .keyboardShortcut("k")
            Divider()
            Picker("Project List", selection: $sidebarLayout) {
                Text("Standard").tag(SidebarLayout.standard)
                    .keyboardShortcut("1", modifiers: [.command, .option])
                Text("Compact").tag(SidebarLayout.compact)
                    .keyboardShortcut("2", modifiers: [.command, .option])
            }
            .pickerStyle(.inline)
            Picker("Group Projects", selection: Binding(get: { store.grouping }, set: { store.grouping = $0 })) {
                ForEach(SidebarGrouping.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if LiveActivitySetting.isAvailable {
                Toggle("Live Activity in Menu Bar", isOn: $showsLiveActivity)
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
            Divider()
            Button(store.showsChanges(in: store.frontWindowID) ? "Hide Changes" : "Show Changes") { store.toggleChanges() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Button(actions.pullRequestTitle(in: pullRequests, macs: macs)) { actions.openPullRequest(in: pullRequests, macs: macs) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(actions.pullRequestURL(in: pullRequests, macs: macs) == nil)
            Button {
                actions.toggleChat(macs: macs)
            } label: {
                ChatMenuTitle(actions: actions, macs: macs)
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(!actions.canToggleChat(macs: macs))
            // Works from the terminal too, where it turns the chat on to
            // take the cursor.
            Button("Focus Message Box") { actions.focusComposer(macs: macs) }
                .keyboardShortcut("i")
                .disabled(!actions.canFocusComposer(macs: macs))
            // Works with a message typed, where Escape belongs to the
            // message box.
            Button("Stop Agent") { actions.stopClaude() }
                .keyboardShortcut(".")
                .disabled(!actions.canStopClaude)
            Button("Copy Page Address") { actions.copyPreviewURL(from: previews) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!actions.canCopyPreviewURL)
            Divider()
            SizeCommands(showsChat: showsChat == true, store: store, terminals: terminals, previews: previews)
            Divider()
            Button("Next Tab") { store.cycleTab(by: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { store.cycleTab(by: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            PaneCommands(store: store, terminals: terminals, previews: previews)
            Button("Unsplit") { actions.unsplit() }
                .disabled(!actions.isSplit)
            Divider()
            Button("Overview") { actions.showOverview(from: .menu) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Automations") { actions.showAutomations() }
            Button("Usage and Costs") { actions.showUsage() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Next Session Needing You") { actions.jumpToNextNeedingYou() }
                .keyboardShortcut("j")
            Button("Past Sessions") { actions.showPastSessions() }
                .keyboardShortcut("y")
                .disabled(store.frontProject == nil)
            // Always nine items: SwiftUI doesn't add menu items to Commands
            // when the list grows later, so ones built from the sidebar's
            // rows went missing if it was empty at launch.
            ForEach(0..<9, id: \.self) { index in
                Button {
                    SidebarShortcuts.select(at: index, store: store, macs: macs)
                } label: {
                    SidebarRowTitle(store: store, macs: macs, index: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
    }
}

/// "Show as Chat" or "Show Terminal", for the current tab. Its own view so
/// it follows the tab; menu items in Commands don't update otherwise.
extension FocusedValues {
    /// Set by the chat view while it's on screen.
    @Entry var showsChat: Bool?
}

/// Bigger, smaller, and actual size: for the page in the browser tab
/// you're on, or else for the chat's text. A view of its own so the menu
/// follows the tab and the size as they change. Always the same three
/// items, since menus built in Commands don't swap items later.
private struct SizeCommands: View {
    let showsChat: Bool
    let store: AppStore
    let terminals: TerminalManager
    let previews: PreviewPages
    private var typography: ChatTypography { .shared }

    var body: some View {
        let page = AppActions(store: store, terminals: terminals).browserTab?.id
        Button(page != nil ? "Zoom In" : "Make Text Bigger") {
            if let page { previews.zoom(page, by: 1) } else { typography.zoomIn() }
        }
        .keyboardShortcut("=")
        .disabled(page.map { !previews.canZoom($0, by: 1) } ?? (!showsChat || !typography.canZoomIn))
        Button(page != nil ? "Zoom Out" : "Make Text Smaller") {
            if let page { previews.zoom(page, by: -1) } else { typography.zoomOut() }
        }
        .keyboardShortcut("-")
        .disabled(page.map { !previews.canZoom($0, by: -1) } ?? (!showsChat || !typography.canZoomOut))
        Button("Actual Size") {
            if let page { previews.resetZoom(page) } else { typography.resetSize() }
        }
        .keyboardShortcut("0")
        .disabled(page.map { previews.zoom(of: $0) == 1 } ?? (!showsChat || typography.isDefaultSize))
    }
}

/// Back and Forward for the browser tab you're on, and Switch Pane for a
/// split. ⌘] is Forward, as in any browser, except in a split, where it
/// has always switched panes. A view of its own so the menu follows the tab.
private struct PaneCommands: View {
    let store: AppStore
    let terminals: TerminalManager
    let previews: PreviewPages

    var body: some View {
        let actions = AppActions(store: store, terminals: terminals)
        let tab = actions.browserTab?.id
        Button("Back") { tab.flatMap(previews.existing)?.goBack() }
            .keyboardShortcut("[")
            .disabled(tab == nil)
        Button("Forward") { tab.flatMap(previews.existing)?.goForward() }
            .keyboardShortcut(actions.isSplit ? nil : KeyboardShortcut("]"))
            .disabled(tab == nil)
        Button("Switch Pane") { actions.switchPane() }
            .keyboardShortcut(actions.isSplit ? KeyboardShortcut("]") : nil)
            .disabled(!actions.isSplit)
    }
}

private struct ChatMenuTitle: View {
    let actions: AppActions
    let macs: RemoteMacs

    var body: some View {
        Text(actions.showsChat(macs: macs) ? "Show Terminal" : "Show as Chat")
    }
}

/// "Open in Visual Studio Code", or whichever editor Settings has. A view
/// of its own so the name follows the setting.
private struct EditorMenuTitle: View {
    @AppStorage(Editors.chosenKey) private var chosen = ""

    var body: some View {
        let _ = chosen
        Text(Editors.menuTitle)
    }
}

/// The name of the Nth numbered sidebar row, for its ⌘N menu item. A view
/// of its own so the name follows the sidebar; the menu around it doesn't.
private struct SidebarRowTitle: View {
    let store: AppStore
    let macs: RemoteMacs
    let index: Int

    var body: some View {
        let titles = SidebarShortcuts.Titles.shared(store: store, macs: macs).titles
        Text(titles.indices.contains(index) ? titles[index] : "Project \(index + 1)")
    }
}

extension EnvironmentValues {
    /// Whether the tab this view is in has the keys: false for the other
    /// side of a split, so its chat box doesn't take the cursor.
    @Entry var tabHasKeys = true
}

/// What every view in the main window is given: the app's stores, its
/// tint, and how links open. In one place because it's applied twice, to
/// the window and to each kept chat (see `KeptChats`), which is a
/// hierarchy of its own. Add a store here and both have it.
struct SharedEnvironment: ViewModifier {
    let store: AppStore
    let terminals: TerminalManager
    let monitors: RepoMonitors
    let files: FileListMonitors
    let icons: ProjectIcons
    let ports: PortScanner
    let reviewComments: ReviewComments
    let previews: PreviewPages
    let pullRequests: PullRequests
    let deployments: Deployments
    let cleaner: WorktreeCleaner
    let remoteMacs: RemoteMacs
    let updater: Updater
    let whatsNew: WhatsNew
    let shortcuts: TabShortcuts
    let claudeActions: ClaudeActions
    let companion: Companion
    let feedbackAgent: FeedbackAgent
    let offlineQueue: OfflineQueue
    let automations: Automations

    func body(content: Content) -> some View {
        content
            .tint(Theme.accent)
            .environment(store)
            .environment(terminals)
            .environment(monitors)
            .environment(files)
            .environment(icons)
            .environment(ports)
            .environment(reviewComments)
            .environment(previews)
            .environment(pullRequests)
            .environment(deployments)
            .environment(cleaner)
            .environment(remoteMacs)
            .environment(updater)
            .environment(whatsNew)
            .environment(shortcuts)
            .environment(claudeActions)
            .environment(companion)
            .environment(feedbackAgent)
            .environment(offlineQueue)
            .environment(automations)
            .environment(\.companionPalette, .mac)
            // Text that doesn't name a font, and the labels of SwiftUI's
            // own controls, in the interface font rather than the system's.
            .font(.ui(size: 13))
            // Claude's published pages and web links open the way you chose.
            .environment(\.openURL, OpenURLAction { url in
                ArtifactLinks.open(url)
                return .handled
            })
            .followsMotionSetting()
    }
}

/// Ends the shells and agents of closed tabs, and stops watching removed
/// projects. On the main window and each project's own, since either
/// kind can be the only one open. Doing it twice costs nothing: the
/// second finds nothing left.
private struct Tidying: ViewModifier {
    let store: AppStore
    let terminals: TerminalManager
    let monitors: RepoMonitors
    let files: FileListMonitors
    let previews: PreviewPages
    let pullRequests: PullRequests

    func body(content: Content) -> some View {
        content
            .onChange(of: store.projects.map(\.id)) { _, ids in
                monitors.prune(keeping: Set(ids))
                files.prune(keeping: Set(ids))
                pullRequests.forget(keeping: Set(ids))
            }
            .onChange(of: store.allTabIDs) { _, ids in
                terminals.prune(keeping: ids)
                previews.prune(keeping: ids)
            }
    }
}
