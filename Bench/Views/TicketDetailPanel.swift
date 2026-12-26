import BenchKit
import SwiftUI

/// A ticket's details beside the Linear tab's board or list: its title,
/// what Linear knows about it (status, priority and who has it, each a
/// menu that changes it in Linear), its description and comments, and a
/// box to add a comment. A button starts an agent on it, or goes to the
/// one already on it.
struct TicketDetailPanel: View {
    @Environment(AppStore.self) private var store
    let model: PickUpTicketsModel
    @State private var comment = ""
    @State private var isSending = false
    @FocusState private var commentFocused: Bool

    var body: some View {
        if let ticket = model.detail {
            VStack(spacing: 0) {
                header(ticket.issue)
                Rectangle().fill(Theme.Fill.hairline).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(ticket.issue.title)
                            .font(.ui(size: 17, weight: .semibold))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        properties(ticket.issue)
                        agentButton(ticket.issue)
                        Rectangle().fill(Theme.Fill.hairline).frame(height: 1)
                        description(ticket)
                        comments(ticket)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(Theme.Fill.hairline).frame(height: 1)
                composer(ticket.issue)
            }
            .background(TerminalTheme.shared.canvas)
            .id(ticket.issue.identifier)
        }
    }

    // MARK: Header

    private func header(_ issue: LinearIssue) -> some View {
        HStack(spacing: 8) {
            LinearStatusIcon(state: issue.state, type: issue.stateType, hex: issue.stateColor)
            Text(verbatim: issue.identifier)
                .font(.ui(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if model.isLoadingDetail || model.saving.contains(issue.identifier) {
                ProgressView().controlSize(.mini)
            }
            Spacer(minLength: 4)
            iconButton("arrow.up.right.square", help: "Open \(issue.identifier) in Linear", label: "Open in Linear") {
                NSWorkspace.shared.open(issue.url)
            }
            iconButton("link", help: "Copy the link to \(issue.identifier)", label: "Copy Link") {
                Toasts.shared.copy(issue.url.absoluteString, saying: "Link copied", symbol: "link")
            }
            iconButton("xmark", help: "Close the details (Esc)", label: "Close") { model.showDetails(nil) }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private func iconButton(_ symbol: String, help: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BenchIcon(symbol)
                .font(.ui(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .playsIcons()
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(label)
    }

    // MARK: Properties

    private func properties(_ issue: LinearIssue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            property("Status") {
                let states = model.states(for: issue)
                Menu {
                    ForEach(states) { state in
                        Button {
                            model.change(issue, .state(state))
                        } label: {
                            if state.name == issue.state { Label(state.name, benchSymbol: "checkmark") } else { Text(state.name) }
                        }
                    }
                } label: {
                    valueLabel {
                        LinearStatusIcon(state: issue.state, type: issue.stateType, hex: issue.stateColor)
                        Text(issue.state.isEmpty ? "No Status" : issue.state)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(states.isEmpty)
            }
            property("Priority") {
                Menu {
                    ForEach(LinearPriorities.all, id: \.value) { priority in
                        Button {
                            model.change(issue, .priority(priority.value))
                        } label: {
                            if priority.value == issue.priority { Label(priority.name, benchSymbol: "checkmark") } else { Text(priority.name) }
                        }
                    }
                } label: {
                    valueLabel {
                        LinearPriorityIcon(priority: issue.priority)
                        Text(LinearPriorities.name(issue.priority))
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            property("Assignee") {
                let mine = issue.isMine ?? (model.scope == .assigned)
                Menu {
                    if !mine { Button("Assign to Me") { model.assign(issue, toMe: true) } }
                    if issue.assignee != nil || mine { Button("Unassign") { model.assign(issue, toMe: false) } }
                } label: {
                    valueLabel {
                        if mine {
                            Text("You")
                        } else if let name = issue.assignee {
                            Text(name)
                        } else {
                            Text("Nobody").foregroundStyle(.secondary)
                        }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            if !issue.teamName.isEmpty {
                property("Team") { plainValue(issue.teamName) }
            }
            if let project = issue.project {
                property("Project") { plainValue(project) }
            }
            if !issue.labels.isEmpty {
                property("Labels") {
                    // Wraps, since a ticket can have many.
                    FlowLayout(spacing: 5) {
                        ForEach(issue.labels, id: \.self) { label in
                            LinearPill(text: label, dot: issue.labelColor(label))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func property(_ name: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            value()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 28)
    }

    /// A property's value as a button that opens its menu: the value, then
    /// a small chevron, on one quiet background.
    private func valueLabel(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 6) {
            content()
            Image(benchSymbol: "chevron.up.chevron.down")
                .font(.ui(size: 8, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
            .font(.ui(size: 12, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .contentShape(Rectangle())
    }

    private func plainValue(_ text: String) -> some View {
        Text(text)
            .font(.ui(size: 12, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 7)
    }

    @ViewBuilder private func agentButton(_ issue: LinearIssue) -> some View {
        if let agent = model.running[issue.identifier] {
            Button("Go to Agent") { store.openFromCommandBar(agent) }
                .buttonStyle(.prominent)
                .help("Go to the agent working on \(issue.identifier)")
        } else {
            Button("Start an Agent…") { model.pickUp(issue, store: store) }
                .buttonStyle(.prominent)
                .disabled(model.step != .choose)
                .help("Check \(issue.identifier)'s project and branch, then start an agent on it")
        }
    }

    // MARK: Description and comments

    @ViewBuilder private func description(_ ticket: LinearTicket) -> some View {
        if let problem = model.detailProblem {
            Text(problem)
                .font(.ui(size: 12))
                .foregroundStyle(Theme.Status.failed)
                .fixedSize(horizontal: false, vertical: true)
        }
        let text = ticket.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            MarkdownText(text: text)
                .font(.ui(size: 13))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if !model.isLoadingDetail, model.detailProblem == nil {
            Text("No description.")
                .font(.ui(size: 13))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private func comments(_ ticket: LinearTicket) -> some View {
        if !ticket.comments.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(ticket.comments.count == 1 ? "1 Comment" : "\(ticket.comments.count) Comments")
                    .font(.ui(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(ticket.comments.enumerated()), id: \.offset) { _, comment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(comment.author)
                                .font(.ui(size: 12, weight: .semibold))
                            if let date = comment.date {
                                Text(date.formatted(.relative(presentation: .named)))
                                    .font(.ui(size: 11))
                                    .foregroundStyle(.secondary)
                                    .help(date.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                        MarkdownText(text: comment.body)
                            .font(.ui(size: 13))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                }
            }
        }
    }

    private func composer(_ issue: LinearIssue) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Leave a comment…", text: $comment, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(size: 13))
                .lineLimit(1...6)
                .focused($commentFocused)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .strokeBorder(Color.primary.opacity(commentFocused ? 0.3 : 0.08)))
                .disabled(isSending)
            Button {
                send()
            } label: {
                if isSending { ProgressView().controlSize(.small) } else { Text("Comment") }
            }
            .buttonStyle(.prominent)
            .keyboardShortcut(commentFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
            .help("Add the comment to \(issue.identifier) in Linear (⌘↩)")
        }
        .padding(12)
    }

    private func send() {
        guard !isSending else { return }
        isSending = true
        Task {
            if await model.addComment(comment) { comment = "" }
            isSending = false
        }
    }
}

/// Lays its views out in rows, starting a new row when the next one
/// wouldn't fit, the way words wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
