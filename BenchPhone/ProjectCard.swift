import BenchKit
import SwiftUI

/// A busy project in the list, as the Mac's sidebar draws one: a card in
/// the color of what Claude is doing there, saying what that is. Working,
/// it shows the step and how far along; waiting, the question with Allow
/// and Deny or its options; done, the recap. The project's other tabs get
/// a line each under it.
struct ProjectCard: View {
    let project: CompanionProject
    let icon: Data?
    var selected = false
    /// A worktree shown right under its project.
    var nested = false
    /// Whether answers can go to the Mac right now.
    var canAnswer = true
    let open: (CompanionSession) -> Void
    @Environment(CompanionClient.self) private var client

    var body: some View {
        if let lead = project.leadSession {
            content(lead)
        }
    }

    private func content(_ lead: CompanionSession) -> some View {
        let activity = lead.activity
        let tint = PhoneTheme.color(for: activity) ?? PhoneTheme.inkMuted
        let shape = RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous)
        let others = project.sessions.filter { $0.id != lead.id }.sorted { $0.urgency < $1.urgency }
        return VStack(alignment: .leading, spacing: 10) {
            Button { open(lead) } label: {
                HStack(alignment: .top, spacing: 12) {
                    iconView
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(project.isWorktree ? (project.branch ?? project.name) : project.name)
                                .font(.system(.body, design: .rounded, weight: .semibold))
                                .foregroundStyle(PhoneTheme.ink)
                                .lineLimit(1)
                            if let ticket = project.ticket { TicketChip(ticket: ticket).fixedSize() }
                            Spacer(minLength: 4)
                            ActivityMark(activity: activity, size: 14)
                        }
                        .frame(minHeight: 22)
                        if let branch = project.notableBranch { BranchChip(branch: branch) }
                        detail(lead)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spoken(lead))
            .accessibilityAddTraits(selected ? .isSelected : [])

            if canAnswer, activity == .waiting || activity == .attention {
                answers(lead)
                    .padding(.leading, 52)
            }
            if !others.isEmpty {
                otherSessions(others)
                    .padding(.leading, 52)
            }
        }
        .padding(12)
        .background {
            shape.fill(PhoneTheme.surface)
            shape.fill(tint.opacity(activity == .waiting ? 0.2 : 0.16))
            shape.strokeBorder(tint.opacity(0.55), lineWidth: 1)
        }
        .landingFlash(project.id, cornerRadius: PhoneTheme.Radius.card)
        .overlay { if selected { shape.strokeBorder(PhoneTheme.accent, lineWidth: 2) } }
        .padding(.leading, nested ? 18 : 0)
        .animation(.snappy, value: activity)
    }

    private var iconView: some View {
        CompanionProjectIcon(project: project, icon: icon, size: 40, outlined: false)
            .landingNudge(project.id)
    }

    /// The lines under the name: work under way, a question, or what just
    /// finished.
    @ViewBuilder
    private func detail(_ lead: CompanionSession) -> some View {
        if !lead.title.isEmpty, lead.title != project.name, lead.title != "Claude" {
            Text(lead.title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(PhoneTheme.ink.opacity(0.8))
                .lineLimit(1)
        }
        switch lead.activity {
        case .working, .remoteWorking:
            var words = lead.checklist?.current?.label ?? lead.actionText
                ?? (lead.activity == .remoteWorking ? "Working over ssh" : "Working")
            let _ = lead.remoteHost.map { words += " on \($0)" }
            timerLine(lead, words: words, ink: PhoneTheme.inkMuted)
            if let checklist = lead.checklist, !checklist.isEmpty {
                ChecklistStepsBar(items: checklist, activity: lead.activity).padding(.top, 3)
            }
        case .waiting, .attention:
            // With a command, the box under it shows what: the line just
            // says what kind of thing is asked.
            let hasCommand = lead.isAllowOrDeny && !(lead.command ?? "").isEmpty
            timerLine(lead, words: hasCommand ? lead.permissionTitle : (lead.question ?? "Waiting for you"),
                      ink: PhoneTheme.ink, lines: lead.command == nil ? 3 : 1)
            if lead.isAllowOrDeny, let command = lead.command, !command.isEmpty {
                Text(command)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(3)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PhoneTheme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.top, 3)
            }
        default:
            if let at = lead.stoppedAt {
                Text("Finished \(at.formatted(.relative(presentation: .named)))")
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
            if let summary = lead.summary {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.ink.opacity(0.8))
                    .lineLimit(3)
            }
            if let counts = UncommittedCounts(project: project) { counts }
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

    /// Allow and Deny, or a short question's options, right in the list.
    @ViewBuilder
    private func answers(_ session: CompanionSession) -> some View {
        if session.isAllowOrDeny {
            PermissionButtons(session: session, compact: true) { allow in
                client.answer(sessionID: session.id, allow: allow)
            }
        } else if let question = session.quickQuestion {
            QuickAnswers(session: session, question: question) { index in
                client.answerQuestions(sessionID: session.id, answers: [CompanionAnswer(selected: [index])])
            }
        }
    }

    /// A line for each of the project's other tabs: its mark, what it's
    /// about and how it stands. Each opens its own conversation.
    private func otherSessions(_ sessions: [CompanionSession]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sessions.prefix(Self.limit)) { session in
                Button { open(session) } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            if session.activity == .idle {
                                Circle().strokeBorder(PhoneTheme.inkMuted.opacity(0.6), lineWidth: 1).frame(width: 7, height: 7)
                            } else {
                                ActivityMark(activity: session.activity, size: 12)
                            }
                        }
                        .frame(width: 14)
                        Text(session.title.isEmpty ? session.agentTitle : session.title)
                            .foregroundStyle(PhoneTheme.ink.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if session.activity == .working || session.activity == .remoteWorking, let since = session.since {
                            ActiveTimer(since: since, activity: session.activity)
                        } else {
                            Text(PhoneTheme.label(for: session.activity)).foregroundStyle(PhoneTheme.inkMuted)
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
                Text(more == 1 ? "1 more tab" : "\(more) more tabs")
                    .font(.subheadline)
                    .foregroundStyle(PhoneTheme.inkMuted.opacity(0.8))
                    .padding(.leading, 22)
                    .padding(.vertical, 3)
            }
        }
    }

    /// More than this and the rest are counted, not listed.
    private static let limit = 4

    private func spoken(_ lead: CompanionSession) -> String {
        var parts = [project.name, PhoneTheme.label(for: lead.activity)]
        switch lead.activity {
        case .working, .remoteWorking: parts.append(lead.actionText ?? "")
        case .waiting, .attention: parts.append(lead.question ?? lead.command ?? "")
        case .done: parts.append(lead.summary ?? "")
        case .idle: break
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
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
    /// The tab that speaks for the project in the list: the most pressing
    /// one, and among equals the one that's been at it longest. Nil when
    /// none of them is doing anything.
    var leadSession: CompanionSession? {
        sessions.filter { $0.activity != .idle }.min { a, b in
            if a.urgency != b.urgency { return a.urgency < b.urgency }
            return (a.since ?? .distantFuture) < (b.since ?? .distantFuture)
        }
    }
}

/// The Mac's Overview row at the top of the list: every tab at a glance,
/// counting what's waiting on you, or else what's working.
struct OverviewRow: View {
    let open: () -> Void
    @Environment(CompanionClient.self) private var client

    var body: some View {
        let activities = (client.snapshot?.projects ?? []).flatMap(\.sessions).map(\.activity)
        let waiting = activities.filter { $0 == .waiting || $0 == .attention }.count
        let working = activities.filter { $0 == .working || $0 == .remoteWorking }.count
        Button(action: open) {
            HStack(spacing: 12) {
                Image(benchSymbol: "square.grid.2x2")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PhoneTheme.ink.opacity(0.85))
                    .frame(width: 28)
                Text("Overview")
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(PhoneTheme.ink)
                Spacer()
                if waiting > 0 {
                    Text("\(waiting)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(PhoneTheme.waiting, in: Capsule())
                        .accessibilityLabel(waiting == 1 ? "1 needs you" : "\(waiting) need you")
                } else if working > 0 {
                    Text("\(working)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(PhoneTheme.ink.opacity(0.08), in: Capsule())
                        .accessibilityLabel("\(working) working")
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
