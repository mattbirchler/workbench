import BenchKit
import SwiftUI

/// The check before agents start on the tickets you picked: which project
/// and branch each one gets, with room to add something for the agent.
struct TicketReviewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(TerminalManager.self) private var terminals
    let model: PickUpTicketsModel
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: model.tickets.count == 1 ? "Pick Up 1 Ticket" : "Pick Up \(model.tickets.count) Tickets",
                        detail: "Each gets its own worktree and agent tab, on the branch Linear suggests. The agent reads the ticket from a file Workbench saves for it.")

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.tickets) { ticket in
                        TicketCard(ticket: binding(for: ticket.id), model: model)
                            .transition(.opacity)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight > 0 ? listHeight : CGFloat(model.tickets.count) * 150, 540))
            // A ticket taken off makes room, and the sheet follows.
            .animation(Theme.Motion.state, value: model.tickets.map(\.id))
            .disabled(model.step == .starting)

            if let error = model.error {
                Text(error)
                    .font(.ui(size: 12))
                    .foregroundStyle(Theme.Status.failed)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            HStack {
                Spacer()
                // Back to the list, ticks intact.
                Button("Cancel") { model.chooseAgain() }
                    .buttonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.step == .starting)
                Button(action: start) {
                    // As on the Brain Dump sheet: the label rolls over to the work.
                    // One label whose words change, not two swapped: the button's
                    // plate is drawn around each view in its label.
                    HStack(spacing: 6) {
                        if model.step == .starting {
                            ProgressView().controlSize(.small)
                                .transition(.opacity.combined(with: .scale(scale: 0.5)))
                        }
                        Text(model.step == .starting
                             ? (model.tickets.count == 1 ? "Starting agent…" : "Starting agents…")
                             : (model.tickets.count == 1 ? "Start 1 Agent" : "Start \(model.tickets.count) Agents"))
                            .contentTransition(.opacity)
                    }
                }
                .animation(Theme.Motion.state, value: model.step == .starting)
                .buttonStyle(.prominent)
                // ⌘↩, not Return: Return in a field mustn't start agents.
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.step == .starting || !model.canStart)
            }
        }
        .animation(Theme.Motion.state, value: model.error)
        .sheetFrame(.wide)
        .interactiveDismissDisabled(model.step == .starting)
    }

    /// Looks the ticket up by id, so a field committing after its card is
    /// removed writes nothing instead of hitting a stale index.
    private func binding(for id: String) -> Binding<PickupTicket> {
        Binding(
            get: { model.tickets.first { $0.id == id } ?? PickupTicket(issue: LinearIssue(identifier: id, title: "", url: URL(fileURLWithPath: "/"), branchName: "")) },
            set: { ticket in
                guard let index = model.tickets.firstIndex(where: { $0.id == id }) else { return }
                model.tickets[index] = ticket
            }
        )
    }

    private func start() {
        Task {
            let count = model.tickets.count
            let projectNames = model.tickets.compactMap { ticket in
                model.projects.first { $0.id == ticket.projectID }?.name
            }
            if await model.start(store: store, terminals: terminals) {
                Toasts.shared.startedAgents(count: count, in: projectNames)
            }
        }
    }
}

/// One ticket about to start: a header with its project and branch, the
/// ticket itself to read, and room to add something for the agent. The
/// ticket's own words can't be edited here. They're someone's request,
/// and the agent gets them as written.
private struct TicketCard: View {
    @Environment(AppStore.self) private var store
    @Environment(ProjectIcons.self) private var icons
    @Binding var ticket: PickupTicket
    let model: PickUpTicketsModel
    @FocusState private var focus: Field?

    private enum Field { case branch, more }

    var body: some View {
        let needsProject = ticket.projectID == nil
        VStack(alignment: .leading, spacing: 0) {
            header(needsProject: needsProject)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if needsProject, let unsure = ticket.unsure, !unsure.isEmpty {
                    Text(unsure)
                        .font(.ui(size: 12))
                        .foregroundStyle(ActivityBackground.waiting)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // A ticket with no project says so in its amber header.
                ForEach([needsProject ? nil : model.problems[ticket.id], model.startErrors[ticket.id]].compactMap { $0 }, id: \.self) { line in
                    Text(line)
                        .font(.ui(size: 12))
                        .foregroundStyle(Theme.Status.failed)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !needsProject, model.problems[ticket.id] == nil, !LinearTask.branchKeepsLink(ticket.branch, to: ticket.issue) {
                    Text(LinearTask.unlinkedWarning(for: ticket.issue))
                        .font(.ui(size: 12))
                        .foregroundStyle(ActivityBackground.waiting)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Workbench only reads from Linear, so whose it is stays as it was.
                if ticket.issue.isMine == false {
                    Text(ticket.issue.assignee.map { "Assigned to \($0) in Linear. Workbench won't reassign it or tell them." }
                         ?? "Nobody is assigned to this in Linear, and Workbench won't assign it to you.")
                        .font(.ui(size: 12))
                        .foregroundStyle(ticket.issue.isSomeoneElses ? AnyShapeStyle(ActivityBackground.waiting) : AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    LinearStatusIcon(state: ticket.issue.state, type: ticket.issue.stateType, hex: ticket.issue.stateColor)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    Text(verbatim: ticket.issue.identifier)
                        .font(.ui(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(ticket.issue.title)
                        .font(.ui(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 6)
                    Button("Open in Linear") { NSWorkspace.shared.open(ticket.issue.url) }
                        .buttonStyle(.link)
                        .font(.ui(size: 12))
                }
                GrowingTextEditor(text: $ticket.more, placeholder: "Anything to add for the agent? (optional)")
                    .focused($focus, equals: .more)
                    // The editor insets its text; line it up with the rest.
                    .padding(.horizontal, -5)
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor).opacity(focus == .more ? 1 : 0))
            .contentShape(Rectangle())
            .onTapGesture { focus = .more }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .strokeBorder(needsProject ? ActivityBackground.waiting.opacity(0.5)
                          : focus != nil ? Color.primary.opacity(0.4) : Color.primary.opacity(0.12),
                          lineWidth: focus != nil ? 1.5 : 1))
        .animation(.easeOut(duration: 0.12), value: focus)
        // Any edit makes the last start error out of date.
        .onChange(of: ticket) { model.startErrors[ticket.id] = nil }
    }

    private func header(needsProject: Bool) -> some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(model.projects, id: \.id) { project in
                    Button {
                        model.setProject(project.id, for: ticket.id)
                    } label: {
                        if project.id == ticket.projectID {
                            Label(project.name, benchSymbol: "checkmark")
                        } else {
                            Text(project.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    icon
                    Text(name ?? "Which project?")
                        .font(.ui(size: Theme.TypeScale.ui, weight: .semibold))
                        .foregroundStyle(needsProject ? AnyShapeStyle(ActivityBackground.waiting) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Image(benchSymbol: "chevron.up.chevron.down")
                        .font(.ui(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose the project")
            Spacer(minLength: 8)
            Image(benchSymbol: "arrow.triangle.branch")
                .font(.ui(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("feat/my-change", text: $ticket.branch)
                .textFieldStyle(.plain)
                .font(.ui(size: Theme.TypeScale.meta, design: .monospaced))
                .focused($focus, equals: .branch)
                .frame(width: 230)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .flatField(focused: focus == .branch)
            Button {
                model.remove(ticket.id)
            } label: {
                Image(benchSymbol: "xmark")
                    .font(.ui(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .foregroundStyle(.secondary)
            .help("Remove ticket")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(needsProject ? ActivityBackground.waiting.opacity(0.14) : Color.primary.opacity(0.045))
    }

    private var project: Project? {
        ticket.projectID.flatMap { id in store.projects.first { $0.id == id } }
    }

    private var name: String? {
        ticket.projectID.flatMap { id in model.projects.first { $0.id == id }?.name }
    }

    @ViewBuilder private var icon: some View {
        if let project {
            ProjectIcon(project: project, image: icons.image(for: project), size: 18)
        } else {
            UnassignedProjectIcon(size: 18, color: ActivityBackground.waiting)
        }
    }
}

#if DEBUG
/// The Tickets page and its check sheet with sample tickets for your real
/// projects, drawn to PNGs in light and dark.
/// BENCH_RENDER_PICKUP_SHEET=<folder>.
enum TicketsPagePreview {
    static func render(to folder: URL) {
        _ = NSApplication.shared
        let store = AppStore()
        let terminals = TerminalManager(store: store)
        let icons = ProjectIcons()
        let roots = store.projects.filter { !$0.isWorktree }
        roots.forEach(icons.reload)
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let stateColors = ["In Progress": "#f2c94c", "In Review": "#0f783c", "Todo": "#e2e2e2", "Backlog": "#bec2c8"]
        let stateTypes = ["In Progress": "started", "In Review": "started", "Todo": "unstarted", "Backlog": "backlog"]
        let labelColors = ["Bug": "#eb5757", "Feature": "#bb87fc", "Improvement": "#4ea7fc", "Sidebar": "#26b5ce"]
        func issue(_ id: String, _ title: String, _ state: String, team: String, project: String? = nil, labels: [String] = [],
                   priority: Int = 0, daysAgo: Double = 1) -> LinearIssue {
            let slug = title.lowercased().split(separator: " ").prefix(5).joined(separator: "-")
            return LinearIssue(identifier: id, title: title, url: URL(string: "https://linear.app/acme/issue/\(id)")!,
                               branchName: "matt/\(id.lowercased())-\(slug)", priority: priority, state: state,
                               stateType: stateTypes[state] ?? "unstarted", teamKey: String(id.prefix(3)), teamName: team,
                               project: project, labels: labels, stateColor: stateColors[state],
                               labelColors: labelColors.filter { labels.contains($0.key) },
                               updated: Date().addingTimeInterval(-86400 * daysAgo))
        }
        let issues = [
            issue("ENG-412", "Sidebar flickers on wake", "In Progress", team: "Engineering", project: "Mac app", labels: ["Bug", "Sidebar"], priority: 2, daysAgo: 0),
            issue("ENG-421", "Show how long each agent has been working", "In Review", team: "Engineering", project: "Mac app", labels: ["Improvement"], priority: 3),
            issue("ENG-418", "Remember the window size per project", "Todo", team: "Engineering", project: "Mac app", labels: ["Feature"], priority: 3, daysAgo: 2),
            issue("MOB-7", "Add a dark mode toggle", "Todo", team: "Mobile", daysAgo: 3),
            issue("ENG-425", "Command bar should remember the last few things you ran", "Todo", team: "Engineering", project: "Mac app", labels: ["Feature"], priority: 4, daysAgo: 5),
            issue("WEB-31", "Pricing page shows the wrong currency", "Backlog", team: "Website", project: "Marketing site", labels: ["Bug"], priority: 1, daysAgo: 9),
            issue("MOB-12", "Pull to refresh on the projects list", "Backlog", team: "Mobile", labels: ["Improvement"], daysAgo: 20),
        ]
        func sample(_ step: PickUpTicketsModel.Step, connected: Bool = true, chosen: Set<String> = ["ENG-418", "MOB-7"],
                    scope: LinearScope = .assigned) -> PickUpTicketsModel {
            let model = PickUpTicketsModel(scope: scope)
            model.isLoading = false
            model.teams = [LinearTeam(key: "ENG", name: "Engineering"), LinearTeam(key: "MOB", name: "Mobile")]
            model.isConnected = connected
            model.projects = TaskSplitter.projects(in: store)
            model.issues = connected ? issues : []
            model.running = ["ENG-412": UUID()]
            model.chosen = chosen
            model.step = step
            model.tickets = [
                PickupTicket(issue: issues[2], projectID: roots.first?.id, more: "Start with a failing test."),
                PickupTicket(issue: issues[3], projectID: roots.dropFirst().first?.id, branch: "feat/dark-toggle"),
                PickupTicket(issue: issues[5], unsure: "Could be the website or the docs site."),
            ]
            return model
        }
        func draw(_ view: some View, size: NSSize?, to name: String) {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: view.environment(store).environment(terminals).environment(icons)
                    .background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size ?? NSSize(width: 620, height: 900)),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                for pause in [1.0, 0.5] {
                    host.setFrameSize(size ?? host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(pause))
                }
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
        let page = NSSize(width: 980, height: 620)
        draw(TicketsPage(model: sample(.choose)), size: page, to: "tickets-page")
        draw(TicketsPage(model: sample(.choose, chosen: [])), size: NSSize(width: 620, height: 620), to: "tickets-narrow")
        draw(TicketsPage(model: sample(.matching)), size: page, to: "tickets-matching")
        draw(TicketsPage(model: sample(.choose, connected: false)), size: page, to: "tickets-connect")
        // A team's list, where each ticket says who has it.
        let team = sample(.choose, chosen: ["ENG-418"], scope: .team(key: "ENG", name: "Engineering"))
        let names: [String?] = ["Matt", nil, "Sarah Lee", nil, "Dev Patel", "Matt", nil]
        team.issues = zip(issues, names + Array(repeating: nil, count: issues.count)).map { issue, name in
            var issue = issue
            issue.assignee = name
            issue.isMine = name == "Matt"
            return issue
        }
        team.hasMore = true
        team.tickets = [PickupTicket(issue: team.issues[2], projectID: roots.first?.id),
                        PickupTicket(issue: team.issues[1], projectID: roots.first?.id)]
        draw(TicketsPage(model: team), size: page, to: "tickets-team")
        team.step = .review
        draw(TicketReviewSheet(model: team), size: nil, to: "tickets-team-review")
        draw(TicketReviewSheet(model: sample(.review)), size: nil, to: "tickets-review")
    }
}
#endif
