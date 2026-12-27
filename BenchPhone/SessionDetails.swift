import BenchKit
import SwiftUI

/// Everything about a session that isn't the conversation, pushed from
/// the header's ⋯ button.
struct SessionDetailsRoute: Hashable {
    let projectID: UUID
    let sessionID: UUID
}

/// A session's details: what it is and how full its context is, the ways
/// into its changes, files and pages, its other tabs, and what you can
/// start or close from here.
struct SessionDetailsView: View {
    let projectID: UUID
    let sessionID: UUID
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isSplitLayout) private var isSplit
    /// On an iPad with the inspector, Changes, Files and Artifacts live there.
    @Environment(\.inspector) private var inspector
    @State private var confirming: QuickCommand?
    @State private var pendingAgentAction: AgentAction?
    @State private var showsArtifacts = false

    private var project: CompanionProject? { client.snapshot?.projects.first { $0.id == projectID } }
    private var session: CompanionSession? { project?.sessions.first { $0.id == sessionID } }
    private var artifacts: [ArtifactLink]? { client.artifacts[projectID] }

    var body: some View {
        ScrollView {
            if let project, let session {
                VStack(alignment: .leading, spacing: 22) {
                    hero(project, session)
                    tiles(project)
                    if project.sessions.count > 1 { tabs(project) }
                    commands(session)
                    places(project)
                    actions(project)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .background(PhoneTheme.canvas)
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        // The tab was closed, here or on the Mac: nothing left to show.
        .onChange(of: session == nil) { _, gone in
            if gone { dismiss() }
        }
        .confirmationDialog(confirming?.confirmation?.title ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible) {
            if let command = confirming, let confirmation = command.confirmation {
                Button(confirmation.button, role: .destructive) { run(command) }
            }
        } message: {
            Text(confirming?.confirmation?.message ?? "")
        }
        .agentActionConfirmation($pendingAgentAction)
        .sheet(isPresented: $showsArtifacts) {
            ArtifactsSheet(projectID: projectID, links: artifacts)
                .presentationDetents([.medium, .large])
        }
        .task(id: "\(projectID)-\(client.status == .connected)") {
            while !Task.isCancelled {
                client.loadArtifacts(projectID: projectID)
                try? await Task.sleep(for: .seconds(showsArtifacts ? 5 : 20))
            }
        }
    }

    // MARK: Pieces

    private func hero(_ project: CompanionProject, _ session: CompanionSession) -> some View {
        HStack(spacing: 14) {
            CompanionProjectIcon(project: project, icon: client.icons[project.parentID ?? project.id], size: 56, outlined: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.isWorktree ? (project.branch ?? project.name) : project.name)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                HStack(spacing: 6) {
                    Text(PhoneTheme.label(for: session.activity))
                        .foregroundStyle(PhoneTheme.palette.ink(for: session.activity))
                    if let place = place(project) {
                        Text("·").foregroundStyle(PhoneTheme.inkMuted)
                        Text(place)
                            .font(.footnote.monospaced())
                            .foregroundStyle(PhoneTheme.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.subheadline.weight(.medium))
            }
            Spacer(minLength: 8)
            if let tokens = session.contextTokens, let window = session.contextWindow {
                VStack(spacing: 5) {
                    ContextRing(tokens: tokens, window: window, size: 30)
                    Text("\(shortTokens(tokens)) of \(shortTokens(window))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// A worktree's name is its branch, so it says which project it's in.
    private func place(_ project: CompanionProject) -> String? {
        project.isWorktree ? project.repoName : project.branch
    }

    @ViewBuilder
    private func tiles(_ project: CompanionProject) -> some View {
        let showsOwn = inspector == nil && !client.isShowingSaved
        let hasAny = (showsOwn && ((project.isGit != false && client.canShowChanges) || client.canBrowseFiles || client.canListArtifacts)) || project.pullRequest != nil
        if hasAny {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                if showsOwn, project.isGit != false, client.canShowChanges {
                    NavigationLink(value: ChangesRoute(projectID: projectID)) {
                        DetailTile(symbol: "plus.forwardslash.minus", title: "Changes") { changeCounts(project) }
                    }
                }
                if let pr = project.pullRequest {
                    Link(destination: pr.url) {
                        DetailTile(symbol: "arrow.triangle.pull", title: "Pull request #\(pr.number)") {
                            Text(describe(pr)).foregroundStyle(checksColor(pr))
                        }
                    }
                }
                if showsOwn, client.canBrowseFiles {
                    NavigationLink(value: FilesRoute(projectID: projectID)) {
                        DetailTile(symbol: "folder", title: "Files") { Text("Browse the project") }
                    }
                }
                if showsOwn, client.canListArtifacts {
                    Button { showsArtifacts = true } label: {
                        DetailTile(symbol: "doc.richtext", title: "Artifacts") {
                            let count = artifacts?.count ?? 0
                            Text(count == 0 ? "None yet" : count == 1 ? "1 page" : "\(count) pages")
                        }
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func changeCounts(_ project: CompanionProject) -> some View {
        let added = project.uncommittedAdditions ?? 0, removed = project.uncommittedDeletions ?? 0
        if added == 0, removed == 0 {
            Text("Nothing uncommitted")
        } else {
            HStack(spacing: 6) {
                if added > 0 { Text("+\(added)").foregroundStyle(PhoneTheme.added) }
                if removed > 0 { Text("−\(removed)").foregroundStyle(PhoneTheme.error) }
            }
            .font(.footnote.monospaced().weight(.medium))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(added) added, \(removed) removed")
        }
    }

    private func describe(_ pr: CompanionPullRequest) -> String {
        switch pr.state {
        case .merged: return "Merged"
        case .closed: return "Closed"
        case .draft: return "Draft"
        case .open:
            switch pr.checks {
            case .failing: return pr.failingNames.isEmpty ? "Checks failing" : "\(pr.failingNames.count) failing"
            case .passing, .pending: return pr.totalCount > 0 ? "\(pr.passedCount) of \(pr.totalCount) checks" : "Open"
            case .none: return "Open"
            }
        }
    }

    private func checksColor(_ pr: CompanionPullRequest) -> Color {
        guard pr.state == .open else { return PhoneTheme.inkMuted }
        switch pr.checks {
        case .failing: return PhoneTheme.error
        case .passing: return PhoneTheme.added
        case .pending: return PhoneTheme.palette.ink(for: .waiting)
        case .none: return PhoneTheme.inkMuted
        }
    }

    /// The project's other tabs. The home list only has rows for busy
    /// ones, so this is the way to an idle one.
    private func tabs(_ project: CompanionProject) -> some View {
        DetailCard(title: "Tabs") {
            ForEach(Array(project.sessions.tabs.enumerated()), id: \.element.id) { index, tab in
                if index > 0 { DetailRule() }
                Button {
                    guard tab.id != sessionID else { return dismiss() }
                    navigator.switchTab(projectID: projectID, sessionID: tab.id, isSplit: isSplit)
                } label: {
                    DetailRow(title: tab.name, detail: tab.detail ?? PhoneTheme.label(for: tab.activity)) {
                        SessionBadge(activity: tab.activity, backdrop: .clear)
                            .frame(width: 26)
                    } trailing: {
                        if tab.id == sessionID {
                            Image(benchSymbol: "checkmark")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PhoneTheme.accent)
                        }
                    }
                }
                .accessibilityAddTraits(tab.id == sessionID ? .isSelected : [])
            }
        }
    }

    /// Compact, Clear and the agent's other one-tap commands.
    @ViewBuilder
    private func commands(_ session: CompanionSession) -> some View {
        let commands = session.agentCatalog.quickCommands
        if !commands.isEmpty, !client.isShowingSaved {
            DetailCard(title: session.canRunCommand ? session.agentTitle : "\(session.agentTitle) (once it finishes)") {
                ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                    if index > 0 { DetailRule() }
                    Button {
                        if command.confirmation != nil { confirming = command } else { run(command) }
                    } label: {
                        DetailRow(symbol: command.symbol, title: command.title)
                    }
                    .disabled(!session.canRunCommand)
                    .opacity(session.canRunCommand ? 1 : 0.5)
                }
            }
        }
    }

    private func places(_ project: CompanionProject) -> some View {
        let shortcuts = client.canRunShortcuts && !client.isShowingSaved ? (project.shortcuts ?? []) : []
        return DetailCard {
            if let ticket = project.ticket {
                Link(destination: ticket.url) {
                    DetailRow(symbol: "ticket", title: "Ticket", value: ticket.identifier, chevron: "arrow.up.right")
                }
                DetailRule()
            }
            NavigationLink(value: PastSessionsRoute(projectID: projectID)) {
                DetailRow(symbol: "clock.arrow.circlepath", title: "Past sessions", chevron: "chevron.right")
            }
            ForEach(client.canPreview ? (project.servers ?? []) : []) { server in
                DetailRule()
                NavigationLink(value: PreviewRoute(projectID: projectID, port: server.port, from: "details")) {
                    DetailRow(symbol: "safari", title: "Preview", value: "localhost:\(String(server.port))", chevron: "chevron.right")
                }
            }
            ForEach(shortcuts) { shortcut in
                DetailRule()
                Button {
                    if shortcut.isRunning {
                        client.stopShortcut(projectID: projectID, shortcutID: shortcut.id)
                    } else {
                        client.runShortcut(projectID: projectID, shortcutID: shortcut.id)
                    }
                } label: {
                    DetailRow(symbol: shortcut.isRunning ? "stop.fill" : shortcut.symbol,
                              title: shortcut.isRunning ? "Stop \(shortcut.name)" : shortcut.name,
                              value: shortcut.isRunning ? (shortcut.ports.isEmpty ? "Running" : "Port " + shortcut.ports.map { String($0) }.joined(separator: ", ")) : "On your Mac",
                              tint: shortcut.isRunning ? PhoneTheme.error : nil)
                }
            }
        }
    }

    @ViewBuilder
    private func actions(_ project: CompanionProject) -> some View {
        if !client.isShowingSaved {
            DetailCard {
                if let agents = client.snapshot?.agents, !agents.isEmpty {
                    ForEach(agents) { agent in
                        Button { client.newClaudeTab(projectID: projectID, prompt: nil, agent: agent.id) } label: {
                            DetailRow(symbol: agent.symbol, title: "New \(agent.name) tab")
                        }
                        DetailRule()
                    }
                } else {
                    Button { client.newClaudeTab(projectID: projectID, prompt: nil) } label: {
                        DetailRow(symbol: "plus.square", title: "New agent tab")
                    }
                    DetailRule()
                }
                if client.canStartBranchAgents {
                    NavigationLink(value: NewAgentRoute(projectID: projectID)) {
                        DetailRow(symbol: "arrow.triangle.branch", title: "New agent on a branch", chevron: "chevron.right")
                    }
                }
                if client.canManageAgents {
                    DetailRule()
                    Button {
                        if let session { pendingAgentAction = .closeSession(projectID: projectID, session: session) }
                    } label: {
                        DetailRow(symbol: "xmark.square", title: "Close tab", tint: PhoneTheme.error)
                    }
                    if project.isWorktree, project.isExternalWorktree != true {
                        if project.cleanup != nil {
                            DetailRule()
                            Button { pendingAgentAction = .cleanUp(project) } label: {
                                DetailRow(symbol: "checkmark.circle", title: "Clean up")
                            }
                        }
                        DetailRule()
                        Button { pendingAgentAction = .discard(project) } label: {
                            DetailRow(symbol: "trash", title: "Discard agent", tint: PhoneTheme.error)
                        }
                    }
                }
            }
        }
    }

    private func run(_ command: QuickCommand) {
        client.reply(sessionID: sessionID, text: command.command, attachments: [])
        // Back to the conversation, where the command's answer shows up.
        dismiss()
    }
}

// MARK: - Parts

/// A way in, as a square: a symbol, a name, and a line about it.
private struct DetailTile<Detail: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(benchSymbol: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(PhoneTheme.ink)
                .frame(height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.callout, design: .rounded, weight: .semibold))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                detail
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A group of rows on one rounded card, with a quiet name over it.
private struct DetailCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .padding(.leading, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .buttonStyle(.plain)
                .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

private struct DetailRule: View {
    var body: some View {
        Rectangle().fill(PhoneTheme.hairline).frame(height: 1).padding(.leading, 52)
    }
}

/// One row on a card: a mark, a name, and a word or a chevron at the end.
private struct DetailRow<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String?
    var value: String?
    var tint: Color?
    var chevron: String?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(tint ?? PhoneTheme.ink)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .lineLimit(1)
            }
            trailing
            if let chevron {
                Image(benchSymbol: chevron)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

private extension DetailRow where Leading == DetailSymbol, Trailing == EmptyView {
    init(symbol: String, title: String, value: String? = nil, tint: Color? = nil, chevron: String? = nil) {
        self.init(title: title, value: value, tint: tint, chevron: chevron) {
            DetailSymbol(name: symbol, tint: tint)
        } trailing: {
            EmptyView()
        }
    }
}

private struct DetailSymbol: View {
    let name: String
    var tint: Color?

    var body: some View {
        Image(benchSymbol: name)
            .font(.body.weight(.medium))
            .foregroundStyle(tint ?? PhoneTheme.ink)
            .frame(width: 26)
            .accessibilityHidden(true)
    }
}
