import BenchKit
import SwiftUI

/// Pick up your Linear tickets from the phone. The Mac lists the tickets
/// assigned to you and works out which project each belongs to, you check
/// them here, then the Mac starts an agent for each on the branch Linear
/// suggests. Nothing is ever changed in Linear.
struct PickUpTicketsView: View {
    @Environment(CompanionClient.self) private var client
    @Environment(\.dismiss) private var dismiss

    private enum Step { case choose, matching, review, starting }

    @State private var step = Step.choose
    @State private var chosen: Set<String> = []
    @State private var tickets: [PickupTicket] = []
    @State private var projects: [SplitProject] = []
    @State private var existing: [UUID: Set<String>] = [:]
    @State private var startFailures: [String: String] = [:]
    /// Why the last step didn't go, when the phone found out on its own.
    @State private var problem: String?

    /// Whose tickets the list shows. It's remembered between launches.
    @State private var scope = PickUpTicketsView.savedScope
    @State private var search = ""

    private static let scopeKey = "linearTicketsScope"

    private static var savedScope: LinearScope {
        UserDefaults.standard.data(forKey: scopeKey).flatMap { try? JSONDecoder().decode(LinearScope.self, from: $0) } ?? .assigned
    }

    /// The scope in use: always your own on a Mac that lists nothing else.
    private var showing: LinearScope { client.canScopeTickets ? scope : .assigned }

    /// The Mac's list, once it's the one for the scope showing.
    private var list: LinearTicketList? {
        guard let list = client.linearTickets, (list.scope ?? .assigned) == showing else { return nil }
        return list
    }

    /// The teams for the menu. They come with every list, so the last
    /// answer's will do while the next loads.
    private var teams: [LinearTeam] { client.linearTickets?.teams ?? [] }

    private var shown: [LinearIssue] { (list?.issues ?? []).filter { $0.matches(search) } }

    private func setScope(_ new: LinearScope) {
        guard new != scope, step == .choose else { return }
        scope = new
        if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.scopeKey) }
        chosen = []
        search = ""
        problem = nil
        client.loadLinearTickets(scope: new)
    }
    private var running: [String: UUID] { list?.running ?? [:] }

    /// The ticked tickets, in the list's order.
    private var chosenIssues: [LinearIssue] {
        (list?.issues ?? []).filter { chosen.contains($0.identifier) && running[$0.identifier] == nil }
    }

    private var problems: [String: String] {
        LinearPickup.problems(tickets, existing: existing, names: Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) }))
    }

    private var canStart: Bool { !tickets.isEmpty && problems.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case .choose, .matching: choose
                    case .review, .starting: review
                    }
                }
                .padding(16)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(PhoneTheme.canvas)
            .navigationTitle("Pick Up Tickets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(step == .starting)
                }
            }
            .interactiveDismissDisabled(step == .starting)
        }
        .onAppear { client.loadLinearTickets(scope: showing) }
        .onDisappear { client.clearTicketPickup() }
        .onChange(of: client.ticketMatch) { _, result in
            guard step == .matching, let result else { return }
            tickets = result.tickets
            projects = result.projects
            existing = result.existingBranches.mapValues(Set.init)
            startFailures = [:]
            problem = tickets.isEmpty ? "Those tickets aren't in your list any more. Choose again." : nil
            step = tickets.isEmpty ? .choose : .review
        }
        .onChange(of: client.ticketStartFailures) { _, failures in
            guard step == .starting, let failures else { return }
            if failures.isEmpty {
                dismiss()
            } else {
                tickets.removeAll { failures[$0.id] == nil }
                startFailures = failures
                step = .review
            }
        }
        .onChange(of: client.lastProblem) { _, said in
            // The Mac couldn't take the request at all.
            guard let said else { return }
            if step == .matching { problem = said; step = .choose }
            if step == .starting { step = .review }
        }
        .onChange(of: client.status) { _, status in
            guard status != .connected else { return }
            // The answer isn't coming: an unanswered step would lock the sheet.
            if step == .matching { problem = "Lost the Mac while matching. Try again."; step = .choose }
            if step == .starting { problem = "Lost the Mac while starting. Check Workbench before trying again."; step = .review }
        }
        // Any edit makes a ticket's last start error out of date.
        .onChange(of: tickets) { old, new in
            for ticket in new where old.first(where: { $0.id == ticket.id }) != ticket { startFailures[ticket.id] = nil }
        }
        #if DEBUG
        // For testing without tapping: BENCH_PICK_UP=<identifiers, comma
        // separated> ticks those tickets once the list is in,
        // BENCH_PICK_UP_AUTO=match asks the Mac to match them, and =start
        // also starts the agents once the match is back.
        .task {
            let env = ProcessInfo.processInfo.environment
            guard let wanted = env["BENCH_PICK_UP"] else { return }
            while list == nil { try? await Task.sleep(for: .seconds(0.3)) }
            chosen = Set(wanted.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            guard let auto = env["BENCH_PICK_UP_AUTO"] else { return }
            try? await Task.sleep(for: .seconds(1))
            match()
            guard auto == "start" else { return }
            while step == .matching { try? await Task.sleep(for: .seconds(0.5)) }
            guard step == .review, canStart else { return }
            try? await Task.sleep(for: .seconds(2))
            start()
        }
        #endif
    }

    // MARK: Choose

    @ViewBuilder private var choose: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Which tickets?")
                .font(.title3.weight(.semibold))
                .foregroundStyle(PhoneTheme.ink)
            Text(Self.explanation(showing))
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }

        if client.canScopeTickets {
            scopeMenu
                .disabled(step == .matching)
        }

        if let list {
            if list.issues.isEmpty {
                note(list.problem ?? Self.emptyNote(showing))
            } else {
                // A team's list can run to hundreds.
                if list.issues.count > 8 { searchField }
                if shown.isEmpty {
                    note("No tickets match \u{201C}\(search.trimmingCharacters(in: .whitespaces))\u{201D}.")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, issue in
                            if index > 0 { Divider().padding(.leading, 46) }
                            TicketChoiceRow(issue: issue, isChosen: chosen.contains(issue.identifier),
                                            isRunning: running[issue.identifier] != nil,
                                            // Your own list doesn't need to say whose each is.
                                            owner: showing == .assigned ? nil : Self.owner(of: issue)) {
                                if !chosen.insert(issue.identifier).inserted { chosen.remove(issue.identifier) }
                            }
                        }
                    }
                    .flatCard(outline: PhoneTheme.hairline)
                    .disabled(step == .matching)
                }
                if list.hasMore == true {
                    Text("Linear has more tickets here than this list holds. These are the ones touched most recently.")
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let said = list.problem {
                    // The list is the last one the Mac had.
                    Text(said)
                        .font(.subheadline)
                        .foregroundStyle(PhoneTheme.error)
                }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("Asking Linear…")
                    .font(.subheadline)
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 90)
        }

        if let problem, step == .choose {
            Text(problem)
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.error)
        }

        Button(action: match) {
            HStack(spacing: 8) {
                if step == .matching { ProgressView() }
                Text(step == .matching ? "Matching projects…" : continueTitle)
            }
        }
        .buttonStyle(.phonePrimary)
        .disabled(step == .matching || chosenIssues.isEmpty)
    }

    /// Whose tickets to show: yours, nobody's, or a whole team's.
    private var scopeMenu: some View {
        Menu {
            Picker("Tickets", selection: Binding(get: { showing }, set: { setScope($0) })) {
                ForEach(LinearTicketList.scopes(teams: teams, showing: showing), id: \.id) { scope in
                    Text(scope.title).tag(scope)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(benchSymbol: Self.symbol(showing))
                    .font(.subheadline)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .frame(width: 22)
                Text(showing.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(benchSymbol: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .flatCard(outline: PhoneTheme.hairline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Whose tickets")
        .accessibilityValue(showing.title)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(benchSymbol: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.inkMuted)
            TextField("Search tickets", text: $search)
                .foregroundStyle(PhoneTheme.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(benchSymbol: "xmark.circle.fill")
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .touchArea(horizontal: 8, vertical: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .flatCard(outline: PhoneTheme.hairline)
    }

    private static func symbol(_ scope: LinearScope) -> String {
        switch scope {
        case .assigned: "person.crop.circle"
        case .unassigned: "person.crop.circle.dashed"
        case .team, .all: "person.2"
        }
    }

    static func explanation(_ scope: LinearScope) -> String {
        let check = " You'll check each one's project and branch before anything starts."
        switch scope {
        case .assigned: return "These are the Linear tickets assigned to you." + check
        case .unassigned: return "These are the open tickets nobody has taken, in the teams you're on." + check
        case .team(_, let name): return "These are the open tickets in \(name), whoever has them." + check
        case .all: return "These are the open tickets in the teams you're on, whoever has them." + check
        }
    }

    static func emptyNote(_ scope: LinearScope) -> String {
        switch scope {
        case .assigned: "Nothing assigned to you in Linear right now."
        case .unassigned: "Every open ticket in your teams has someone on it."
        case .team(_, let name): "\(name) has no open tickets."
        case .all: "Your teams have no open tickets."
        }
    }

    /// "You", a teammate's name, or "Unassigned", for a list that isn't
    /// only yours.
    static func owner(of issue: LinearIssue) -> String {
        if issue.isMine == true { return "You" }
        return issue.assignee ?? "Unassigned"
    }

    private var continueTitle: String {
        switch chosenIssues.count {
        case 0: "Continue"
        case 1: "Continue with 1 Ticket"
        case let count: "Continue with \(count) Tickets"
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(PhoneTheme.inkMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 90)
    }

    private func match() {
        let picked = chosenIssues.map(\.identifier)
        guard !picked.isEmpty else { return }
        problem = nil
        step = .matching
        client.matchTickets(picked, scope: showing)
    }

    // MARK: Review

    @ViewBuilder private var review: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tickets.count == 1 ? "1 ticket" : "\(tickets.count) tickets")
                .font(.title3.weight(.semibold))
                .foregroundStyle(PhoneTheme.ink)
            Text("Each gets its own worktree and agent tab on the Mac, on the branch Linear suggests. The agent reads the ticket from a file the Mac saves for it.")
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }

        ForEach($tickets) { $ticket in
            TicketCard(ticket: $ticket, projects: projects, snapshot: client.snapshot, icons: client.icons,
                       problem: problems[ticket.id], startFailure: startFailures[ticket.id]) {
                withAnimation(.snappy) {
                    tickets.removeAll { $0.id == ticket.id }
                    chosen.remove(ticket.id)
                    startFailures[ticket.id] = nil
                    if tickets.isEmpty { step = .choose }
                }
            }
            .disabled(step == .starting)
        }

        Button { step = .choose } label: {
            Text("Choose Different Tickets")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PhoneTheme.inkMuted)
                .touchArea(vertical: 12)
        }
        .buttonStyle(.plain)
        .disabled(step == .starting)

        if let said = problem ?? client.lastProblem, step == .review {
            Text(said)
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.error)
        }

        Button(action: start) {
            HStack(spacing: 8) {
                if step == .starting { ProgressView() }
                Text(tickets.count == 1 ? "Start 1 Agent" : "Start \(tickets.count) Agents")
            }
        }
        .buttonStyle(.phonePrimary)
        .disabled(step == .starting || !canStart)
    }

    private func start() {
        startFailures = [:]
        problem = nil
        step = .starting
        client.startTickets(tickets, scope: showing)
    }
}

/// One of your tickets in the list, with a tick to pick it up. A ticket
/// that already has an agent on the Mac can't be picked again.
private struct TicketChoiceRow: View {
    let issue: LinearIssue
    let isChosen: Bool
    let isRunning: Bool
    /// Who has it, in a list that isn't only yours.
    var owner: String?
    let toggle: () -> Void

    private var detail: String {
        if isRunning { return "Agent running" }
        return ([owner].compactMap { $0 } + [issue.summaryLine]).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(benchSymbol: isRunning ? "circle.dashed" : isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChosen && !isRunning ? PhoneTheme.accent : PhoneTheme.inkMuted.opacity(0.6))
                VStack(alignment: .leading, spacing: 3) {
                    Text(issue.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PhoneTheme.ink)
                        .multilineTextAlignment(.leading)
                    Text(verbatim: issue.identifier + " · " + detail)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
        .opacity(isRunning ? 0.6 : 1)
        .accessibilityLabel(Text(verbatim: ["\(issue.identifier), \(issue.title), \(issue.state)", owner].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(isRunning ? "Agent running" : isChosen ? "Chosen" : "Not chosen")
    }
}

/// One ticket about to start: a header with its project, the ticket to
/// read, room to add something for the agent, then its branch. The
/// ticket's own words aren't editable. The agent gets them as written.
private struct TicketCard: View {
    @Binding var ticket: PickupTicket
    let projects: [SplitProject]
    let snapshot: ProjectsSnapshot?
    let icons: [UUID: Data]
    let problem: String?
    let startFailure: String?
    let remove: () -> Void
    @FocusState private var focus: Field?

    private enum Field { case branch, more }

    var body: some View {
        let needsProject = ticket.projectID == nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                projectMenu(needsProject: needsProject)
                Spacer(minLength: 8)
                Button(action: remove) {
                    Image(benchSymbol: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .frame(width: 32, height: 32)
                        .touchArea(horizontal: 6, vertical: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove ticket")
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(needsProject ? PhoneTheme.waiting.opacity(0.14) : PhoneTheme.raised)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if needsProject, let unsure = ticket.unsure, !unsure.isEmpty {
                    Text(unsure)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.waiting)
                }
                // A ticket with no project says so in its amber header.
                ForEach([needsProject ? nil : problem, startFailure].compactMap { $0 }, id: \.self) { line in
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.error)
                }
                if !needsProject, problem == nil, !LinearTask.branchKeepsLink(ticket.branch, to: ticket.issue) {
                    Text(LinearTask.unlinkedWarning(for: ticket.issue))
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.waiting)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.issue.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PhoneTheme.ink)
                    Text(verbatim: ticket.issue.identifier + " · " + ticket.issue.summaryLine)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
                TextField("Anything to add for the agent? (optional)", text: $ticket.more, axis: .vertical)
                    .lineLimit(1...)
                    .foregroundStyle(PhoneTheme.ink)
                    .focused($focus, equals: .more)
                branchField
            }
            .padding(12)
        }
        .flatCard(outline: needsProject ? PhoneTheme.waiting.opacity(0.5)
                  : focus != nil ? PhoneTheme.ink.opacity(0.35) : PhoneTheme.hairline,
                  width: focus != nil ? 1.5 : 1)
        .animation(.easeOut(duration: 0.12), value: focus)
    }

    private func projectMenu(needsProject: Bool) -> some View {
        Menu {
            Picker("Project", selection: Binding(
                get: { ticket.projectID },
                set: { ticket.projectID = $0; ticket.unsure = nil }
            )) {
                ForEach(projects, id: \.id) { project in
                    Text(project.name).tag(UUID?.some(project.id))
                }
            }
        } label: {
            HStack(spacing: 8) {
                if let project {
                    CompanionProjectIcon(project: project, icon: icons[project.id], size: 22)
                } else {
                    UnassignedProjectIcon(size: 22, color: PhoneTheme.waiting)
                }
                Text(name ?? "Which project?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(needsProject ? PhoneTheme.waiting : PhoneTheme.ink)
                    .lineLimit(1)
                Image(benchSymbol: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var branchField: some View {
        HStack(spacing: 6) {
            Image(benchSymbol: "arrow.triangle.branch")
                .font(.caption)
                .foregroundStyle(PhoneTheme.inkMuted)
            TextField("feat/my-change", text: $ticket.branch)
                .font(.footnote.monospaced())
                .foregroundStyle(PhoneTheme.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .branch)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(PhoneTheme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focus == .branch ? PhoneTheme.ink.opacity(0.3) : PhoneTheme.hairline))
    }

    private var project: CompanionProject? {
        ticket.projectID.flatMap { id in snapshot?.projects.first { $0.id == id } }
    }

    private var name: String? {
        ticket.projectID.flatMap { id in projects.first { $0.id == id }?.name ?? project?.name }
    }
}
