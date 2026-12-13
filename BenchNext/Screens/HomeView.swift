import BenchKit
import SwiftUI

/// The first screen: the Mac's sidebar. Overview at the top, then every
/// project in the Mac's own sections, each row saying what Claude is
/// doing there, and the plan's limits at the foot.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DK.Space.s) {
                StaleBanner()
                OverviewRow()
                ForEach(model.macs) { mac in
                    if model.macs.count > 1 { MacPill(mac: mac) }
                    MacSidebar(mac: mac)
                }
                SidebarFooter()
            }
            .padding(.horizontal, DK.Space.m)
            .padding(.bottom, 24)
        }
        .refreshable { for mac in model.macs { mac.connection.nudge() } }
        .canvas(forest: true)
        .navigationTitle("Workbench")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { router.open(.settings) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { router.open(.search) } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search")
                Button { router.brainDump = .init() } label: { Image(systemName: "brain") }
                    .accessibilityLabel("Brain Dump")
                if let mac = model.macs.first(where: { $0.features.contains(CompanionFeature.linearTickets) }) {
                    Button { router.tickets = .init(mac: mac.id) } label: { Image(systemName: "ticket") }
                        .accessibilityLabel("Pick Up Tickets")
                }
            }
        }
    }
}

/// The Mac's Overview row: every session at a glance, with a count of
/// what's waiting on you, or else what's working.
private struct OverviewRow: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @Environment(\.sidebarShowsSelection) private var showsSelection

    var body: some View {
        let sessions = model.allSessions.map(\.session.activity)
        let waiting = sessions.filter { $0 == .waiting || $0 == .attention }.count
        let working = sessions.filter { $0 == .working || $0 == .remoteWorking }.count
        let isSelected = showsSelection && (router.selected == nil || router.selected == .overview)
        Button { router.select(.overview) } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.grid.2x2").font(.body.weight(.medium)).foregroundStyle(palette.ink.opacity(0.85)).frame(width: 32)
                Text("Overview").font(.body.weight(.medium)).foregroundStyle(palette.ink)
                Spacer()
                if waiting > 0 {
                    Text("\(waiting)").font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(palette.waiting, in: Capsule())
                        .accessibilityLabel(waiting == 1 ? "1 needs you" : "\(waiting) need you")
                } else if working > 0 {
                    Text("\(working)").font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(palette.ink.opacity(0.08), in: Capsule())
                        .accessibilityLabel("\(working) working")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(palette.ink.opacity(isSelected ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Which Mac the projects under it are on, when there's more than one.
private struct MacPill: View {
    let mac: MacState
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "desktopcomputer").font(.caption.weight(.semibold))
            Text(mac.name).font(.footnote.weight(.semibold))
            if !mac.isConnected { Image(systemName: "moon.zzz.fill").font(.caption2) }
        }
        .foregroundStyle(palette.ink.opacity(0.85))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.ink.opacity(0.08), in: Capsule())
        .padding(.top, DK.Space.s)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The plan's limits as the Mac's sidebar shows them, and the version.
private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(spacing: 10) {
            ForEach(model.macs) { mac in UsageMeters(mac: mac) }
            Text("Workbench \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkMuted.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, DK.Space.l)
    }
}

/// One Mac's projects, in its sidebar's sections.
private struct MacSidebar: View {
    let mac: MacState
    @AppStorage("next.showsInactive") private var showsInactive = false
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let snapshot = mac.snapshot
        let top = snapshot.topLevel
        if top.isEmpty {
            EmptyMessage(symbol: "folder", title: "No projects yet", detail: "Projects you add in Workbench on \(mac.name) show up here.")
        } else if let grouped = snapshot.grouped {
            ForEach(grouped.sections.filter { !$0.projects.isEmpty }) { section in
                SectionTitle(title: section.group.name)
                rows(section.projects)
            }
            if !grouped.ungrouped.isEmpty {
                SectionTitle(title: "Ungrouped")
                rows(grouped.ungrouped, compact: true)
            }
        } else {
            let pinned = top.filter { ($0.section ?? .active) == .pinned }
            let active = top.filter { ($0.section ?? .active) == .active }
            let recent = top.filter { $0.section == .recent }
            let inactive = top.filter { $0.section == .inactive }
            if !pinned.isEmpty {
                SectionTitle(title: "Pinned")
                rows(pinned)
            }
            if !active.isEmpty {
                SectionTitle(title: "Active")
                rows(active)
            }
            if !recent.isEmpty {
                SectionTitle(title: "Recent")
                rows(recent, compact: true)
            }
            if !inactive.isEmpty {
                // Folding Inactive away never hides something that's busy.
                let busy = inactive.filter { isBusy($0) }
                let quiet = inactive.filter { !isBusy($0) }
                Button {
                    withAnimation(.snappy) { showsInactive.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                            .rotationEffect(.degrees(showsInactive ? 0 : -90))
                            .padding(.top, DK.Space.s)
                        SectionTitle(title: "Inactive", count: inactive.count)
                    }
                    .padding(.leading, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsInactive ? "Showing" : "Hidden")
                rows(busy, compact: true)
                if showsInactive { rows(quiet, compact: true, dimmed: true) }
            }
        }
    }

    /// Each project, with its agents' worktrees right under it.
    private func rows(_ projects: [CompanionProject], compact: Bool = false, dimmed: Bool = false) -> some View {
        VStack(spacing: compact ? 1 : 5) {
            ForEach(projects) { project in
                HomeProjectRow(mac: mac, project: project, compact: compact)
                    .opacity(dimmed ? 0.6 : 1)
                ForEach(mac.snapshot.worktrees(of: project.id)) { worktree in
                    HomeProjectRow(mac: mac, project: worktree, compact: compact, isWorktree: true)
                        .opacity(dimmed ? 0.6 : 1)
                }
            }
        }
    }

    private func isBusy(_ project: CompanionProject) -> Bool {
        project.activity != .idle || mac.snapshot.worktrees(of: project.id).contains { $0.activity != .idle }
    }
}

/// A project in the sidebar. Quiet, it's a plain row with its pull
/// request or branch under the name. Busy, it becomes a card in the color
/// of what Claude is doing and says what that is. The open project has
/// the accent around it.
struct HomeProjectRow: View {
    let mac: MacState
    let project: CompanionProject
    /// Recent and Inactive: a smaller icon and no status line while quiet.
    var compact = false
    /// An agent's worktree, set in under its project.
    var isWorktree = false
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @Environment(\.sidebarShowsSelection) private var showsSelection

    var body: some View {
        let lead = project.leadSession
        let activity = lead?.activity ?? project.activity
        let quiet = compact && activity == .idle
        let iconSize: CGFloat = quiet ? 24 : 32
        let tint = palette.color(for: activity)
        let shape = RoundedRectangle(cornerRadius: quiet ? 8 : 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                router.select(.project(mac: mac.id, id: project.id))
            } label: {
                HStack(alignment: quiet ? .center : .top, spacing: 10) {
                    icon(size: iconSize)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(isWorktree ? (project.branch ?? project.name) : project.name)
                                .font(quiet ? .subheadline : .body.weight(.medium))
                                .foregroundStyle(palette.ink.opacity(quiet ? 0.8 : 1))
                                .lineLimit(1)
                            if let ticket = project.ticket { Pill(text: ticket.identifier) }
                            Spacer(minLength: 4)
                            if activity != .idle { ActivityMark(activity: activity, size: 14) }
                        }
                        .frame(minHeight: quiet ? nil : 22)
                        if !quiet { detail(lead, activity: activity) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spoken(lead, activity: activity))

            if let lead, lead.activity == .waiting || lead.activity == .attention {
                QuickAnswers(ref: ref(lead))
            }
            let others = project.sessions.filter { $0.id != lead?.id }
            if !others.isEmpty, !quiet {
                OtherSessions(mac: mac, project: project, sessions: others)
                    .padding(.leading, iconSize + 10)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, quiet ? 6 : 8)
        .padding(.leading, isWorktree ? 18 : 0)
        .background {
            if let tint {
                shape.fill(palette.surface)
                shape.fill(tint.opacity(activity == .waiting ? 0.2 : 0.16))
                shape.strokeBorder(tint.opacity(0.55), lineWidth: 1)
            } else if isSelected {
                shape.fill(palette.surface)
            }
        }
        .overlay { if isSelected { shape.strokeBorder(palette.accent, lineWidth: 2) } }
        .contextMenu { ProjectMenu(mac: mac, project: project) }
        .animation(.snappy, value: activity)
    }

    /// On an iPad, the project open beside the sidebar.
    private var isSelected: Bool {
        guard showsSelection else { return false }
        switch router.selected {
        case .project(let macID, let id): return macID == mac.id && id == project.id
        case .session(let macID, let id): return macID == mac.id && project.sessions.contains { $0.id == id }
        default: return false
        }
    }

    @ViewBuilder
    private func icon(size: CGFloat) -> some View {
        if isWorktree {
            // As on the Mac: a branch in place of the project's icon.
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: size * 0.46, weight: .medium))
                .foregroundStyle(palette.inkMuted)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            ProjectIcon(mac: mac, project: project, size: size)
        }
    }

    /// The lines under the name: work under way, a question, what just
    /// finished, or a quiet project's pull request and branch.
    @ViewBuilder
    private func detail(_ lead: CompanionSession?, activity: ActivityKind) -> some View {
        if let lead, activity != .idle {
            if !lead.title.isEmpty, lead.title != project.name {
                Text(lead.title).font(.footnote.weight(.medium)).foregroundStyle(palette.ink.opacity(0.8)).lineLimit(1)
            }
            switch activity {
            case .working, .remoteWorking:
                timerLine(lead, words: lead.checklist?.current?.label ?? lead.action
                          ?? (activity == .remoteWorking ? "Working over ssh" : "Working"), ink: palette.inkMuted)
                if let checklist = lead.checklist, !checklist.isEmpty {
                    ChecklistStepsBar(items: checklist, activity: activity).padding(.top, 3)
                }
            case .waiting, .attention:
                timerLine(lead, words: lead.question ?? "Waiting on you", ink: palette.ink, lines: lead.command == nil ? 3 : 1)
                if let command = lead.command {
                    Text(command).font(.system(.footnote, design: .monospaced)).foregroundStyle(palette.ink)
                        .lineLimit(3)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.top, 3)
                }
            default:
                if let at = lead.stoppedAt {
                    Text("Finished \(at.formatted(.relative(presentation: .named)))")
                        .font(.footnote).foregroundStyle(palette.inkMuted)
                }
                if let summary = lead.summary {
                    Text(summary).font(.footnote).foregroundStyle(palette.ink.opacity(0.8)).lineLimit(3)
                }
                changesChip
            }
        } else {
            RowStatus(project: project, isWorktree: isWorktree)
        }
    }

    /// "+212 −38", for a project with uncommitted work.
    @ViewBuilder
    private var changesChip: some View {
        let added = project.uncommittedAdditions ?? 0, removed = project.uncommittedDeletions ?? 0
        if added + removed > 0 {
            LineCounts(additions: added, deletions: removed)
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(palette.ink.opacity(0.06), in: Capsule())
        }
    }

    /// "4m 09s  Editing Theme.swift": how long, then what.
    private func timerLine(_ session: CompanionSession, words: String, ink: Color, lines: Int = 2) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let since = session.since { ActiveTimer(since: since, activity: session.activity) }
            Text(words).foregroundStyle(ink).lineLimit(lines)
        }
        .font(.footnote)
    }

    private func ref(_ session: CompanionSession) -> SessionRef {
        SessionRef(mac: mac.id, macName: mac.name, project: project, session: session)
    }

    private func spoken(_ lead: CompanionSession?, activity: ActivityKind) -> String {
        var parts = [project.name]
        if activity != .idle { parts.append(CompanionPalette.label(for: activity)) }
        if let lead {
            switch activity {
            case .working, .remoteWorking: parts.append(lead.action ?? lead.prompt ?? "")
            case .waiting, .attention: parts.append(lead.question ?? "")
            case .done: parts.append(lead.summary ?? "")
            case .idle: break
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A quiet project's one line, as the Mac picks it: failing checks first,
/// then a deploy, then the pull request, then a branch that isn't the
/// default one.
private struct RowStatus: View {
    let project: CompanionProject
    let isWorktree: Bool
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let added = project.uncommittedAdditions ?? 0, removed = project.uncommittedDeletions ?? 0
        if let line {
            HStack(spacing: 5) {
                Image(systemName: line.symbol).foregroundStyle(line.tint ?? palette.inkMuted)
                Text(line.text).lineLimit(1)
                if added + removed > 0 {
                    LineCounts(additions: added, deletions: removed).font(.caption.monospacedDigit())
                }
            }
            .font(.footnote)
            .foregroundStyle(palette.inkMuted)
        } else if added + removed > 0 {
            LineCounts(additions: added, deletions: removed).font(.caption.monospacedDigit())
        }
    }

    private var line: (symbol: String, text: String, tint: Color?)? {
        let pr = project.pullRequest
        if let pr, pr.checks == .failing, pr.state != .merged {
            return ("xmark.circle.fill", "Checks failing on #\(pr.number)", DK.error)
        }
        if let deploy = project.deploy {
            switch deploy.state {
            case .failed: return ("xmark.circle.fill", "Deploy of #\(deploy.prNumber) failed", DK.error)
            case .deploying: return ("arrow.up.circle.fill", "Deploying to \(deploy.place ?? "production")", palette.inkMuted)
            case .succeeded: break
            }
        }
        if let pr {
            if pr.state == .merged { return ("checkmark.circle.fill", "Merged #\(pr.number) \(pr.title)", .purple) }
            let symbol = pr.checks == .passing ? "checkmark.circle.fill" : pr.checks == .pending ? "clock" : "arrow.triangle.pull"
            return (symbol, "#\(pr.number) \(pr.title)", pr.checks == .passing ? palette.done : nil)
        }
        if !isWorktree, let branch = project.branch, branch != (project.defaultBranch ?? "main"), branch != "master" {
            return ("arrow.triangle.branch", branch, nil)
        }
        return nil
    }
}

/// A line for each of a project's other sessions: its mark, what it's
/// about and how it stands. Each opens its own conversation.
private struct OtherSessions: View {
    let mac: MacState
    let project: CompanionProject
    let sessions: [CompanionSession]
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    /// More than this and the rest are counted, not listed.
    private static let limit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sessions.sorted { $0.urgency < $1.urgency }.prefix(Self.limit)) { session in
                Button {
                    router.select(.session(mac: mac.id, id: session.id))
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            if session.activity == .idle {
                                Circle().strokeBorder(palette.inkMuted.opacity(0.6), lineWidth: 1).frame(width: 7, height: 7)
                            } else {
                                ActivityMark(activity: session.activity, size: 12)
                            }
                        }
                        .frame(width: 14)
                        Text(session.title).foregroundStyle(palette.ink.opacity(0.85)).lineLimit(1)
                        Spacer(minLength: 4)
                        if session.activity == .working || session.activity == .remoteWorking, let since = session.since {
                            ActiveTimer(since: since, activity: session.activity)
                        } else {
                            Text(CompanionPalette.label(for: session.activity)).foregroundStyle(palette.inkMuted)
                        }
                    }
                    .font(.subheadline)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            if sessions.count > Self.limit {
                let more = sessions.count - Self.limit
                Text(more == 1 ? "1 more session" : "\(more) more sessions")
                    .font(.subheadline).foregroundStyle(palette.inkMuted.opacity(0.8))
                    .padding(.leading, 22)
                    .padding(.vertical, 3)
            }
        }
    }
}

extension CompanionSession {
    /// What needs you first, then what's working, then what's done.
    var urgency: Int {
        switch activity {
        case .waiting: 0
        case .attention: 1
        case .working, .remoteWorking: 2
        case .done: 3
        case .idle: 4
        }
    }
}

extension CompanionProject {
    /// The session that speaks for the project in a list: the most
    /// pressing one, and among equals the one that's been at it longest.
    var leadSession: CompanionSession? {
        sessions.min { a, b in
            if a.urgency != b.urgency { return a.urgency < b.urgency }
            return (a.since ?? .distantFuture) < (b.since ?? .distantFuture)
        }
    }
}

extension EnvironmentValues {
    /// True when the sidebar sits beside what's open (an iPad), so it
    /// marks the open project as the Mac's does.
    @Entry var sidebarShowsSelection = false
}
