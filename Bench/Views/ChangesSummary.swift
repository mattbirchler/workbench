import BenchKit
import SwiftUI

/// What the right panel leads with when code changes show as a summary:
/// what the agent is doing or last did, and what there is to try. The numbers, the steps and
/// the commits come from the panel's own snapshot.
struct ChangesSummary {
    typealias Recap = ChangesRecap

    var projectID: UUID
    /// The project's latest finished turn. nil while the only agent is
    /// working on the next one.
    var recap: Recap?
    var isWorking = false
    /// When the agent started on it.
    var workingSince: Date?
    /// The agent's checklist and subagents, while it has any.
    var checklist: [ChecklistItem]?
    var agents: [AgentStatus]?
    /// Where a merged pull request's deploy stands.
    var deploy: DeployInfo?
    /// Servers running in the project's tabs, and pages made today.
    var servers: [LocalServer] = []
    var pages: [ArtifactLink] = []
    /// False for a project on another Mac, whose pages only open in the browser.
    var opensInTabs = true
    var stopServers: ([ListeningPort]) -> Void = { _ in }
}

/// "Latest … 4m ago" over the recap itself.
struct SummaryRecap: View {
    let recap: ChangesSummary.Recap

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Latest")
                    .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                Spacer(minLength: 4)
                // Re-render every 30s so "4m ago" stays current.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(recap.at.shortAgo(now: context.date))
                        .font(.ui(size: Theme.TypeScale.meta))
                        .foregroundStyle(.secondary)
                }
            }
            MarkdownDigest(recap.text, codeFont: .system(size: Theme.TypeScale.ui - 1, design: .monospaced))
                .font(.ui(size: Theme.TypeScale.ui))
                .lineSpacing(2)
                // For a reply that opens with a very long sentence.
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// While the project's agent works there's no recap yet, so this says it's
/// at it, and for how long.
struct SummaryWorkingRow: View {
    let since: Date?

    var body: some View {
        HStack(spacing: 7) {
            ActivityMark(activity: .working, size: 11)
            Text("Working")
                .font(.ui(size: Theme.TypeScale.ui, weight: .semibold))
            Spacer(minLength: 4)
            if let since {
                ActiveTimer(since: since, activity: .working)
                    .font(.ui(size: Theme.TypeScale.meta))
            }
        }
        .environment(\.companionPalette, TerminalTheme.shared.sidebarPalette)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// Everything about the agent in one place, over everything about the
/// branch: that it's working or what it last said, then its checklist and
/// its subagents.
struct SummaryAgent: View {
    let summary: ChangesSummary

    static func hasContent(_ summary: ChangesSummary) -> Bool {
        summary.recap != nil || summary.isWorking || summary.checklist != nil || summary.agents != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let recap = summary.recap {
                SummaryRecap(recap: recap)
            } else if summary.isWorking {
                SummaryWorkingRow(since: summary.workingSince)
            }
            Group {
                if let checklist = summary.checklist { ChecklistSection(items: checklist) }
                if let agents = summary.agents { AgentsSection(agents: agents) }
            }
            .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
        }
    }
}

/// How much the branch changed, in numbers you can read without leaning
/// in, over a bar of what was added and removed. The striped part isn't
/// committed. Lines in snapshots and other generated files are gray in the
/// bar and get a row of their own, so they don't make a small change look
/// like a big one. Clicking anywhere opens the files.
///
/// When work is committed, the stripes turn solid from one end to the
/// other before the counts under the bar catch up.
struct SummaryNumbers: View {
    let total: ChangeTotals
    let generated: ChangeTotals
    let generatedTitle: String
    let open: () -> Void
    private let snapshot: ChangesSnapshot
    private let mark: CommitMark
    @State private var isHovering = false
    @Environment(\.motionLevel) private var motionLevel

    init(snapshot: ChangesSnapshot, mark: CommitMark, open: @escaping () -> Void) {
        total = snapshot.totals
        generated = snapshot.generatedTotals
        generatedTitle = GeneratedFiles.title(for: (snapshot.staged + snapshot.unstaged + snapshot.againstBase).filter(\.isGenerated))
        self.snapshot = snapshot
        self.mark = mark
        self.open = open
    }

    /// The big numbers. The file count beside them is still every file.
    private var lead: ChangeTotals { total.headline(generated: generated) }

    var body: some View {
        SealedChanges(snapshot: snapshot, mark: mark) { Flourish.plays(motionLevel) } content: { content($0) }
    }

    private func content(_ shown: ChangeSplit.Shown) -> some View {
        let uncommitted = shown.split.uncommitted, committed = shown.split.committed
        let uncommittedGenerated = shown.split.uncommittedGenerated
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if lead.additions > 0 || lead.deletions == 0 {
                        number("+", lead.additions, size: 34, color: TerminalTheme.shared.added)
                    }
                    if lead.deletions > 0 {
                        number("−", lead.deletions, size: lead.additions > 0 ? 22 : 34, color: TerminalTheme.shared.removed)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Text("\(total.files) \(total.files == 1 ? "file" : "files")").rolls(with: total.files)
                        Image(benchSymbol: "chevron.right").font(.ui(size: 8, weight: .bold))
                    }
                    .font(.ui(size: Theme.TypeScale.bodySmall))
                    .foregroundStyle(isHovering ? .primary : .secondary)
                    .fixedSize()
                }
                ChangeBar(shown, colors: .init(added: TerminalTheme.shared.added, removed: TerminalTheme.shared.removed,
                                               empty: Theme.Fill.selected))
                    .frame(height: 9)
                // With only one kind there's nothing to tell apart, and the
                // line under this says which it is.
                let isSplit = uncommitted.files > 0 && committed.files > 0
                if isSplit || generated.files > 0 {
                    VStack(spacing: 3) {
                        if isSplit {
                            key("Not committed", uncommitted.without(uncommittedGenerated), striped: true)
                            key("Committed", committed.without(shown.split.committedGenerated), striped: false)
                        }
                        if generated.files > 0 { generatedKey(striped: uncommittedGenerated.files > 0) }
                    }
                }
            }
            .padding(.horizontal, 12)
            // Less above, where the branch's name is, which it belongs to.
            .padding(.top, 3)
            .padding(.bottom, 9)
            .contentShape(Rectangle())
            .background(isHovering ? Theme.Fill.hover : .clear)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .help("Show the changed files")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Shows the changed files")
        .accessibilityAddTraits(.isButton)
    }

    private var spoken: String {
        var text = "\(total.files) \(total.files == 1 ? "file" : "files") changed, \(lead.additions) lines added, \(lead.deletions) removed"
        if generated.files > 0 {
            text += ", \(generatedTitle): \(generated.files) \(generated.files == 1 ? "file" : "files"), \(generated.additions) lines added, \(generated.deletions) removed"
        }
        let uncommitted = ChangeTotals(snapshot.staged + snapshot.unstaged)
        if uncommitted.files > 0 { text += ", \(uncommitted.files) \(uncommitted.files == 1 ? "file" : "files") not committed" }
        return text
    }

    private func number(_ sign: String, _ value: Int, size: CGFloat, color: Color) -> some View {
        Text(sign + value.formatted())
            .font(.ui(size: size, weight: .bold).monospacedDigit())
            .tracking(-0.02 * size)
            .foregroundStyle(color)
            .lineLimit(1)
            // "+128,406 −91,220" still has to fit a narrow panel.
            .minimumScaleFactor(0.5)
            .rolls(with: value)
    }

    /// "Snapshots … +4,020 · 1 file", all in gray.
    private func generatedKey(striped: Bool) -> some View {
        HStack(spacing: 7) {
            BarFill(color: ChangeBar.generatedColor, striped: striped)
                .frame(width: 9, height: 9)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            Text(generatedTitle)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                if generated.additions > 0 { Text("+\(generated.additions.formatted())") }
                if generated.deletions > 0 { Text("−\(generated.deletions.formatted())") }
                Text("\(generated.files) \(generated.files == 1 ? "file" : "files")")
            }
            .monospacedDigit()
            .fixedSize()
        }
        .font(.ui(size: Theme.TypeScale.bodySmall))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func key(_ title: String, _ totals: ChangeTotals, striped: Bool) -> some View {
        HStack(spacing: 7) {
            BarFill(color: TerminalTheme.shared.added, striped: striped)
                .frame(width: 9, height: 9)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                if totals.additions > 0 { Text("+\(totals.additions.formatted())").foregroundStyle(TerminalTheme.shared.added) }
                if totals.deletions > 0 { Text("−\(totals.deletions.formatted())").foregroundStyle(TerminalTheme.shared.removed) }
            }
            .monospacedDigit()
        }
        .font(.ui(size: Theme.TypeScale.bodySmall))
        .lineLimit(1)
    }
}

/// The steps to done, side by side, drawn as the app's other buttons are.
/// The one the branch is on is the main action, and a step that can be
/// taken is a button that takes it. Steps already done lie flat.
struct BranchSteps: View {
    let steps: [BranchProgress.Item]
    /// The buttons there are, by step. One without is only shown.
    let actions: [BranchProgress.Step: ActionItem]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(steps, id: \.step) { cell($0) }
        }
        .animation(Theme.Motion.state, value: steps)
    }

    @ViewBuilder
    private func cell(_ item: BranchProgress.Item) -> some View {
        let action = item.state == .done ? nil : actions[item.step].flatMap { $0.disabled ? nil : $0 }
        let look = StepLook(item, canTake: action != nil)
        if let action {
            Button(action: action.perform) { label(look, item) }
                .buttonStyle(style(look))
                .help(action.help)
                .accessibilityLabel(action.title)
        } else {
            Group {
                if item.state == .upcoming {
                    // Greyed out like any other button that can't be used yet.
                    Button {} label: { label(look, item) }
                        .buttonStyle(style(look))
                        .disabled(true)
                } else {
                    let shape = RoundedRectangle(cornerRadius: BenchButtonStyle.Size.regular.radius, style: .continuous)
                    label(look, item)
                        .font(.ui(size: Theme.TypeScale.bodySmall, weight: .medium))
                        .foregroundStyle(look.ink)
                        .padding(.horizontal, Self.padding)
                        .frame(maxWidth: .infinity)
                        .background(shape.fill(Theme.Fill.subtle))
                        .overlay { if let edge = look.edge { shape.strokeBorder(edge, lineWidth: 1.5) } }
                        .contentShape(shape)
                }
            }
            .help(actions[item.step].map(\.help) ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(look.spoken)
        }
    }

    /// Four across a narrow panel leaves less room beside the label than
    /// a button usually has.
    private static let padding: CGFloat = 3

    private func style(_ look: StepLook) -> BenchButtonStyle {
        BenchButtonStyle(look.fill == nil ? .secondary : .primary, .regular, fill: look.fill, ink: look.ink,
               scale: InterfaceText.shared.scale, fullWidth: true, padding: Self.padding)
    }

    /// The step's icon over its name.
    private func label(_ look: StepLook, _ item: BranchProgress.Item) -> some View {
        VStack(spacing: 4) {
            Group {
                if case .checking(let passed) = item.state {
                    CheckRing(passed: passed, color: look.mark)
                } else {
                    Image(benchSymbol: look.symbol)
                        .font(.ui(size: 13, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(look.mark)
            .frame(height: 15)
            Text(look.title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 7)
    }
}

/// How a step looks in each state.
private struct StepLook {
    var title: String
    var symbol: String
    var ink: Color
    var mark: Color
    /// Set for the main action, which is filled in.
    var fill: Color?
    var edge: Color?
    var spoken: String

    init(_ item: BranchProgress.Item, canTake: Bool) {
        let theme = TerminalTheme.shared
        let name = switch item.step {
        case .commit: "Commit"
        case .push: "Push"
        case .pullRequest: "PR"
        case .merge: "Merge"
        }
        title = name
        symbol = switch item.step {
        case .commit: "checkmark.circle"
        case .push: "arrow.up"
        case .pullRequest: "arrow.triangle.pull"
        case .merge: "arrow.triangle.merge"
        }
        switch item.state {
        case .done:
            symbol = "checkmark"
            ink = .secondary
            mark = theme.added
            spoken = "\(name), done"
        case .current:
            if item.step == .pullRequest { title = "Open PR" }
            // Lit only when it can be taken: with the button deleted in
            // Settings, or on a Mac you're watching, it's an outline.
            ink = canTake ? Theme.onAccent : .primary
            mark = ink
            if canTake { fill = Theme.accent } else { edge = Theme.accent }
            spoken = "\(title), next"
        case .checking:
            title = "Checks"
            ink = .primary
            mark = theme.caution
            edge = theme.caution
            spoken = "Checks running"
        case .failing:
            title = canTake ? "Fix" : "Checks"
            symbol = canTake ? "wrench.and.screwdriver" : "xmark"
            ink = canTake ? theme.canvas : .primary
            mark = canTake ? theme.canvas : theme.removed
            if canTake { fill = theme.removed } else { edge = theme.removed }
            spoken = "Checks failing"
        case .upcoming:
            ink = .primary
            mark = ink
            spoken = "\(name), later"
        }
    }
}

/// How many of the checks have passed, as a ring filling up.
private struct CheckRing: View {
    let passed: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.04, passed))
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .animation(Theme.Motion.layout, value: passed)
    }
}

extension TerminalTheme {
    /// Lines added and removed, and something to wait for, in the theme's
    /// own green, red and yellow. The app's when not matching a theme.
    var added: Color { summaryColor(.green, else: Theme.Status.done) }
    var removed: Color { summaryColor(.red, else: Theme.Status.failed) }
    var caution: Color { summaryColor(.yellow, else: Theme.Status.waiting) }

    private func summaryColor(_ choice: FocusRingColor, else fallback: Color) -> Color {
        guard colorScheme != nil, ansi.count >= 16 else { return fallback }
        return Color(nsColor: readableThemeColor(choice, contrast: 4.5))
    }
}

/// Over the file list in Summary: back to the summary.
struct SummaryBackBar: View {
    let back: () -> Void

    var body: some View {
        Button(action: back) {
            HStack(spacing: 5) {
                Image(benchSymbol: "chevron.left").font(.ui(size: 9, weight: .bold))
                Text("Summary").font(.ui(size: Theme.TypeScale.bodySmall, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: Theme.Layout.paneHeader)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help("Back to the summary")
    }
}
