import BenchKit
import SwiftUI

/// Your Linear tickets, to start an agent from. Picking one fills in the
/// New Agent sheet's prompt and branch.
struct LinearPicker: View {
    let issues: [LinearIssue]
    /// True until Linear has answered once.
    let isLoading: Bool
    /// Why Linear couldn't be asked, in place of the list.
    let problem: String?
    let selected: LinearIssue?
    let pick: (LinearIssue) -> Void

    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your Linear Tickets")
                    .font(.ui(size: 13, weight: .semibold))
                TextField("Search by title, ticket or label", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(size: 12))
                    .focused($searchFocused)
                    .onSubmit { if let first = filtered.first { pick(first) } }
            }
            .padding(12)
            Divider()
            if let note {
                Text(note)
                    .font(.ui(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { issue in
                            LinearIssueRow(issue: issue, isSelected: issue.identifier == selected?.identifier) { pick(issue) }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 440)
        .task { searchFocused = true }
    }

    private var filtered: [LinearIssue] {
        issues.filter { $0.matches(search) }
    }

    /// What to say when there's no list to show.
    private var note: String? {
        if issues.isEmpty {
            if let problem { return problem }
            return isLoading ? "Asking Linear…" : "Nothing assigned to you in Linear right now."
        }
        return filtered.isEmpty ? "Nothing matches “\(search)”." : nil
    }
}

/// One ticket in a list: its identifier, title, and where it stands.
struct LinearIssueRow: View {
    let issue: LinearIssue
    var isSelected = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: issue.identifier)
                    .font(.ui(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(issue.title)
                        .font(.ui(size: 13, weight: .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(issue.summaryLine)
                        .font(.ui(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isSelected {
                    Image(benchSymbol: "checkmark")
                        .font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.07 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(verbatim: "\(issue.identifier), \(issue.title), \(issue.state)"))
    }
}

/// The ticket an agent was started from, in a small pill after its name
/// in the sidebar. A click opens the ticket in Linear.
struct TicketPill: View {
    let ticket: String
    /// Where a click opens it: "Linear" or "GitHub".
    var service = "Linear"
    var open: (() -> Void)?
    /// The room on each side of the ticket inside the pill.
    static let inset: CGFloat = 6
    /// The room above and below it.
    static let padding: CGFloat = 1.5

    var body: some View {
        Button { open?() } label: {
            Text(verbatim: ticket)
                .lineLimit(1)
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Self.inset)
                .padding(.vertical, Self.padding)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(open != nil)
        .fixedSize()
        .help("Open \(ticket) \(service == "GitHub" ? "on" : "in") \(service)")
        .accessibilityLabel("Open \(ticket) \(service == "GitHub" ? "on" : "in") \(service)")
    }
}
