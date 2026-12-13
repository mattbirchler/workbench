import BenchKit
import PhotosUI
import SwiftUI

struct ProjectIcon: View {
    let mac: MacState
    let project: CompanionProject
    var size: CGFloat = 36

    var body: some View {
        // The Mac's own icon, or the tile the Mac would draw for it.
        CompanionProjectIcon(project: project, icon: mac.icons[project.id], size: size, outlined: false)
            .accessibilityHidden(true)
    }
}

struct PullRequestBadge: View {
    let pr: CompanionPullRequest
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let tint: Color = switch pr.checks {
        case .failing: DK.error
        case .passing: palette.done
        case .pending: palette.waiting
        default: palette.inkMuted
        }
        Pill(text: "#\(pr.number)", symbol: pr.state == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull", tint: tint)
    }
}

/// What right-clicking a project in the Mac's sidebar offers.
struct ProjectMenu: View {
    let mac: MacState
    let project: CompanionProject
    @Environment(Router.self) private var router

    var body: some View {
        let home = project.parentID ?? project.id
        Button {
            mac.perform(.newClaudeTab(projectID: project.id, prompt: nil))
            router.select(.project(mac: mac.id, id: project.id))
        } label: { Label("New Claude Tab", systemImage: "sparkle") }
        if project.isGit != false {
            Button { router.newAgent = .init(mac: mac.id, project: home) } label: {
                Label("New Agent on a Branch…", systemImage: "arrow.triangle.branch")
            }
        }
        Divider()
        if !project.isWorktree {
            let pinned = project.section == .pinned || project.isPinned == true
            Button {
                mac.perform(.pinProject(projectID: project.id, pinned: !pinned))
            } label: { Label(pinned ? "Unpin" : "Pin to Top", systemImage: pinned ? "pin.slash" : "pin") }
            let inactive = project.section == .inactive
            Button {
                mac.perform(.setProjectActive(projectID: project.id, active: inactive))
            } label: { Label(inactive ? "Mark Active" : "Mark Inactive", systemImage: inactive ? "tray.and.arrow.up" : "tray.and.arrow.down") }
            Divider()
        }
        if project.isGit != false {
            Button { router.open(.changes(mac: mac.id, project: project.id)) } label: { Label("Changes", systemImage: "plusminus") }
        }
        Button { router.open(.files(mac: mac.id, project: project.id)) } label: { Label("Files", systemImage: "folder") }
        Button { router.open(.pastSessions(mac: mac.id, project: project.id)) } label: {
            Label("Past Sessions…", systemImage: "clock.arrow.circlepath")
        }
    }
}

/// A project the way the Mac shows one: its tabs across the top and the
/// open tab under them. With no tabs, or after the plus, it's the New Tab
/// page.
struct ProjectScreen: View {
    let mac: MacState
    let projectID: UUID
    /// The session to show first, when the screen was opened for one.
    var opening: UUID?
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @State private var chosen: ProjectTab?
    @State private var renaming = false
    @State private var newName = ""
    @State private var iconItem: PhotosPickerItem?
    @State private var closing: CompanionSession?

    enum ProjectTab: Hashable {
        case session(UUID)
        case start
    }

    var body: some View {
        if let project = mac.project(projectID) {
            let tab = shown(in: project)
            VStack(spacing: 0) {
                TabStrip(project: project, selected: tab, select: { choose($0) }, close: { closing = $0 })
                switch tab {
                case .session(let id):
                    SessionScreen(mac: mac, sessionID: id).id(id)
                case .start:
                    StartPage(mac: mac, project: project) { choose(.session($0)) }
                }
            }
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle(project.isWorktree ? (project.branch ?? project.name) : project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if tab == .start {
                        Menu {
                            ProjectMenu(mac: mac, project: project)
                            Divider()
                            Button { newName = project.name; renaming = true } label: { Label("Rename…", systemImage: "pencil") }
                            PhotosPicker(selection: $iconItem, matching: .images) { Label("Choose Icon…", systemImage: "photo") }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("Project actions")
                    }
                    Button { router.open(project.isGit != false ? .changes(mac: mac.id, project: project.id) : .files(mac: mac.id, project: project.id)) } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .accessibilityLabel("Changes, Files and Artifacts")
                }
            }
            .alert("Rename Project", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Rename") { mac.perform(.renameProject(projectID: project.id, name: newName)) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Close this tab?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                                titleVisibility: .visible, presenting: closing) { session in
                Button("Close Tab", role: .destructive) {
                    mac.perform(.closeSession(projectID: project.id, sessionID: session.id))
                    if chosen == .session(session.id) { chosen = nil }
                }
                Button("Cancel", role: .cancel) {}
            } message: { session in
                Text(session.activity == .working || session.activity == .remoteWorking
                     ? "\(session.title) is still working. Closing the tab stops it. The conversation stays in Past Sessions."
                     : "The conversation stays in Past Sessions.")
            }
            .onChange(of: iconItem) { _, item in
                guard let item else { return }
                Task {
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                    let small = image.preparingThumbnail(of: CGSize(width: 256, height: 256)) ?? image
                    mac.perform(.setProjectIcon(projectID: project.id, image: small.pngData(), fileExtension: "png"))
                }
            }
            .onChange(of: mac.started?.session) { _, session in
                // A tab asked for from here is open: show it, even when
                // it's in a new agent's worktree.
                guard let started = mac.started, let session else { return }
                if started.project == projectID {
                    choose(.session(session))
                } else if mac.project(started.project)?.parentID == projectID {
                    router.select(.session(mac: mac.id, id: session))
                }
            }
            .onAppear {
                if chosen == nil, let opening { chosen = .session(opening) }
            }
        } else {
            EmptyMessage(symbol: "folder.badge.questionmark", title: "Project Closed",
                         detail: "It's no longer in Workbench's sidebar on \(mac.name).")
        }
    }

    /// The tab to show: the one picked here, else the one last open here,
    /// else the session that most needs a look, else the New Tab page.
    private func shown(in project: CompanionProject) -> ProjectTab {
        let ids = Set(project.sessions.map(\.id))
        if let chosen {
            switch chosen {
            case .start: return .start
            case .session(let id): if ids.contains(id) { return chosen }
            }
        } else if let opening, ids.contains(opening) {
            return .session(opening)
        }
        if let last = UserDefaults.standard.string(forKey: "tab.\(projectID)").flatMap(UUID.init(uuidString:)), ids.contains(last) {
            return .session(last)
        }
        return project.leadSession.map { .session($0.id) } ?? .start
    }

    private func choose(_ tab: ProjectTab) {
        chosen = tab
        if case .session(let id) = tab { UserDefaults.standard.set(id.uuidString, forKey: "tab.\(projectID)") }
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

/// The Mac's tab row: each session with its icon, title and a word for
/// what it's doing, a line under the open one, and a plus for a new tab.
private struct TabStrip: View {
    let project: CompanionProject
    let selected: ProjectScreen.ProjectTab
    let select: (ProjectScreen.ProjectTab) -> Void
    let close: (CompanionSession) -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(project.sessions) { session in
                            chip(session).id(ProjectScreen.ProjectTab.session(session.id))
                        }
                        if selected == .start {
                            TabChip(symbol: "plus.square", tint: palette.inkMuted, title: "New Tab", status: nil, statusColor: nil,
                                    isSelected: true) {}
                                .id(ProjectScreen.ProjectTab.start)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .onChange(of: selected, initial: true) { _, tab in
                    withAnimation(.snappy) { proxy.scrollTo(tab, anchor: .center) }
                }
            }
            Rectangle().fill(palette.hairline).frame(width: 1, height: 20)
            Button { select(.start) } label: {
                Image(systemName: "plus").font(.body.weight(.medium))
                    .foregroundStyle(palette.ink.opacity(0.85))
                    .frame(width: 48, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Tab")
        }
        .frame(height: 42)
        .background(palette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.hairline).frame(height: 1) }
    }

    private func chip(_ session: CompanionSession) -> some View {
        TabChip(symbol: session.agentSymbol, tint: palette.working, title: session.title, status: session.statusWord,
                statusColor: palette.color(for: session.activity), isSelected: selected == .session(session.id)) {
            select(.session(session.id))
        }
        .contextMenu {
            Button(role: .destructive) { close(session) } label: { Label("Close Tab", systemImage: "xmark") }
        }
    }
}

private struct TabChip: View {
    let symbol: String
    let tint: Color
    let title: String
    let status: String?
    let statusColor: Color?
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.footnote).foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.ink : palette.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: 190)
                    .fixedSize(horizontal: true, vertical: false)
                if let status {
                    Text(status).font(.footnote.weight(.semibold)).foregroundStyle(statusColor ?? palette.inkMuted)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .overlay(alignment: .bottom) {
                if isSelected { Capsule().fill(palette.accent).frame(height: 2).padding(.horizontal, 4) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, status].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PastSessionsScreen: View {
    let mac: MacState
    let projectID: UUID
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @State private var query = ""

    var body: some View {
        List {
            if let sessions = mac.pastSessions[projectID] {
                let shown = sessions.filter(matches)
                if shown.isEmpty {
                    Text(sessions.isEmpty ? "No past sessions." : "Nothing matches.").foregroundStyle(palette.inkMuted)
                }
                ForEach(shown, id: \.id) { past in
                    Button {
                        if let open = past.openTabID {
                            router.select(.session(mac: mac.id, id: open))
                        } else {
                            mac.perform(.resumeSession(projectID: projectID, sessionID: past.id))
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(past.title ?? past.firstPrompt ?? "Untitled").font(.body.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(2)
                            if past.title != nil, let prompt = past.lastPrompt ?? past.firstPrompt {
                                Text(prompt).font(.subheadline).foregroundStyle(palette.inkMuted).lineLimit(2)
                            }
                            HStack(spacing: 8) {
                                Text(past.modified, format: .relative(presentation: .named))
                                if let branch = past.branch {
                                    Label(branch, systemImage: "arrow.triangle.branch").labelStyle(.titleAndIcon).lineLimit(1)
                                }
                                if past.openTabID != nil { Text("Open on \(mac.name)").foregroundStyle(palette.accent) }
                            }
                            .font(.caption).foregroundStyle(palette.inkMuted)
                        }
                    }
                }
            } else if mac.isConnected {
                ProgressView()
            } else {
                Text("Past sessions load when \(mac.name) is back.").foregroundStyle(palette.inkMuted)
            }
        }
        .searchable(text: $query, prompt: "Search past sessions")
        .navigationTitle("Past Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { mac.ask(.pastSessions(projectID: projectID)) }
        .onChange(of: mac.started?.session) { _, session in
            if let session, mac.started?.project == projectID { router.select(.session(mac: mac.id, id: session)) }
        }
    }

    private func matches(_ past: PastSessionSummary) -> Bool {
        guard !query.isEmpty else { return true }
        return [past.title, past.firstPrompt, past.lastPrompt, past.branch].compactMap { $0 }
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
