import BenchKit
import SwiftUI

/// The Linear tab's board: a column for each status your teams have, in
/// Linear's order, with a card for each ticket. Drag a card to another
/// column and the ticket takes that status in Linear; click one to open
/// its details.
struct TicketBoard: View {
    let model: PickUpTicketsModel
    /// A ticket's right-click menu.
    let menu: (LinearIssue) -> AnyView
    /// The column a card is being dragged over, by id.
    @State private var targeted: String?

    var body: some View {
        let columns = model.columns
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(columns) { column in
                        BoardColumn(model: model, column: column, isTargeted: targeted == column.id, menu: menu)
                            .dropDestination(for: String.self) { identifiers, _ in
                                for identifier in identifiers { model.move(identifier, to: column) }
                                return !identifiers.isEmpty
                            } isTargeted: { over in
                                if over { targeted = column.id } else if targeted == column.id { targeted = nil }
                            }
                    }
                }
                .padding(.horizontal, TicketsLayout.margin - 10)
                .padding(.top, 14)
                // Room for the bar that offers to pick tickets up.
                .padding(.bottom, 14)
                .frame(height: geometry.size.height, alignment: .top)
            }
            // Always there, so a long board can be dragged along quickly.
            .scrollIndicators(.visible)
        }
    }
}

/// One status's column: its circle, name and count, then its cards.
private struct BoardColumn: View {
    let model: PickUpTicketsModel
    let column: LinearColumn
    let isTargeted: Bool
    let menu: (LinearIssue) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LinearStatusIcon(state: column.name, type: column.type, hex: column.color)
                Text(column.name)
                    .font(.ui(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("\(column.issues.count)")
                    .font(.ui(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(column.issues) { issue in
                        TicketCard(model: model, issue: issue, menu: menu(issue))
                    }
                    if column.issues.isEmpty {
                        Text(isTargeted ? "Drop to move here" : "No tickets")
                            .font(.ui(size: 12))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 64)
            }
            .scrollIndicators(.visible)
        }
        .frame(width: TicketsLayout.columnWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.accent.opacity(isTargeted ? 0.8 : 0), lineWidth: 1.5)
        }
        .animation(Theme.Motion.hover, value: isTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.name), \(column.issues.count)")
    }
}

/// One ticket on the board: its name, title, priority, labels and who has
/// it. Drag it to another column to move it; click it for its details.
private struct TicketCard: View {
    @Environment(AppStore.self) private var store
    let model: PickUpTicketsModel
    let issue: LinearIssue
    let menu: AnyView
    @State private var isHovering = false

    private var isOpen: Bool { model.openIssue == issue.identifier }
    private var isRunning: Bool { model.running[issue.identifier] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(verbatim: issue.identifier)
                    .font(.ui(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if model.saving.contains(issue.identifier) {
                    ProgressView().controlSize(.mini)
                }
                LinearAssigneeBadge(issue: issue)
            }
            Text(issue.title)
                .font(.ui(size: 13, weight: .medium))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                LinearPriorityIcon(priority: issue.priority)
                    .help(issue.priorityName.map { "\($0) priority" } ?? "No priority")
                if isRunning {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.Status.working).frame(width: 6, height: 6)
                        Text("Agent on it")
                            .font(.ui(size: Theme.TypeScale.micro, weight: .semibold))
                            .foregroundStyle(Theme.Status.working)
                    }
                    .fixedSize()
                }
                ViewThatFits(in: .horizontal) {
                    pills(2)
                    pills(1)
                    pills(0)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TerminalTheme.shared.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .background(isHovering ? Theme.Fill.hover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .strokeBorder(isOpen ? Theme.accent : Color.primary.opacity(isHovering ? 0.16 : 0.1), lineWidth: isOpen ? 1.5 : 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .onTapGesture { model.showDetails(isOpen ? nil : issue.identifier) }
        .onHover { isHovering = $0 }
        .draggable(issue.identifier) {
            Text(verbatim: "\(issue.identifier)  \(issue.title)")
                .font(.ui(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: 260)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .contextMenu { menu }
        .animation(Theme.Motion.hover, value: isHovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(issue.identifier), \(issue.title), \(issue.summaryLine)"))
        .accessibilityValue(isRunning ? "Agent on it" : "")
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Shows the ticket's details")
        .accessibilityAction(.default) { model.showDetails(isOpen ? nil : issue.identifier) }
        .accessibilityActions {
            ForEach(model.states(for: issue).filter { $0.id != issue.stateID && $0.name != issue.state }) { state in
                Button("Move to \(state.name)") { model.change(issue, .state(state)) }
            }
        }
    }

    private func pills(_ count: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(issue.labels.prefix(count), id: \.self) { label in
                LinearPill(text: label, dot: issue.labelColor(label))
            }
            if issue.labels.count > count {
                LinearPill(text: count == 0 ? "\(issue.labels.count) labels" : "+\(issue.labels.count - count)")
                    .help(issue.labels.joined(separator: ", "))
            }
        }
        .fixedSize()
    }
}

/// Who has a ticket, as a small circle with their initials, or a dashed
/// one for nobody.
struct LinearAssigneeBadge: View {
    let issue: LinearIssue

    var body: some View {
        Group {
            if let name = issue.assignee {
                Text(Self.initials(name))
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(issue.isMine == true ? Theme.accent : Self.color(for: name)))
                    .help(issue.isMine == true ? "Assigned to you" : "Assigned to \(name)")
            } else if issue.isMine != nil {
                Circle()
                    .strokeBorder(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    .frame(width: 18, height: 18)
                    .help("Nobody has it")
            }
        }
        .accessibilityHidden(true)
    }

    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }

    /// The same color for a name every time.
    static func color(for name: String) -> Color {
        let hues: [Double] = [0.02, 0.08, 0.14, 0.3, 0.45, 0.55, 0.62, 0.75, 0.85, 0.93]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hue: hues[sum % hues.count], saturation: 0.5, brightness: 0.72)
    }
}

/// What a ticket offers on a right click, on the board and in the list:
/// its agent, the changes Linear takes, and ways to open or copy it.
struct TicketActions: View {
    @Environment(AppStore.self) private var store
    let model: PickUpTicketsModel
    let issue: LinearIssue

    var body: some View {
        if let agent = model.running[issue.identifier] {
            Button("Go to Agent") { store.openFromCommandBar(agent) }
        } else {
            Button("Start an Agent…") { model.pickUp(issue, store: store) }
                .disabled(model.step != .choose)
        }
        Button(model.openIssue == issue.identifier ? "Hide Details" : "Show Details") {
            model.showDetails(model.openIssue == issue.identifier ? nil : issue.identifier)
        }
        Divider()
        let states = model.states(for: issue)
        Menu("Status") {
            ForEach(states) { state in
                Button {
                    model.change(issue, .state(state))
                } label: {
                    if state.name == issue.state { Label(state.name, benchSymbol: "checkmark") } else { Text(state.name) }
                }
            }
        }
        .disabled(states.isEmpty)
        Menu("Priority") {
            ForEach(LinearPriorities.all, id: \.value) { priority in
                Button {
                    model.change(issue, .priority(priority.value))
                } label: {
                    if priority.value == issue.priority { Label(priority.name, benchSymbol: "checkmark") } else { Text(priority.name) }
                }
            }
        }
        // A list of your own doesn't say whose each ticket is.
        let mine = issue.isMine ?? (model.scope == .assigned)
        if !mine {
            Button("Assign to Me") { model.assign(issue, toMe: true) }
        }
        if issue.assignee != nil || mine {
            Button("Unassign") { model.assign(issue, toMe: false) }
        }
        Divider()
        Button("Open in Linear") { NSWorkspace.shared.open(issue.url) }
        Button("Copy Ticket ID") { Toasts.shared.copy(issue.identifier, saying: "Ticket ID copied") }
        Button("Copy Link") { Toasts.shared.copy(issue.url.absoluteString, saying: "Link copied", symbol: "link") }
        Button("Copy Branch Name") { Toasts.shared.copy(issue.branchName, saying: "Branch name copied") }
    }
}

/// Linear's priorities, in the order its menu lists them.
enum LinearPriorities {
    static let all: [(value: Int, name: String)] = [(0, "No Priority"), (1, "Urgent"), (2, "High"), (3, "Medium"), (4, "Low")]

    static func name(_ value: Int) -> String { all.first { $0.value == value }?.name ?? "No Priority" }
}
