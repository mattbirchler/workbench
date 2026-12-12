import BenchKit
import SwiftUI

/// Linear tickets, filling the main area and laid out the way Linear
/// lists them: under their statuses, one line each, with priority, labels
/// and project. A menu by the title chooses whose: yours, the ones nobody
/// has taken, or a whole team's, and another puts the newest first in one
/// list instead. Tick the ones to work on and a bar offers to pick them
/// up; a ticket that already has an agent takes you to it instead. A
/// ticket's name opens it in Linear.
struct TicketsPage: View {
    @Environment(AppStore.self) private var store
    @State private var model: PickUpTicketsModel
    /// Statuses whose tickets are folded away, by group id.
    @State private var folded: Set<String> = []
    @State private var linear = LinearAccount.shared
    @FocusState private var searchFocused: Bool

    init(model: PickUpTicketsModel = PickUpTicketsModel()) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, TicketsLayout.margin)
                .padding(.top, 22)
                .padding(.bottom, 14)
            if let problem = model.loadProblem, !model.issues.isEmpty {
                // The list is the last one Linear gave.
                Text(problem)
                    .font(.ui(size: 12))
                    .foregroundStyle(Theme.Status.failed)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, TicketsLayout.margin)
                    .padding(.bottom, 10)
            }
            Rectangle().fill(Theme.Fill.hairline).frame(height: 1)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TerminalTheme.shared.canvas)
        .overlay(alignment: .bottom) { actionBar }
        .animation(Theme.Motion.state, value: model.chosenIssues.isEmpty)
        .navigationTitle("Tickets")
        .sheet(isPresented: Binding(
            get: { model.isReviewing },
            set: { if !$0 { model.chooseAgain() } }
        )) {
            TicketReviewSheet(model: model)
        }
        .task {
            // A model handed in ready-made, as previews do, is left alone.
            guard model.isLoading else { return }
            await model.load(from: store)
        }
        // An agent's worktree coming or going changes which tickets are taken.
        .onChange(of: store.projects.map(\.id)) { model.refreshRunning(store: store) }
        .onChange(of: linear.isConnected) { Task { await model.load(from: store) } }
        .onDisappear { model.cancel() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Tickets")
                    .font(.ui(size: Theme.TypeScale.page, weight: .semibold))
                    .fixedSize()
                if model.isConnected { scopeMenu }
                Text(subtitle)
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if model.isConnected {
                sortMenu
                if model.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await model.load(from: store) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.ui(size: 12, weight: .medium))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .foregroundStyle(.secondary)
                    .help("Ask Linear again")
                    .accessibilityLabel("Refresh")
                }
                searchField
            }
        }
    }

    private var subtitle: String {
        guard model.isConnected else { return "Linear" }
        let count = model.issues.count
        if count == 0 { return "" }
        if model.hasMore { return model.sort == .newest ? "The \(count) newest" : "The \(count) changed most recently" }
        return count == 1 ? "1 ticket" : "\(count) tickets"
    }

    /// Whose tickets the list shows: yours, nobody's, or a team's.
    private var scopeMenu: some View {
        Menu {
            ForEach(model.scopes, id: \.id) { scope in
                // Teams sit under a line of their own.
                if scope.id == model.scopes.dropFirst(2).first?.id { Divider() }
                Button {
                    model.setScope(scope, store: store)
                } label: {
                    if scope == model.scope {
                        Label(scope.title, systemImage: "checkmark")
                    } else {
                        Text(scope.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.scope.title)
                    .font(.ui(size: 13, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.ui(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.step != .choose)
        .help("Choose whose tickets to show")
        .accessibilityLabel("Showing")
        .accessibilityValue(model.scope.title)
    }

    /// How the list is ordered: under statuses, or the newest first.
    private var sortMenu: some View {
        Menu {
            ForEach(LinearSort.allCases, id: \.self) { sort in
                Button {
                    model.setSort(sort, store: store)
                } label: {
                    if sort == model.sort {
                        Label(sort.title, systemImage: "checkmark")
                    } else {
                        Text(sort.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.ui(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(model.sort.title)
                    .font(.ui(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.step != .choose)
        .help("Choose how the tickets are ordered")
        .accessibilityLabel("Sort")
        .accessibilityValue(model.sort.title)
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.ui(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Filter by title, ticket or label", text: $model.search)
                .textFieldStyle(.plain)
                .font(.ui(size: 12))
                .focused($searchFocused)
                .onExitCommand {
                    model.search = ""
                    searchFocused = false
                }
            if !model.search.isEmpty {
                Button {
                    model.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.ui(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 230, height: 26)
        .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .strokeBorder(Color.primary.opacity(searchFocused ? 0.3 : 0.08)))
        .disabled(model.step == .matching)
    }

    // MARK: List

    @ViewBuilder private var content: some View {
        if !model.isConnected {
            TicketsNote(symbol: "ticket", title: "Connect Linear",
                        message: "See the tickets assigned to you here and start agents on them. It takes a personal API key with Read access.",
                        actionTitle: "Open Settings") { store.settingsSection = .integrations }
        } else if model.issues.isEmpty {
            if let problem = model.loadProblem {
                TicketsNote(symbol: "exclamationmark.triangle", title: "Couldn't Ask Linear", message: problem,
                            actionTitle: "Try Again") { Task { await model.load(from: store) } }
            } else if model.isLoading {
                TicketsNote(symbol: nil, title: "Asking Linear…", message: "")
            } else {
                TicketsNote(symbol: "checkmark.circle", title: emptyTitle, message: emptyMessage)
            }
        } else if model.shown.isEmpty {
            TicketsNote(symbol: "magnifyingglass", title: "No Matches", message: "Nothing matches “\(model.search)”.")
        } else {
            let shown = model.shown
            // The widest ticket name, so every row's title starts in line.
            let widest = shown.map(\.identifier).max { $0.count < $1.count } ?? ""
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    if model.sort == .newest {
                        // One list, whatever the status: each row's circle says which.
                        ForEach(shown) { row($0, widest: widest) }
                    } else {
                        ForEach(LinearIssue.grouped(shown)) { group in
                            Section {
                                Fold(isOpen: !folded.contains(group.id)) {
                                    VStack(spacing: 0) {
                                        ForEach(group.issues) { row($0, widest: widest) }
                                    }
                                }
                            } header: {
                                TicketGroupHeader(group: group, isFolded: folded.contains(group.id)) {
                                    if !folded.insert(group.id).inserted { folded.remove(group.id) }
                                }
                            }
                        }
                    }
                }
                // Room for the bar, so it never sits on the last ticket.
                .padding(.bottom, 76)
            }
            .disabled(model.step == .matching)
        }
    }

    private func row(_ issue: LinearIssue, widest: String) -> some View {
        TicketRow(issue: issue, widest: widest, showsAssignee: model.scope != .assigned,
                  showsCreated: model.sort == .newest,
                  isChosen: model.chosen.contains(issue.identifier),
                  isRunning: model.running[issue.identifier] != nil,
                  toggle: { model.toggle(issue) },
                  open: { open(issue) })
    }

    private var emptyTitle: String {
        switch model.scope {
        case .assigned: "Nothing Assigned to You"
        case .unassigned: "Nothing Unassigned"
        case .team(_, let name): "Nothing Open in \(name)"
        }
    }

    private var emptyMessage: String {
        switch model.scope {
        case .assigned: "Tickets assigned to you in Linear show up here once they're in the backlog, to do or in progress."
        case .unassigned: "Tickets nobody has taken in your Linear teams show up here once they're in the backlog, to do or in progress."
        case .team: "This team's tickets show up here once they're in the backlog, to do or in progress."
        }
    }

    /// Goes to the agent already working on a ticket.
    private func open(_ issue: LinearIssue) {
        guard let id = model.running[issue.identifier] else { return }
        store.openFromCommandBar(id)
    }

    // MARK: Picking up

    /// Floats over the bottom of the list once something is ticked, the
    /// way Linear's does when you select issues.
    @ViewBuilder private var actionBar: some View {
        let count = model.chosenIssues.count
        if model.isConnected, count > 0 {
            HStack(spacing: 10) {
                if model.step == .matching {
                    ProgressView().controlSize(.small)
                    Text("Matching tickets to your projects…")
                        .font(.ui(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                } else {
                    Text(count == 1 ? "1 selected" : "\(count) selected")
                        .font(.ui(size: 12, weight: .semibold).monospacedDigit())
                        .rolls(with: count)
                    Button {
                        model.clearChosen()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.ui(size: 9, weight: .bold))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .foregroundStyle(.secondary)
                    .help("Clear the selection")
                    .accessibilityLabel("Clear Selection")
                    Rectangle().fill(Theme.Fill.hairline).frame(width: 1, height: 16)
                    Button(count == 1 ? "Pick Up 1 Ticket" : "Pick Up \(count) Tickets") { model.match(store: store) }
                        .buttonStyle(.prominent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Check each ticket's project and branch, then start agents (⌘↩)")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(height: 40)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .padding(.bottom, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private enum TicketsLayout {
    /// The page's side margin, which the rows' contents keep too.
    static let margin: CGFloat = 28
    static let rowHeight: CGFloat = 38
}

/// A status's heading: its circle, its name and how many tickets are in
/// it. A click folds the tickets away.
private struct TicketGroupHeader: View {
    let group: LinearIssueGroup
    let isFolded: Bool
    let toggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 9) {
                Image(systemName: "chevron.right")
                    .font(.ui(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .frame(width: 14)
                    .opacity(isHovering || isFolded ? 1 : 0)
                LinearStatusIcon(state: group.state, type: group.stateType, hex: group.stateColor)
                Text(group.state.isEmpty ? "No Status" : group.state)
                    .font(.ui(size: 13, weight: .semibold))
                Text("\(group.issues.count)")
                    .font(.ui(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.leading, TicketsLayout.margin - 23)
            .padding(.trailing, TicketsLayout.margin)
            .frame(height: 34)
            // Opaque, so rows passing under a pinned heading don't show through.
            .background(TerminalTheme.shared.canvas)
            .background(Theme.Fill.subtle)
            .overlay(Theme.Fill.subtle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isFolded)
        .accessibilityLabel("\(group.state), \(group.issues.count)")
        .accessibilityHint(isFolded ? "Shows these tickets" : "Hides these tickets")
        .accessibilityAddTraits(.isHeader)
    }
}

/// One ticket on one line, in Linear's order: a tick, priority, the
/// ticket's name, its status, the title, then labels, project and when it
/// last changed (or, in a list with the newest first, when it was made).
/// A ticket with an agent shows that instead of a tick, and a click goes
/// to the agent. A click on the ticket's name opens it in Linear.
private struct TicketRow: View {
    let issue: LinearIssue
    /// The widest ticket name in the list.
    let widest: String
    /// True in a list that isn't only yours, where who has it matters.
    var showsAssignee = false
    /// True to date each ticket by when it was made, not when it changed.
    var showsCreated = false
    let isChosen: Bool
    let isRunning: Bool
    let toggle: () -> Void
    let open: () -> Void
    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        // Not a button itself, so the ticket's name can be one inside it.
        HStack(spacing: 10) {
            tick
            LinearPriorityIcon(priority: issue.priority)
                .help(issue.priorityName.map { "\($0) priority" } ?? "No priority")
            TicketLink(issue: issue, widest: widest)
            LinearStatusIcon(state: issue.state, type: issue.stateType, hex: issue.stateColor)
                .help(issue.state)
            Text(issue.title)
                .font(.ui(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if isRunning {
                HStack(spacing: 5) {
                    Circle().fill(Theme.Status.working).frame(width: 6, height: 6)
                    Text("Agent on it")
                        .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                        .foregroundStyle(Theme.Status.working)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Theme.Status.fill(Theme.Status.working)))
                .fixedSize()
            }
            // As much as fits beside the title: labels go first.
            ViewThatFits(in: .horizontal) {
                details(labels: 3, project: true)
                details(labels: 1, project: true)
                details(labels: 0, project: true)
                details(labels: 0, project: false)
            }
        }
        .padding(.leading, TicketsLayout.margin - 24)
        .padding(.trailing, TicketsLayout.margin)
        .frame(height: TicketsLayout.rowHeight)
        .background(isChosen ? Theme.Fill.selected : isPressed ? Theme.Fill.pressed : isHovering ? Theme.Fill.hover : Color.clear)
        .pressAnimation(isPressed)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Fill.hairline).frame(height: 1).padding(.leading, TicketsLayout.margin)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: isRunning ? open : toggle)
        .onPressing { isPressed = $0 }
        .onHover { isHovering = $0 }
        .help(isRunning ? "Go to the agent working on \(issue.identifier)" : "")
        .contextMenu {
            if isRunning {
                Button("Go to Agent", action: open)
                Divider()
            }
            Button("Open in Linear") { NSWorkspace.shared.open(issue.url) }
            Divider()
            Button("Copy Ticket ID") { Toasts.shared.copy(issue.identifier, saying: "Ticket ID copied") }
            Button("Copy Link") { Toasts.shared.copy(issue.url.absoluteString, saying: "Link copied", symbol: "link") }
            Button("Copy Branch Name") { Toasts.shared.copy(issue.branchName, saying: "Branch name copied") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(issue.identifier), \(issue.title), \(issue.summaryLine)\(assigneeWords)"))
        .accessibilityValue(isRunning ? "Agent on it" : isChosen ? "Selected" : "Not selected")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, isRunning ? open : toggle)
        .accessibilityAction(named: "Open in Linear") { NSWorkspace.shared.open(issue.url) }
    }

    /// Linear's checkbox: there when the pointer is on the row or the
    /// ticket is ticked, out of the way otherwise.
    private var tick: some View {
        ZStack {
            if isChosen {
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Theme.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .heavy))
                    .foregroundStyle(Theme.onAccent)
            } else {
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.2)
                    .opacity(isHovering && !isRunning ? 1 : 0)
            }
        }
        .frame(width: 14, height: 14)
    }

    private func details(labels count: Int, project: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(issue.labels.prefix(count), id: \.self) { label in
                LinearPill(text: label, dot: issue.labelColor(label))
            }
            if count > 0, issue.labels.count > count {
                LinearPill(text: "+\(issue.labels.count - count)")
                    .help(issue.labels.dropFirst(count).joined(separator: ", "))
            }
            if project, let name = issue.project {
                LinearPill(text: name, symbol: "hexagon")
            }
            if showsAssignee, let name = issue.assignee {
                LinearPill(text: issue.isMine == true ? "You" : name, symbol: "person.fill")
                    .help(issue.isMine == true ? "Assigned to you" : "Assigned to \(name)")
            }
            if let date = showsCreated ? issue.created : issue.updated {
                Text(date.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.ui(size: Theme.TypeScale.meta).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
                    .help("\(showsCreated ? "Created" : "Updated") \(date.formatted(date: .abbreviated, time: .shortened))")
            }
        }
        .fixedSize()
    }

    /// Who has it, for VoiceOver, in a list where that's shown.
    private var assigneeWords: String {
        guard showsAssignee else { return "" }
        if issue.isMine == true { return ", assigned to you" }
        return issue.assignee.map { ", assigned to \($0)" } ?? ", unassigned"
    }
}

/// A ticket's name in its row, which opens the ticket in Linear. Every
/// row's is as wide as the widest, so the titles start in line.
private struct TicketLink: View {
    let issue: LinearIssue
    let widest: String
    @State private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(issue.url)
        } label: {
            Text(verbatim: widest)
                .hidden()
                .overlay(alignment: .leading) {
                    Text(verbatim: issue.identifier)
                        .foregroundStyle(isHovering ? .primary : .secondary)
                        .underline(isHovering)
                }
                .font(.ui(size: 12).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                // The row's full height, so it's easy to hit.
                .frame(height: TicketsLayout.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help("Open \(issue.identifier) in Linear")
    }
}

/// What the page says when there's no list: a mark, a line or two, and
/// sometimes something to do about it.
private struct TicketsNote: View {
    let symbol: String?
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 2)
            } else {
                ProgressView().controlSize(.small).padding(.bottom, 2)
            }
            Text(title)
                .font(.ui(size: 17, weight: .semibold))
            if !message.isEmpty {
                Text(message)
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    // No fixedSize here: a message that wrapped, held at its
                    // full height, left the window drawing nothing but this
                    // note, so the sidebar and its way out were gone (BIR-695).
                    .frame(maxWidth: 380)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.prominent)
                    .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
