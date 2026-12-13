import BenchKit
import SwiftUI

// MARK: - Navigation title and toolbar
//
// Everything the session screen puts in the navigation bar is here: the
// title in the middle and the ⋯ menu at the trailing edge. To put the
// screen under a tab strip or a different bar, change `SessionChrome`
// alone (or leave it off and use `SessionTitle` and `SessionMenu` where
// they're wanted). Nothing else in the session screen touches the bar.

struct SessionChrome: ViewModifier {
    let mac: MacState
    let session: CompanionSession
    let project: CompanionProject

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { SessionTitle(session: session, project: project) }
                ToolbarItem(placement: .topBarTrailing) { SessionMenu(mac: mac, session: session, project: project) }
            }
    }
}

/// The title: the session, what it's doing, and where it's working (the
/// Mac it runs on when that's another one, the project, the branch, the
/// ticket and the pull request).
struct SessionTitle: View {
    let session: CompanionSession
    let project: CompanionProject
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(spacing: 1) {
            Text(session.title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(1)
            HStack(spacing: 5) {
                StateDot(activity: session.activity, size: 7)
                if let status {
                    Text(status)
                        .foregroundStyle(palette.ink(for: session.activity))
                        .layoutPriority(1)
                }
                if session.permissionMode == PermissionMode.bypass.rawValue {
                    // Bypass is the one mode worth a warning up here, where
                    // it shows whatever has taken the message box's place.
                    Image(systemName: PermissionMode.bypass.symbol)
                        .foregroundStyle(DK.error)
                        .accessibilityLabel("Bypass permissions is on")
                }
                Text(place)
                    .foregroundStyle(palette.inkMuted)
                    .truncationMode(.middle)
            }
            .font(.caption)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// A word for what it's doing. What it's doing in full is in the
    /// message box, where there's room for it.
    private var status: String? {
        switch session.activity {
        case .working: "Working"
        case .remoteWorking: "Working" + (session.remoteHost.map { " on \($0)" } ?? "")
        case .waiting: "Needs you"
        case .attention: "Needs attention"
        case .done: "Done"
        case .idle: nil
        }
    }

    /// Where the session is working: the project, its branch, and for an
    /// agent started from a ticket or with a pull request open, those.
    private var place: String {
        var parts = [project.isWorktree ? project.repoName : project.name]
        if session.activity != .remoteWorking, let host = session.remoteHost { parts.insert("on \(host)", at: 0) }
        if let branch = project.branch { parts.append(branch) }
        if let ticket = project.ticket { parts.append(ticket.identifier) }
        if let pr = project.pullRequest { parts.append("#\(pr.number)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Menu

/// The ⋯ menu: the agent's quick commands, the project's changes, files
/// and past sessions, a new tab, and closing this one.
struct SessionMenu: View {
    let mac: MacState
    let session: CompanionSession
    let project: CompanionProject
    @Environment(Router.self) private var router
    @State private var confirming: QuickCommand?
    @State private var pendingAction: AgentAction?
    /// A new tab was asked for: show it when the Mac says it's open.
    @State private var awaitsNewTab = false

    var body: some View {
        Menu {
            if !session.agentCatalog.quickCommands.isEmpty {
                Section(session.canRunCommand ? session.agentTitle : "\(session.agentTitle) (once it finishes)") {
                    QuickCommandButtons(session: session, confirming: $confirming, run: run)
                }
            }
            if session.activity == .working {
                Button(role: .destructive) {
                    mac.perform(.interrupt(sessionID: session.id))
                    Haptics.tap()
                } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
            }
            Section(branchLine ?? "") {
                if project.isGit != false {
                    Button { router.open(.changes(mac: mac.id, project: project.id)) } label: {
                        Label("Changes", systemImage: "plus.forwardslash.minus")
                    }
                }
                Button { router.open(.files(mac: mac.id, project: project.id)) } label: { Label("Files", systemImage: "folder") }
                Button { router.open(.pastSessions(mac: mac.id, project: project.id)) } label: {
                    Label("Past Sessions", systemImage: "clock.arrow.circlepath")
                }
                if mac.features.contains(CompanionFeature.artifacts), session.agentCatalog.has(.artifacts) {
                    Button { router.open(.artifacts(mac: mac.id, project: project.id)) } label: {
                        Label("Artifacts", systemImage: "doc.richtext")
                        if let count = mac.artifacts[project.id]?.count, count > 0 { Text(count == 1 ? "1 page" : "\(count) pages") }
                    }
                }
                if let ticket = project.ticket {
                    Link(destination: ticket.url) {
                        Label("Open \(ticket.identifier) in Linear", systemImage: "ticket")
                    }
                }
            }
            if let shortcuts = project.shortcuts, !shortcuts.isEmpty, mac.features.contains(CompanionFeature.shortcuts) {
                Section("Shortcuts on Your Mac") {
                    ForEach(shortcuts) { shortcut in
                        if shortcut.isRunning {
                            Button(role: .destructive) {
                                mac.perform(.stopShortcut(projectID: project.id, shortcutID: shortcut.id))
                            } label: {
                                Label("Stop \(shortcut.name)", systemImage: "stop.fill")
                                Text(shortcut.ports.isEmpty ? "Running" : "Running on port " + shortcut.ports.map { String($0) }.joined(separator: ", "))
                            }
                        } else {
                            Button(shortcut.name, systemImage: shortcut.symbol) {
                                mac.perform(.runShortcut(projectID: project.id, shortcutID: shortcut.id))
                            }
                        }
                    }
                }
            }
            Section {
                Button("New Claude Tab", systemImage: "plus.square") {
                    awaitsNewTab = true
                    mac.perform(.newClaudeTab(projectID: project.id, prompt: nil))
                }
                Button { router.open(.project(mac: mac.id, id: project.id)) } label: {
                    Label(project.name, systemImage: "square.grid.2x2")
                }
            }
            if mac.features.contains(CompanionFeature.agentLifecycle) {
                Section {
                    Button("Close Tab", systemImage: "xmark.square", role: .destructive) {
                        pendingAction = .closeSession(projectID: project.id, session: session)
                    }
                    if project.isWorktree, project.isExternalWorktree != true {
                        if project.cleanup != nil {
                            Button("Clean Up", systemImage: "checkmark.circle") { pendingAction = .cleanUp(project) }
                        }
                        Button("Discard Agent", systemImage: "trash", role: .destructive) { pendingAction = .discard(project) }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Session actions")
        .quickCommandConfirmation($confirming, run: run)
        .agentActionConfirmation($pendingAction, mac: mac)
        .onAppear {
            if mac.features.contains(CompanionFeature.artifacts), mac.artifacts[project.id] == nil {
                mac.ask(.artifacts(projectID: project.id))
            }
        }
        // The tab opened here: show it.
        .onChange(of: mac.started?.session) { _, started in
            guard awaitsNewTab, let started, mac.started?.project == project.id else { return }
            awaitsNewTab = false
            let route = Route.session(mac: mac.id, id: started)
            if router.currentPath.last != route { router.open(route) }
        }
    }

    /// "main · #127", over the menu's git section.
    private var branchLine: String? {
        var parts: [String] = []
        if let branch = project.branch { parts.append(branch) }
        if let pr = project.pullRequest { parts.append("#\(pr.number)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Types a quick command into the agent, like compacting.
    private func run(_ command: QuickCommand) {
        mac.perform(.reply(sessionID: session.id, text: command.command), chat: session.id, text: command.command)
        Haptics.tap()
    }
}

// MARK: - Closing and removing

/// Closing an agent's tab, or cleaning up or discarding an agent, on the
/// Mac. Each asks first with the same warnings the Mac uses.
enum AgentAction: Identifiable, Hashable {
    case closeSession(projectID: UUID, session: CompanionSession)
    case cleanUp(CompanionProject)
    case discard(CompanionProject)

    var id: String {
        switch self {
        case .closeSession(_, let session): "close-\(session.id)"
        case .cleanUp(let project): "clean-\(project.id)"
        case .discard(let project): "discard-\(project.id)"
        }
    }

    var title: String {
        switch self {
        case .closeSession(_, let session): "Close this \(session.agentTitle) tab?"
        case .cleanUp(let project): "Clean up \(project.branch ?? project.name)?"
        case .discard(let project): "Discard \(project.branch ?? project.name)?"
        }
    }

    var button: String {
        switch self {
        case .closeSession: "Close Tab"
        case .cleanUp: "Clean Up"
        case .discard: "Discard"
        }
    }

    var message: String {
        switch self {
        case .closeSession(_, let session):
            return session.activity == .idle
                ? "You can resume it later from Past Sessions."
                : "\(session.agentTitle) is still running in it. Closing the tab ends that session; you can resume it later from Past Sessions."
        case .cleanUp(let project):
            return "Its pull request is merged. The folder is removed from your Mac and its local branch is deleted." + Self.risk(project.cleanup)
        case .discard(let project):
            return "The agent's worktree folder is removed from your Mac and its local branch is deleted. Anything already pushed stays on GitHub." + Self.risk(project.cleanup)
        }
    }

    private static func risk(_ cleanup: CompanionCleanup?) -> String {
        switch cleanup {
        case .ready?: ""
        case .uncommitted?: " It has uncommitted changes, which will be lost."
        case .unpushed?: " It has commits that were never pushed, so they'll only be recoverable from git's reflog."
        case .unknown?: " Workbench couldn't check it for uncommitted changes or unpushed commits."
        case nil: " Any uncommitted changes will be lost."
        }
    }

    /// Discarding work is worth a Face ID check when actions are guarded.
    var needsUnlock: Bool {
        if case .closeSession = self { false } else { true }
    }

    /// What's sent to the Mac.
    var command: ClientMessage {
        switch self {
        case .closeSession(let projectID, let session): .closeSession(projectID: projectID, sessionID: session.id)
        case .cleanUp(let project): .removeAgent(projectID: project.id, discard: false)
        case .discard(let project): .removeAgent(projectID: project.id, discard: true)
        }
    }
}

extension View {
    /// Asks before running `action`, then runs it, and shows the Mac's
    /// answer if it couldn't.
    func agentActionConfirmation(_ action: Binding<AgentAction?>, mac: MacState) -> some View {
        modifier(AgentActionConfirmation(action: action, mac: mac))
    }
}

private struct AgentActionConfirmation: ViewModifier {
    @Binding var action: AgentAction?
    let mac: MacState
    @Environment(AppLock.self) private var lock
    /// The command sent last, while the Mac might still refuse it.
    @State private var sent: String?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(action?.title ?? "", isPresented: Binding(
                get: { action != nil },
                set: { if !$0 { action = nil } }
            ), titleVisibility: .visible, presenting: action) { pending in
                Button(pending.button, role: .destructive) { run(pending) }
            } message: { pending in
                Text(pending.message)
            }
            .onChange(of: sent.flatMap { mac.deliveries[$0]?.state }) { _, state in
                switch state {
                case .refused(let reason)?, .stale(let reason)?:
                    sent = nil
                    failure = reason
                case .applied?:
                    sent = nil
                default:
                    break
                }
            }
            .alert("Couldn't do that on your Mac", isPresented: Binding(
                get: { failure != nil },
                set: { if !$0 { failure = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func run(_ pending: AgentAction) {
        Task {
            if pending.needsUnlock, !(await lock.confirm(pending.button)) { return }
            sent = mac.perform(.message(pending.command))
            Haptics.tap()
        }
    }
}
