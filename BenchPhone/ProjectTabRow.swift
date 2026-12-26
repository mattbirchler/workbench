import BenchKit
import SwiftUI

/// The New Tab page as a place on the phone's stack, beside the project's
/// open tabs.
struct NewTabRoute: Hashable {
    var projectID: UUID
}

/// The Mac's tab row: each of the project's tabs with its agent's icon,
/// its title and a word for what it's doing, a line under the open one,
/// and a plus for a new tab. Artifacts agents made on the Mac follow the
/// agents' tabs. `current` is nil on the New Tab page.
struct ProjectTabRow: View {
    let project: CompanionProject
    let current: UUID?
    let select: (UUID) -> Void
    let newTab: () -> Void
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator
    @Environment(\.isSplitLayout) private var isSplitLayout
    @State private var closing: AgentAction?

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(zip(project.sessions, project.sessions.tabs)), id: \.0.id) { session, tab in
                            TabChip(symbol: session.agentSymbol, title: tab.name, status: session.statusWord,
                                    statusColor: PhoneTheme.color(for: session.activity), isSelected: current == session.id) {
                                if current != session.id { select(session.id) }
                            }
                            .id(Optional(session.id))
                            .contextMenu {
                                Button(role: .destructive) {
                                    closing = .closeSession(projectID: project.id, session: session)
                                } label: { Label("Close Tab", benchSymbol: "xmark") }
                            }
                        }
                        ForEach(client.artifactTabs(in: project)) { tab in
                            TabChip(symbol: "doc.richtext", title: tab.title, status: nil, statusColor: nil,
                                    isSelected: current == tab.id) {
                                if current != tab.id {
                                    navigator.showArtifact(projectID: project.id, tabID: tab.id, isSplit: isSplitLayout)
                                }
                            }
                            .id(Optional(tab.id))
                            .contextMenu {
                                // Nothing to ask about: the page stays in Artifacts.
                                Button(role: .destructive) {
                                    client.closeSession(projectID: project.id, sessionID: tab.id)
                                } label: { Label("Close Tab", benchSymbol: "xmark") }
                            }
                        }
                        if current == nil {
                            TabChip(symbol: "plus.square", title: "New Tab", status: nil, statusColor: nil, isSelected: true) {}
                                .id(UUID?.none)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .onChange(of: current, initial: true) { _, tab in
                    withAnimation(.snappy) { proxy.scrollTo(tab, anchor: .center) }
                }
            }
            Rectangle().fill(PhoneTheme.hairline).frame(width: 1, height: 20)
            NewTabButton(projectID: project.id, newTab: newTab)
                .disabled(current == nil)
        }
        .frame(height: 40)
        .background(PhoneTheme.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(PhoneTheme.hairline).frame(height: 1) }
        .agentActionConfirmation($closing)
    }
}

struct NewTabButton: View {
    let projectID: UUID
    let newTab: () -> Void
    @Environment(CompanionClient.self) private var client

    var body: some View {
        // A tap opens the New Tab page; holding it starts a tab with
        // any agent straight away, as the Mac's + menu does.
        Menu {
            NewAgentTabButtons(agents: client.snapshot?.agents) { client.newClaudeTab(projectID: projectID, prompt: nil, agent: $0) }
        } label: {
            Image(benchSymbol: "plus")
                .font(.body.weight(.medium))
                .foregroundStyle(PhoneTheme.ink.opacity(0.85))
                .frame(width: 48, height: 40)
                .contentShape(Rectangle())
        } primaryAction: {
            newTab()
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("New Tab")
    }
}

private struct TabChip: View {
    let symbol: String
    let title: String
    let status: String?
    let statusColor: Color?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(benchSymbol: symbol)
                    .font(.footnote)
                    .foregroundStyle(isSelected ? PhoneTheme.accent : PhoneTheme.inkMuted)
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? PhoneTheme.ink : PhoneTheme.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: 170)
                    .fixedSize(horizontal: true, vertical: false)
                if let status {
                    Text(status)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(statusColor ?? PhoneTheme.inkMuted)
                        .contentTransition(.opacity)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .overlay(alignment: .bottom) {
                if isSelected { Capsule().fill(PhoneTheme.accent).frame(height: 2).padding(.horizontal, 6) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, status].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension CompanionSession {
    /// The icon the Mac gives this session's agent in its tab.
    var agentSymbol: String {
        switch agent {
        case AgentID.codex?: "hexagon"
        case AgentID.antigravity?: "atom"
        default: "sparkle"
        }
    }

    /// The word the Mac puts beside a tab's title, when it has one.
    var statusWord: String? {
        switch activity {
        case .working, .remoteWorking: "Working"
        case .waiting: "Needs you"
        case .done: "Done"
        case .attention: "Ping"
        case .idle: nil
        }
    }
}
