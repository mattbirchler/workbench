import AppKit
import BenchKit
import SwiftUI

/// What the menu bar and the ⌘K command bar both do, kept in one place so
/// the two can't drift apart.
@MainActor
struct AppActions {
    let store: AppStore
    let terminals: TerminalManager

    func newTab(_ kind: TabKind) {
        // A project on another Mac: its view starts the tab there.
        if store.frontRemote != nil {
            store.pendingRemoteAction = kind == .shell ? .shell : .claudeTab
            return
        }
        guard let id = store.frontProjectID else { return }
        store.addTab(kind, to: id)
    }

    /// A project on this Mac is on screen, to show the GitHub page of.
    var canOpenGitHub: Bool { store.frontRemote == nil && store.frontProjectID != nil }

    /// Linear is connected, and there's a project here to hold its tab.
    var canOpenLinear: Bool { LinearAccount.shared.isConnected && store.linearHomeID != nil }

    /// Shows Linear's tickets in a tab of the project on screen, or the
    /// first project when none is.
    func openLinear() {
        guard let id = store.linearHomeID else { return }
        store.openLinear(in: id)
    }

    /// Shows the open issues and pull requests of the project on screen.
    func openGitHub() {
        guard store.frontRemote == nil, let id = store.frontProjectID else { return }
        store.openGitHub(in: id)
    }

    /// ⌘T and the + button: the New Tab page, where every kind of tab is
    /// a click away. From that page it starts Claude, so ⌘T twice is
    /// still a new Claude tab. Another Mac's project has no such page,
    /// and starts Claude there as before.
    func newTab() {
        guard store.frontRemote == nil, let project = store.frontProject else {
            newTab(.agent)
            return
        }
        if store.showsStartPage(project) {
            store.addTab(.agent, to: project.id)
        } else {
            store.openStartPage(project.id)
        }
    }

    /// Closes the current tab, or the window when it has no tab to close.
    /// Asks first if something (like Claude) is still running in the tab.
    func closeTab() {
        // Holding ⌘W a moment too long closes one tab, not a row of them.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        guard let window = NSApp.mainWindow else { return }
        // What's New, Send Feedback and the like have no tabs. The ones in
        // the window behind aren't what you're looking at.
        let isMain = window.identifier?.rawValue == MainWindow.id
        guard isMain || store.frontWindowID.map({ ProjectWindows.window(for: $0) === window }) == true else {
            window.performClose(nil)
            return
        }
        // What's in front closes first: Settings, the Overview or Usage, then the
        // New Tab page. The tab underneath isn't the one you're looking at.
        // In a project's own window there are no pages, only its tabs.
        if store.frontWindowID == nil {
            if store.settingsSection != nil {
                store.settingsSection = nil
                return
            }
            if store.showsOverview {
                store.showsOverview = false
                return
            }
            if store.showsAutomations {
                store.showsAutomations = false
                return
            }
            if store.showsUsage {
                store.showsUsage = false
                return
            }
        }
        guard store.frontRemote == nil else { return }
        guard let project = store.frontProject else {
            window.performClose(nil)
            return
        }
        if store.showsStartPage(project), !project.tabs.isEmpty {
            store.closeStartPage(project.id)
            return
        }
        guard let tab = project.selectedTab, !store.showsStartPage(project) else {
            // With no tab left to close, ⌘W closes the window, as it would
            // any window. A project's own goes back to the sidebar.
            window.performClose(nil)
            return
        }
        guard FileDrafts.shared.confirmLosing([project.fileURL(of: tab)].compactMap { $0 }) else { return }
        guard terminals.confirmClose(tab) else { return }
        store.closeTab(tab.id, in: project.id)
    }

    /// The file in the current tab, if it's a file tab in front.
    private var currentFile: URL? {
        guard !store.frontShowsPage, store.frontRemote == nil,
              let project = store.frontProject, !store.showsStartPage(project),
              let tab = project.selectedTab else { return nil }
        return project.fileURL(of: tab)
    }

    /// The file tab in front in a project on another Mac, if that's
    /// what's showing.
    private var currentRemoteFile: RemoteFileDrafts.File? {
        guard !store.frontShowsPage, let remote = store.frontRemote, let macs = RemoteFileDrafts.shared.macs,
              case .file(let path) = macs.openTabs[RemoteMacs.key(host: remote.host, projectID: remote.projectID)]
        else { return nil }
        return .init(host: remote.host, projectID: remote.projectID, path: path)
    }

    /// Saves the edits in the current file tab, if there are any.
    func saveFile() {
        if let currentRemoteFile {
            RemoteFileDrafts.shared.save(currentRemoteFile)
            return
        }
        guard let currentFile else { return }
        FileDrafts.shared.saveOrExplain(currentFile)
    }

    /// The Claude tab ⌥⌘T flips: the current one, when it's on screen and
    /// can show a chat. Nil behind a page (Overview, Settings), the start
    /// page, or a project on another Mac, so a tab never changes out of sight.
    private var chatToggleTab: (project: Project, tab: TabRecord)? {
        guard store.frontRemote == nil, !store.frontShowsPage, let project = store.frontProject,
              !store.showsStartPage(project), let tab = project.selectedTab, canShowChat(tab) else { return nil }
        return (project, tab)
    }

    /// The session on another Mac that ⌥⌘T flips: the one on screen, when
    /// that Mac can show its terminal.
    private func remoteToggle(macs: RemoteMacs?) -> (host: String, session: UUID)? {
        guard let macs, let host = store.frontRemote?.host, macs.client(for: host)?.canShowTerminals == true,
              case .remote(let session) = composerTarget(macs: macs) else { return nil }
        return (host, session)
    }

    /// Flips the current Claude tab between its terminal and the chat.
    func toggleChat(macs: RemoteMacs? = nil) {
        // From the keyboard, so it changes at once: no fade to wait out.
        var instant = Transaction()
        instant.disablesAnimations = true
        if let macs, let (host, session) = remoteToggle(macs: macs) {
            withTransaction(instant) {
                macs.setShowsTerminal(!macs.showsTerminal(session, on: host), sessionID: session)
            }
            return
        }
        guard let (project, tab) = chatToggleTab else { return }
        withTransaction(instant) {
            store.setShowsChat(tab.showsChat != true, tab: tab.id, in: project.id)
        }
    }

    var canToggleChat: Bool { canToggleChat(macs: nil) }

    func canToggleChat(macs: RemoteMacs?) -> Bool { chatToggleTab != nil || remoteToggle(macs: macs) != nil }

    /// Whether the tab ⌥⌘T flips is a chat now.
    func showsChat(macs: RemoteMacs) -> Bool {
        if let (host, session) = remoteToggle(macs: macs) { return !macs.showsTerminal(session, on: host) }
        return store.frontProject?.selectedTab?.showsChat == true
    }

    /// Where ⌘I puts the cursor: a Claude tab of the project on screen, or
    /// a chat on another Mac.
    private enum ComposerTarget {
        case local(project: Project, tab: TabRecord)
        case remote(session: UUID)
    }

    /// True with a Workbench server's project in front. A server has no
    /// worktrees yet, so New Agent on a Branch isn't offered for one.
    var frontIsServer: Bool {
        guard let remote = store.frontRemote else { return false }
        return RemoteFileDrafts.shared.macs?.client(for: remote.host)?.isHeadless == true
    }

    /// The chat ⌘I goes to. Nil when none is on screen: a page (Overview,
    /// Settings), the start page, or a tab that isn't Claude's.
    private func composerTarget(macs: RemoteMacs) -> ComposerTarget? {
        guard !store.frontShowsPage else { return nil }
        if let remote = store.frontRemote {
            // The tab the remote project shows: the one last opened, or
            // its first session when none has been picked yet.
            let sessions = macs.client(for: remote.host)?.snapshot?.projects.first { $0.id == remote.projectID }?.sessions ?? []
            switch macs.openTabs[RemoteMacs.key(host: remote.host, projectID: remote.projectID)] {
            case .session(let id): return sessions.contains { $0.id == id } ? .remote(session: id) : nil
            case nil: return sessions.first.map { .remote(session: $0.id) }
            default: return nil
            }
        }
        guard let project = store.frontProject, !store.showsStartPage(project),
              let tab = project.selectedTab else { return nil }
        if canShowChat(tab) { return .local(project: project, tab: tab) }
        // From the other pane of a split (a shell, a browser page), it
        // goes to the chat beside it.
        if let partnerID = project.partner(of: tab.id), let partner = project.tabs.first(where: { $0.id == partnerID }),
           partner.showsChat == true, canShowChat(partner) {
            return .local(project: project, tab: partner)
        }
        return nil
    }

    /// Whether a tab can be shown as a chat: Claude's, running on this Mac.
    private func canShowChat(_ tab: TabRecord) -> Bool {
        tab.kind == .agent && terminals.existingSession(tab.id)?.remoteHost == nil
    }

    /// Puts the cursor in the message box of the chat on screen. A tab
    /// showing its terminal turns to the chat first, which takes the
    /// cursor by itself. A chat already on screen is asked for it with
    /// `.focusComposer`, since its cursor may have gone elsewhere, like
    /// the sidebar. A chat in the other pane of a split becomes the
    /// current tab, and takes the cursor as the keys arrive.
    func focusComposer(macs: RemoteMacs) {
        switch composerTarget(macs: macs) {
        case .remote(let session):
            if let host = store.frontRemote?.host, macs.showsTerminal(session, on: host) {
                toggleChat(macs: macs)
                return
            }
            NotificationCenter.default.post(name: .focusComposer, object: nil, userInfo: [ComposerFocus.tabsKey: [session]])
        case .local(let project, let tab):
            if project.selectedTab?.id != tab.id {
                store.selectTab(tab.id, in: project.id)
            } else if tab.showsChat != true {
                toggleChat()
                return
            }
            NotificationCenter.default.post(name: .focusComposer, object: nil, userInfo: [ComposerFocus.tabsKey: [tab.id]])
        case nil:
            break
        }
    }

    func canFocusComposer(macs: RemoteMacs) -> Bool { composerTarget(macs: macs) != nil }

    /// The Claude tab on screen that's working: the current tab, or the
    /// other half of its split.
    private var workingClaudeTab: UUID? {
        guard store.frontRemote == nil, !store.frontShowsPage, let project = store.frontProject,
              let tab = project.selectedTab else { return nil }
        return [tab.id, project.partner(of: tab.id)].compactMap { $0 }.first { id in
            terminals.existingSession(id).map { $0.isAgent && $0.claudeState == .working } ?? false
        }
    }

    /// Stops Claude in the tab on screen, the way Escape does in its terminal.
    func stopClaude() {
        guard let tab = workingClaudeTab else { return }
        _ = terminals.interrupt(tabID: tab)
    }

    var canStopClaude: Bool { workingClaudeTab != nil }

    /// The browser tab you're looking at: the current tab, which is the
    /// focused side when it's split.
    var browserTab: TabRecord? {
        guard store.frontRemote == nil, !store.frontShowsPage, let project = store.frontProject,
              !store.showsStartPage(project), let tab = project.selectedTab, tab.kind == .preview else { return nil }
        return tab
    }

    /// A browser tab on screen: the current tab, or the other half of
    /// its split.
    private var browserTabOnScreen: TabRecord? {
        if let tab = browserTab { return tab }
        guard store.frontRemote == nil, !store.frontShowsPage, let project = store.frontProject,
              !store.showsStartPage(project), let tab = project.selectedTab,
              let partner = project.partner(of: tab.id) else { return nil }
        return project.tabs.first { $0.id == partner && $0.kind == .preview }
    }

    /// Browser tabs are for projects on this Mac.
    var canOpenBrowserTab: Bool { store.frontRemote == nil && store.frontProjectID != nil }

    /// An empty browser tab, with the cursor in its address field.
    func newBrowserTab() {
        guard canOpenBrowserTab, let id = store.frontProjectID else { return }
        store.openBrowserTab(in: id)
    }

    /// Puts the cursor in the address field of the browser tab on screen.
    /// With none on screen, opens a new one.
    func openLocation(in previews: PreviewPages) {
        guard let tab = browserTabOnScreen, let project = store.frontProject else {
            newBrowserTab()
            return
        }
        if project.selectedTab?.id != tab.id { store.selectTab(tab.id, in: project.id) }
        previews.focusAddress(of: tab.id)
    }

    var canCopyPreviewURL: Bool { browserTab != nil }

    /// Copies the address of the page on screen, where it is now rather
    /// than where the tab started.
    func copyPreviewURL(from previews: PreviewPages) {
        guard let tab = browserTab, let url = previews.currentURL(for: tab.id) ?? tab.pageURL ?? tab.previewURL else { return }
        Toasts.shared.copy(url.absoluteString, saying: "Address copied", symbol: "link")
    }

    /// The pull request for the project on screen, here or on another Mac.
    func pullRequestURL(in pullRequests: PullRequests, macs: RemoteMacs) -> URL? {
        if let remote = store.frontRemote {
            return macs.client(for: remote.host)?.snapshot?.projects.first { $0.id == remote.projectID }?.pullRequest?.url
        }
        return store.frontProjectID.flatMap { pullRequests.info[$0]?.url }
    }

    /// The menu and ⌘K title, with the number like the right-click menu's.
    func pullRequestTitle(in pullRequests: PullRequests, macs: RemoteMacs) -> String {
        let number: Int?
        if let remote = store.frontRemote {
            number = macs.client(for: remote.host)?.snapshot?.projects.first { $0.id == remote.projectID }?.pullRequest?.number
        } else {
            number = store.frontProjectID.flatMap { pullRequests.info[$0]?.number }
        }
        return number.map { "Open Pull Request #\($0)" } ?? "Open Pull Request"
    }

    /// Opens the project's pull request in the browser, like the sidebar's
    /// Open Pull Request.
    func openPullRequest(in pullRequests: PullRequests, macs: RemoteMacs) {
        guard let url = pullRequestURL(in: pullRequests, macs: macs) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Opens a new shell beside the current tab.
    func split(_ axis: TabSplit.Axis) {
        guard canSplit, let project = store.frontProject, let tab = project.selectedTab else { return }
        store.splitTab(tab.id, in: project.id, axis: axis)
    }

    var canSplit: Bool { store.frontRemote == nil && !store.frontShowsPage && store.canSplitSelectedTab }

    /// The current tab's split, if it has one and it's on screen.
    private var currentSplit: (project: Project, tab: TabRecord)? {
        guard store.frontRemote == nil, !store.frontShowsPage, let project = store.frontProject,
              !store.showsStartPage(project), let tab = project.selectedTab, project.split(of: tab.id) != nil else { return nil }
        return (project, tab)
    }

    var isSplit: Bool { currentSplit != nil }

    func unsplit() {
        guard let current = currentSplit else { return }
        store.unsplit(current.tab.id, in: current.project.id)
    }

    func switchPane() {
        guard isSplit else { return }
        store.switchPane()
    }

    /// The folder of the project or worktree on screen, for opening it in
    /// your editor. Projects on another Mac have none here.
    private var folderOnScreen: URL? {
        guard store.frontRemote == nil, !store.frontShowsPage else { return nil }
        return store.frontProject?.url
    }

    var canOpenInEditor: Bool { folderOnScreen != nil }

    /// Opens the project or worktree on screen in the editor picked in
    /// Settings > General.
    func openInEditor() {
        guard let folderOnScreen else { return }
        Editors.open(folderOnScreen)
    }

    /// The project File > Open in New Window moves: the one in front, when
    /// it's a project on this Mac showing in the main window.
    private var projectForNewWindow: Project? {
        guard store.frontWindowID == nil, !store.showsPage, store.selectedRemote == nil else { return nil }
        return store.selectedProject
    }

    var canToggleProjectWindow: Bool { store.frontWindowID != nil || projectForNewWindow != nil }

    var projectWindowTitle: String {
        store.frontWindowID != nil ? "Move Project Back to Main Window" : "Open Project in New Window"
    }

    /// Moves the project in front into a window of its own, or from its
    /// own window back into the main one.
    func toggleProjectWindow() {
        if let window = store.frontWindowID {
            store.moveToMainWindow(window)
        } else if let project = projectForNewWindow {
            store.openInWindow(project.id)
        }
    }

    func openSettings() {
        store.settingsSection = store.settingsSection ?? .general
    }

    /// With another Mac's project on screen, the tasks go to that Mac.
    func startSendTasks() { store.startSendTasks(remoteHost: store.frontRemote?.host) }

    func showOverview(from source: AppStore.OverviewSource) { store.showOverview(from: source) }

    func showUsage() { store.showsUsage = true }

    func showAutomations() { store.showsAutomations = true }

    func showPastSessions() {
        if let window = store.frontWindowID {
            store.setShowsHistory(true, in: window)
            return
        }
        store.showsOverview = false
        store.showsUsage = false
        store.showsAutomations = false
        store.showsHistory = true
    }

    /// Goes to the next Claude session that's waiting for you, then ones that
    /// finished or rang while you were away. Repeating it walks the queue.
    func jumpToNextNeedingYou() {
        let queue = OverviewView.items(store: store, terminals: terminals)
            .filter { [.waiting, .attention, .done].contains($0.activity) }  // already waiting-first
        guard !queue.isEmpty else {
            NSSound.beep()
            return
        }
        let current = store.frontShowsPage ? nil : store.frontProject?.selectedTab?.id
        let next = queue.firstIndex { $0.tab.id == current }.map { queue[($0 + 1) % queue.count] } ?? queue[0]
        store.go(to: next.project.id)
        store.selectTab(next.tab.id, in: next.project.id)
    }

    /// The actions the command bar lists, in menu order. Ones the menu
    /// would disable right now (nothing selected) are left out.
    func commandBarActions(pullRequests: PullRequests, macs: RemoteMacs) -> [CommandBarAction] {
        let hasProject = store.hasProjectOnScreen
        var actions: [CommandBarAction] = []
        if hasProject {
            actions.append(CommandBarAction(id: "new-tab", title: "New Tab", symbol: "plus.square",
                                            shortcut: "⌘T", keywords: ["page", "start", "recent"]) { newTab() })
            actions.append(CommandBarAction(id: "new-claude-tab", title: "New \(Agents.standard.name) Tab", symbol: "sparkle",
                                            keywords: ["session", "start"]) { newTab(.agent) })
            if canFocusComposer(macs: macs) {
                actions.append(CommandBarAction(id: "focus-message-box", title: "Focus Message Box", symbol: "square.and.pencil",
                                                shortcut: "⌘I", keywords: ["chat", "type", "compose", "cursor"]) { focusComposer(macs: macs) })
            }
            actions.append(CommandBarAction(id: "new-shell-tab", title: "New Shell Tab", symbol: "terminal",
                                            shortcut: "⇧⌘T", keywords: ["terminal"]) { newTab(.shell) })
            if canOpenBrowserTab {
                actions.append(CommandBarAction(id: "new-browser-tab", title: "New Browser Tab", symbol: "globe",
                                                shortcut: "⌃⌘T", keywords: ["web", "page", "site", "address", "url", "search"]) { newBrowserTab() })
            }
            if canSplit {
                actions.append(CommandBarAction(id: "split-right", title: "Split Right", symbol: "rectangle.split.2x1",
                                                shortcut: "⌘D", keywords: ["pane", "side by side", "shell"]) { split(.sideBySide) })
                actions.append(CommandBarAction(id: "split-down", title: "Split Down", symbol: "rectangle.split.1x2",
                                                shortcut: "⇧⌘D", keywords: ["pane", "stacked", "below", "shell"]) { split(.stacked) })
            }
            if isSplit {
                actions.append(CommandBarAction(id: "unsplit", title: "Unsplit", symbol: "rectangle",
                                                keywords: ["pane", "split", "join"]) { unsplit() })
            }
            if !frontIsServer {
                actions.append(CommandBarAction(id: "new-agent", title: "New Agent on a Branch…", symbol: "arrow.triangle.branch",
                                                shortcut: "⇧⌘N", keywords: ["worktree", "branch"]) { store.startNewAgent() })
            }
            if let url = pullRequestURL(in: pullRequests, macs: macs) {
                actions.append(CommandBarAction(id: "open-pull-request", title: pullRequestTitle(in: pullRequests, macs: macs), symbol: "arrow.triangle.pull",
                                                shortcut: "⇧⌘G", keywords: ["pr", "github", "browser", "review"]) { NSWorkspace.shared.open(url) })
            }
            if canOpenInEditor {
                actions.append(CommandBarAction(id: "open-in-editor", title: Editors.menuTitle, symbol: "chevron.left.forwardslash.chevron.right",
                                                shortcut: "⇧⌘E", keywords: ["editor", "code", "ide", "worktree", "folder"]) { openInEditor() })
            }
        }
        if canToggleProjectWindow {
            actions.append(CommandBarAction(id: "project-window", title: projectWindowTitle, symbol: "macwindow.on.rectangle",
                                            shortcut: "⌃⌘N", keywords: ["window", "pop out", "detach", "separate", "side by side"]) { toggleProjectWindow() })
        }
        actions.append(CommandBarAction(id: "send-tasks", title: "Brain Dump…",
                                        symbol: "brain", shortcut: "⌥⌘N",
                                        keywords: ["send tasks", "agents", "worktree", "split", "several projects"]) { startSendTasks() })
        actions.append(CommandBarAction(id: "pick-up-tickets", title: "Linear Tickets",
                                        symbol: "ticket",
                                        keywords: ["linear", "tickets", "issues", "agents", "assigned", "backlog"]) { openLinear() })
        if canOpenGitHub {
            actions.append(CommandBarAction(id: "github", title: "GitHub Issues and Pull Requests", symbol: "arrow.triangle.pull",
                                            keywords: ["github", "issues", "pull requests", "prs", "review", "agents", "gh"]) { openGitHub() })
        }
        actions.append(CommandBarAction(id: "add-project", title: "Add Project…", symbol: "folder.badge.plus",
                                        shortcut: "⌘O", keywords: ["open", "folder"]) { ProjectPicker.present(store: store) })
        actions.append(CommandBarAction(id: "overview", title: "Overview", symbol: "square.grid.2x2",
                                        keywords: ["sessions", "dashboard"]) { showOverview(from: .commandBar) })
        actions.append(CommandBarAction(id: "automations", title: "Automations", symbol: "clock",
                                        keywords: ["schedule", "recurring", "cron", "every"]) { showAutomations() })
        if LiveActivitySetting.isAvailable {
            let isOn = LiveActivitySetting.isOn
            actions.append(CommandBarAction(id: "live-activity", title: isOn ? "Hide Live Activity" : "Show Live Activity",
                                            symbol: "menubar.rectangle", shortcut: "⌥⌘L",
                                            keywords: ["menu bar", "dynamic island", "sessions", "dashboard"]) { LiveActivitySetting.isOn = !isOn })
        }
        actions.append(CommandBarAction(id: "next-needing-you", title: "Next Session Needing You", symbol: "bell",
                                        shortcut: "⌘J", keywords: ["waiting", "attention"]) { jumpToNextNeedingYou() })
        if store.frontProjectID != nil {
            actions.append(CommandBarAction(id: "past-sessions", title: "Past Sessions", symbol: "clock.arrow.circlepath",
                                            shortcut: "⌘Y", keywords: ["history", "resume"]) { showPastSessions() })
        }
        actions.append(CommandBarAction(id: "changes", title: store.showsChanges(in: store.frontWindowID) ? "Hide Changes" : "Show Changes",
                                        symbol: "sidebar.right", shortcut: "⌥⌘0", keywords: ["diff", "panel"]) { store.toggleChanges() })
        actions.append(CommandBarAction(id: "usage", title: "Usage and Costs", symbol: "chart.bar",
                                        shortcut: "⇧⌘U", keywords: ["tokens", "spend"]) { showUsage() })
        actions.append(CommandBarAction(id: "settings", title: "Settings…", symbol: "gearshape",
                                        shortcut: "⌘,", keywords: ["preferences"]) { openSettings() })
        return actions
    }
}

extension Notification.Name {
    /// ⌘I: asks the message boxes of the named tabs for the cursor.
    /// Posted rather than called, because the chats live in views of
    /// their own (kept ones outside the pane hierarchy), which the menu
    /// can't reach.
    static let focusComposer = Notification.Name("BenchFocusComposer")
}

/// The user info key naming the tabs whose message box should take the
/// cursor: an array of tab IDs.
enum ComposerFocus {
    static let tabsKey = "tabs"
}

/// One action row in the command bar.
struct CommandBarAction: Identifiable {
    var id: String
    var title: String
    var symbol: String
    var shortcut: String?
    /// Other words it should match on, besides its title.
    var keywords: [String] = []
    var run: @MainActor () -> Void
}
