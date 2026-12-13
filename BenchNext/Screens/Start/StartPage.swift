import BenchKit
import SwiftUI

/// The Mac's New Tab page: the project itself, a big way to start Claude,
/// the other ways in as tiles, and the last few conversations to pick
/// back up.
struct StartPage: View {
    let mac: MacState
    let project: CompanionProject
    /// Shows a session that's already open in a tab.
    let show: (UUID) -> Void
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var starting: Date?

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    startButton.padding(.top, 28)
                    if let note = startNote {
                        Text(note).font(.footnote).foregroundStyle(palette.inkMuted)
                            .multilineTextAlignment(.center)
                            .padding(.top, 8)
                    }
                    actionGrid.padding(.top, 12)
                    if let recents = mac.pastSessions[project.id], !recents.isEmpty {
                        recentList(Array(recents.prefix(4))).padding(.top, 40)
                    }
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 6)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack {
                palette.canvas
                GeometryReader { proxy in
                    RadialGradient(colors: [palette.accent.opacity(0.13), palette.accent.opacity(0)],
                                   center: UnitPoint(x: 0.5, y: 0.34), startRadius: 0,
                                   endRadius: max(proxy.size.width, proxy.size.height) * 0.42)
                }
                ForestHint(palette: palette, tint: palette.accent)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) { appeared = true }
            if mac.isConnected { mac.ask(.pastSessions(projectID: project.id)) }
        }
        .onChange(of: mac.isConnected) { _, connected in
            if connected { mac.ask(.pastSessions(projectID: project.id)) }
        }
        .onChange(of: project.sessions.count) { _, _ in starting = nil }
    }

    private var header: some View {
        VStack(spacing: 14) {
            CompanionProjectIcon(project: project, icon: mac.icons[project.parentID ?? project.id], size: 76, outlined: false)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                .accessibilityHidden(true)
            Text(project.isWorktree ? (project.branch ?? project.name) : project.name)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.7)
            HStack(spacing: 10) {
                if !project.isWorktree, let branch = project.branch {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch").font(.caption2.weight(.semibold))
                        Text(branch).lineLimit(1).truncationMode(.middle)
                    }
                }
                Text("on \(mac.name)")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.inkMuted)
        }
    }

    private var startButton: some View {
        Button {
            mac.perform(.newClaudeTab(projectID: project.id, prompt: nil))
            starting = .now
            Haptics.tap()
        } label: {
            HStack(spacing: 8) {
                if starting != nil, mac.isConnected {
                    ProgressView().controlSize(.small).tint(palette.canvas)
                } else {
                    Image(systemName: "sparkle").font(.subheadline.weight(.semibold))
                }
                Text("Start Claude").font(.body.weight(.semibold))
            }
        }
        .buttonStyle(.bench(.primary, .hero, fill: palette.ink.opacity(0.9), ink: palette.canvas, scale: DK.buttonScale, fullWidth: true))
        .disabled(starting != nil && mac.isConnected)
    }

    private var startNote: String? {
        if !mac.isConnected {
            return starting == nil ? "\(mac.name) isn't reachable. A tab you start here opens when it's back."
                                   : "Saved. The tab opens when \(mac.name) is back."
        }
        return nil
    }

    private struct Action: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var tint: Color?
        var monospaced = false
        var trailing: String?
        var run: () -> Void
    }

    private var actions: [Action] {
        var actions: [Action] = []
        if project.isGit != false {
            actions.append(Action(id: "agent", title: "Agent on a Branch…", symbol: "arrow.triangle.branch") {
                router.newAgent = .init(mac: mac.id, project: project.parentID ?? project.id)
            })
        }
        actions.append(Action(id: "past", title: "Past Sessions…", symbol: "clock.arrow.circlepath") {
            router.open(.pastSessions(mac: mac.id, project: project.id))
        })
        if project.isGit != false {
            actions.append(Action(id: "changes", title: "Changes", symbol: "plusminus", trailing: changeCounts) {
                router.open(.changes(mac: mac.id, project: project.id))
            })
        }
        actions.append(Action(id: "files", title: "Files", symbol: "folder") {
            router.open(.files(mac: mac.id, project: project.id))
        })
        for shortcut in project.shortcuts ?? [] {
            actions.append(Action(id: "shortcut." + shortcut.id, title: shortcut.name,
                                  symbol: shortcut.isRunning ? "stop.fill" : shortcut.symbol,
                                  tint: shortcut.isRunning ? palette.done : (shortcut.command.hasPrefix("ssh ") ? palette.remote : nil),
                                  trailing: shortcut.isRunning ? (shortcut.ports.first.map { "Port \($0)" } ?? "Running") : nil) {
                mac.perform(shortcut.isRunning ? .stopShortcut(projectID: project.id, shortcutID: shortcut.id)
                                               : .runShortcut(projectID: project.id, shortcutID: shortcut.id))
                Haptics.tap()
            })
        }
        return actions
    }

    private var changeCounts: String? {
        let added = project.uncommittedAdditions ?? 0, removed = project.uncommittedDeletions ?? 0
        return added + removed == 0 ? nil : "+\(added) −\(removed)"
    }

    /// Two equal columns, so the tiles line up whatever their labels say.
    private var actionGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(actions) { action in
                Button(action: action.run) {
                    HStack(spacing: 8) {
                        Image(systemName: action.symbol)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(action.tint ?? palette.ink.opacity(0.85))
                            .frame(width: 18)
                        Text(action.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        if let trailing = action.trailing {
                            Text(trailing).font(.caption.monospacedDigit()).foregroundStyle(palette.inkMuted.opacity(0.8)).fixedSize()
                        }
                    }
                    .foregroundStyle(palette.ink.opacity(0.85))
                }
                .buttonStyle(.bench(.secondary, .large, scale: 1.3, fullWidth: true))
            }
        }
    }

    private func recentList(_ recents: [PastSessionSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick up where you left off")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(recents.enumerated()), id: \.element.id) { index, recent in
                    if index > 0 {
                        Rectangle().fill(palette.hairline).frame(height: 1).padding(.leading, 14)
                    }
                    Button {
                        if let open = recent.openTabID, project.sessions.contains(where: { $0.id == open }) {
                            show(open)
                        } else {
                            mac.perform(.resumeSession(projectID: project.id, sessionID: recent.id))
                        }
                        Haptics.tap()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recent.title ?? recent.firstPrompt ?? "Untitled")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.ink).lineLimit(1)
                                if recent.title != nil, let detail = recent.lastPrompt ?? recent.firstPrompt {
                                    Text(detail).font(.footnote).foregroundStyle(palette.inkMuted).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(recent.openTabID != nil ? "Open" : "Resume")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(palette.ink)
                                Text(recent.modified, format: .relative(presentation: .named))
                                    .font(.caption).foregroundStyle(palette.inkMuted).lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.surface.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.hairline))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
