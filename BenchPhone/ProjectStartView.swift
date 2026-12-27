import BenchKit
import SwiftUI

/// The Mac's New Tab page: the project itself, a big way to start an
/// agent (with an optional first message), the other ways in as tiles,
/// and the last few conversations to pick back up.
struct ProjectStartView: View {
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator
    @Environment(\.isSplitLayout) private var isSplitLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: CompanionProject
    @State private var prompt = ""
    @State private var starting = false
    @State private var appeared = false
    @FocusState private var typing: Bool

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    starter.padding(.top, 28)
                    tiles.padding(.top, 12)
                    if let recents = client.pastSessions[project.id], !recents.isEmpty {
                        recentList(Array(recents.prefix(4))).padding(.top, 36)
                    }
                }
                // On an iPad it stays a comfortable column instead of stretching.
                .frame(maxWidth: 460)
                .padding(.horizontal, 20)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background {
            ZStack {
                PhoneTheme.canvas
                GeometryReader { proxy in
                    RadialGradient(colors: [PhoneTheme.accent.opacity(0.13), PhoneTheme.accent.opacity(0)],
                                   center: UnitPoint(x: 0.5, y: 0.3), startRadius: 0,
                                   endRadius: max(proxy.size.width, proxy.size.height) * 0.42)
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) { appeared = true }
            if client.status == .connected { client.loadPastSessions(projectID: project.id) }
        }
        .onChange(of: client.status) { _, status in
            if status == .connected { client.loadPastSessions(projectID: project.id) }
        }
        // The new tab takes this page's place once the Mac reports it. If
        // it never does, let them try again.
        .task(id: starting) {
            guard starting else { return }
            try? await Task.sleep(for: .seconds(12))
            starting = false
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            CompanionProjectIcon(project: project, icon: client.icons[project.parentID ?? project.id], size: 72, outlined: false)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                .accessibilityHidden(true)
            Text(project.isWorktree ? (project.branch ?? project.name) : project.name)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(PhoneTheme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.7)
            if let place {
                HStack(spacing: 4) {
                    Image(benchSymbol: "arrow.triangle.branch").font(.caption2.weight(.semibold))
                    Text(place).lineLimit(1).truncationMode(.middle)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(PhoneTheme.inkMuted)
            }
        }
    }

    /// The branch, or for a worktree (named for its branch) the repo.
    private var place: String? {
        project.isWorktree ? project.repoName : project.branch
    }

    /// An optional first message, and the button that starts the tab.
    private var starter: some View {
        VStack(spacing: 10) {
            TextField("What should it work on? (optional)", text: $prompt, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .font(.body)
                .foregroundStyle(PhoneTheme.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous)
                    .strokeBorder(typing ? PhoneTheme.accent.opacity(0.6) : PhoneTheme.hairline))
                .animation(.easeOut(duration: 0.15), value: typing)
            Button(action: start) {
                HStack(spacing: 8) {
                    if starting {
                        ProgressView()
                        Text("Starting Agent")
                    } else {
                        Image(benchSymbol: hasPrompt ? "arrow.up" : (defaultAgent?.symbol ?? "sparkle"))
                        Text(hasPrompt ? "Start with This Message" : defaultAgent.map { "Start \($0.name)" } ?? "Start Agent")
                    }
                }
                .contentTransition(.opacity)
            }
            .buttonStyle(.phonePrimary)
            .disabled(starting)
            .animation(.snappy(duration: 0.2), value: hasPrompt)
            .animation(.snappy(duration: 0.2), value: starting)
            .sensoryFeedback(.impact(weight: .medium), trigger: starting) { _, new in new }
        }
    }

    private var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The agent the big button starts, as the Mac's page names it. Nil
    /// from Macs that don't say.
    private var defaultAgent: CompanionAgentOption? { client.snapshot?.agents?.first }

    /// The other agents installed on the Mac, each a tile of its own.
    private var otherAgents: [CompanionAgentOption] { Array((client.snapshot?.agents ?? []).dropFirst()) }

    private func start() { start(agent: nil) }

    private func start(agent: AgentID?) {
        guard !starting else { return }
        typing = false
        starting = true
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        client.newClaudeTab(projectID: project.id, prompt: text.isEmpty ? nil : text, agent: agent)
    }

    /// The other ways in, two to a row so they line up whatever their
    /// labels say: as the Mac's New Tab page has them.
    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            // Like the Mac's page: your default agent is the big button,
            // and any other you have installed comes first here. A first
            // message goes to whichever you pick.
            ForEach(otherAgents) { agent in
                Button { start(agent: agent.id) } label: {
                    Tile(symbol: agent.symbol, title: agent.name)
                }
                .disabled(starting)
                .accessibilityLabel(hasPrompt ? "Start \(agent.name) with This Message" : "Start \(agent.name)")
            }
            if project.isGit != false, client.canStartBranchAgents {
                NavigationLink(value: NewAgentRoute(projectID: project.parentID ?? project.id)) {
                    Tile(symbol: "arrow.triangle.branch", title: "Agent on a Branch")
                }
            }
            NavigationLink(value: PastSessionsRoute(projectID: project.id)) {
                Tile(symbol: "clock.arrow.circlepath", title: "Past Sessions")
            }
            if project.isGit != false, client.canShowChanges {
                NavigationLink(value: ChangesRoute(projectID: project.id)) {
                    Tile(symbol: "plus.forwardslash.minus", title: "Changes", trailing: changeCounts)
                }
            }
            if client.canBrowseFiles {
                NavigationLink(value: FilesRoute(projectID: project.id)) {
                    Tile(symbol: "folder", title: "Files")
                }
            }
            if client.canPreview {
                ForEach(project.servers ?? []) { server in
                    NavigationLink(value: PreviewRoute(projectID: project.id, port: server.port, from: "project")) {
                        Tile(symbol: "safari", title: "Preview", trailing: ":\(String(server.port))")
                    }
                }
            }
            if client.canRunShortcuts {
                ForEach(project.shortcuts ?? []) { shortcut in
                    Button {
                        if shortcut.isRunning {
                            client.stopShortcut(projectID: project.id, shortcutID: shortcut.id)
                        } else {
                            client.runShortcut(projectID: project.id, shortcutID: shortcut.id)
                        }
                    } label: {
                        Tile(symbol: shortcut.isRunning ? "stop.fill" : shortcut.symbol, title: shortcut.name,
                             tint: shortcut.isRunning ? PhoneTheme.done : nil,
                             trailing: shortcut.isRunning ? (shortcut.ports.first.map { "Port \($0)" } ?? "Running") : nil)
                    }
                }
            }
        }
        .buttonStyle(.cardPress)
    }

    private var changeCounts: String? {
        let added = project.uncommittedAdditions ?? 0, removed = project.uncommittedDeletions ?? 0
        return added + removed == 0 ? nil : "+\(added) −\(removed)"
    }

    private func recentList(_ recents: [PastSessionSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick up where you left off")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PhoneTheme.inkMuted)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(recents.enumerated()), id: \.element.id) { index, recent in
                    if index > 0 {
                        Rectangle().fill(PhoneTheme.hairline).frame(height: 1).padding(.leading, 14)
                    }
                    Button {
                        if let open = recent.openTabID, project.sessions.contains(where: { $0.id == open }) {
                            navigator.switchTab(projectID: project.id, sessionID: open, isSplit: isSplitLayout)
                        } else {
                            client.resume(projectID: project.id, sessionID: recent.id)
                        }
                    } label: {
                        recentRow(recent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous).strokeBorder(PhoneTheme.hairline))
            .clipShape(RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous))
        }
    }

    private func recentRow(_ recent: PastSessionSummary) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(recent.title ?? recent.firstPrompt ?? "Untitled")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                if recent.title != nil, let detail = recent.lastPrompt ?? recent.firstPrompt {
                    Text(detail).font(.footnote).foregroundStyle(PhoneTheme.inkMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(recent.openTabID != nil ? "Open" : "Resume")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PhoneTheme.accent)
                Text(recent.modified, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// One of the New Tab page's ways in: an icon, a name, and a count or
/// state on the right when it has one.
private struct Tile: View {
    let symbol: String
    let title: String
    var tint: Color?
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(benchSymbol: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint ?? PhoneTheme.ink.opacity(0.85))
                .frame(width: 18)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PhoneTheme.ink.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 46)
        .phonePlate(in: RoundedRectangle(cornerRadius: PhoneTheme.Radius.control, style: .continuous), level: .mark)
        .contentShape(RoundedRectangle(cornerRadius: PhoneTheme.Radius.control, style: .continuous))
    }
}
