import BenchKit
import SwiftUI

/// What the right panel leads with when code changes show as a summary:
/// the latest recap and what there is to try. The numbers, the steps and
/// the commits come from the panel's own snapshot.
struct ChangesSummary {
    struct Recap: Equatable {
        /// Markdown, when it's the agent's own words.
        var text: String
        var at: Date

        init(text: String, at: Date) {
            self.text = text
            self.at = at
        }

        /// The recap, or the opening of the agent's reply (`closing`) when
        /// there isn't one. The rest of the reply is in the chat.
        init(summary: String, closing: String?, at: Date) {
            self.init(text: closing.map { MarkdownLead.lead(of: $0) } ?? summary, at: at)
        }
    }

    var projectID: UUID
    /// The project's latest finished turn. nil while the only agent is
    /// working on the next one.
    var recap: Recap?
    var isWorking = false
    /// When the agent started on it.
    var workingSince: Date?
    /// Where a merged pull request's deploy stands.
    var deploy: DeployInfo?
    /// Servers running in the project's tabs, and pages made today.
    var servers: [LocalServer] = []
    var pages: [ArtifactLink] = []
    /// False for a project on another Mac, whose pages only open in the browser.
    var opensInTabs = true
    var stopServers: ([ListeningPort]) -> Void = { _ in }

    /// The pages worth offering: today's, newest first, three at most. The
    /// rest are in Artifacts.
    static func recent(_ links: [ArtifactLink], now: Date = .now) -> [ArtifactLink] {
        Array(links.filter { Calendar.current.isDate($0.updated, inSameDayAs: now) }
            .sorted { $0.updated > $1.updated }
            .prefix(3))
    }

    /// The latest turn that finished with no prompt since, across a
    /// project's sessions on another Mac.
    static func recap(from sessions: [CompanionSession]) -> Recap? {
        sessions.compactMap { session -> Recap? in
            guard let text = session.summary, let at = session.stoppedAt, at >= (session.promptAt ?? .distantPast) else { return nil }
            return Recap(summary: text, closing: session.closing, at: at)
        }
        .max { $0.at < $1.at }
    }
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
                    Text(CommitRow.relative(recap.at, now: context.date))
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

/// How much the branch changed, in numbers you can read without leaning
/// in, over a bar of what was added and removed. The striped part isn't
/// committed. Lines in snapshots and other generated files are gray in the
/// bar and get a row of their own, so they don't make a small change look
/// like a big one. Clicking anywhere opens the files.
///
/// When work is committed, the stripes turn solid from one end to the
/// other before the counts under the bar catch up.
struct SummaryNumbers: View {
    /// What's committed and what isn't.
    fileprivate struct Split: Equatable {
        let uncommitted: ChangeTotals
        let committed: ChangeTotals
        /// The generated part of the two above.
        let uncommittedGenerated: ChangeTotals
        let committedGenerated: ChangeTotals

        init(_ snapshot: ChangesSnapshot) {
            let dirty = snapshot.staged + snapshot.unstaged
            uncommitted = ChangeTotals(dirty)
            committed = ChangeTotals(snapshot.againstBase)
            uncommittedGenerated = ChangeTotals(dirty.filter(\.isGenerated))
            committedGenerated = ChangeTotals(snapshot.againstBase.filter(\.isGenerated))
        }

        /// How much of what wasn't committed here is in `new`, 0 to 1.
        func share(committedIn new: Split) -> Double {
            guard uncommitted.lines > 0 else { return 1 }
            return 1 - min(1, Double(new.uncommitted.lines) / Double(uncommitted.lines))
        }
    }

    let total: ChangeTotals
    let generated: ChangeTotals
    let generatedTitle: String
    let open: () -> Void
    private let split: Split
    private let mark: CommitMark
    /// The split on screen. It's `split`, except while a commit plays.
    @State private var shown: Split
    /// How far solid color has crossed the stripes.
    @State private var sealed = 0.0
    /// The stripes have all turned solid, and the bar is switching over.
    @State private var isSealed = false
    /// Counts the plays, so one cut short doesn't finish over the next.
    @State private var play = 0
    @State private var isHovering = false
    @Environment(\.motionLevel) private var motionLevel

    init(snapshot: ChangesSnapshot, mark: CommitMark, open: @escaping () -> Void) {
        total = snapshot.totals
        generated = snapshot.generatedTotals
        generatedTitle = GeneratedFiles.title(for: (snapshot.staged + snapshot.unstaged + snapshot.againstBase).filter(\.isGenerated))
        split = Split(snapshot)
        self.mark = mark
        self.open = open
        _shown = State(initialValue: split)
    }

    private struct Change: Equatable {
        let split: Split
        let mark: CommitMark
    }

    private func update(from old: Change, to new: Change) {
        play += 1
        guard old.mark.isCommitted(in: new.mark), old.split.uncommitted.lines > 0, Flourish.plays(motionLevel) else {
            shown = new.split
            sealed = 0
            isSealed = false
            return
        }
        let thisPlay = play
        let share = old.split.share(committedIn: new.split)
        sealed = 0
        isSealed = false
        withAnimation(CommitSeal.wipe) {
            sealed = share
        } completion: {
            guard play == thisPlay else { return }
            // With everything committed the bar already looks the way it
            // will, so it just switches. Otherwise the solid part becomes
            // committed as the stripes close up behind it.
            isSealed = share == 1
            withAnimation(CommitSeal.settle) {
                shown = new.split
                if share < 1 { sealed = 0 }
            }
        }
    }

    private var uncommitted: ChangeTotals { shown.uncommitted }
    private var committed: ChangeTotals { shown.committed }
    private var uncommittedGenerated: ChangeTotals { shown.uncommittedGenerated }
    private var committedGenerated: ChangeTotals { shown.committedGenerated }

    /// The big numbers. The file count beside them is still every file.
    private var lead: ChangeTotals { total.headline(generated: generated) }

    var body: some View {
        Button(action: open) {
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
                ChangeBar(uncommitted: uncommitted.without(uncommittedGenerated), committed: committed.without(committedGenerated),
                          uncommittedGenerated: uncommittedGenerated.lines, committedGenerated: committedGenerated.lines,
                          sealed: sealed, switches: isSealed)
                    .frame(height: 9)
                VStack(spacing: 3) {
                    if uncommitted.files > 0, committed.files > 0 {
                        key("Not committed", uncommitted.without(uncommittedGenerated), striped: true)
                        key("Committed", committed.without(committedGenerated), striped: false)
                    } else {
                        // One kind, so the numbers above are its own.
                        key(uncommitted.files > 0 ? "Not committed" : "All committed", nil, striped: uncommitted.files > 0)
                    }
                    if generated.files > 0 { generatedKey }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .background(isHovering ? Theme.Fill.hover : .clear)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .onChange(of: Change(split: split, mark: mark)) { update(from: $0, to: $1) }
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
        let uncommitted = split.uncommitted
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
    private var generatedKey: some View {
        HStack(spacing: 7) {
            BarFill(color: ChangeBar.generatedColor, striped: uncommittedGenerated.files > 0)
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

    private func key(_ title: String, _ totals: ChangeTotals?, striped: Bool) -> some View {
        HStack(spacing: 7) {
            BarFill(color: TerminalTheme.shared.added, striped: striped)
                .frame(width: 9, height: 9)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let totals {
                HStack(spacing: 5) {
                    if totals.additions > 0 { Text("+\(totals.additions.formatted())").foregroundStyle(TerminalTheme.shared.added) }
                    if totals.deletions > 0 { Text("−\(totals.deletions.formatted())").foregroundStyle(TerminalTheme.shared.removed) }
                }
                .monospacedDigit()
            }
        }
        .font(.ui(size: Theme.TypeScale.bodySmall))
        .lineLimit(1)
    }
}

/// Lines added, then lines removed, then generated ones in gray, each part as wide as its share.
private struct ChangeBar: View, Animatable {
    let uncommitted: ChangeTotals
    let committed: ChangeTotals
    let uncommittedGenerated: Int
    let committedGenerated: Int
    /// How much of the stripes solid color has crossed, as one length.
    var sealed = 0.0
    /// Goes to its new widths without sliding there.
    var switches = false
    @Environment(\.motionLevel) private var motionLevel

    var animatableData: Double {
        get { sealed }
        set { sealed = newValue }
    }

    static let generatedColor = Color.secondary.opacity(0.5)

    private struct Part: Identifiable {
        let id: Int
        let lines: Int
        let color: Color
        let striped: Bool
    }

    private var parts: [Part] {
        let theme = TerminalTheme.shared
        return [
            Part(id: 0, lines: committed.additions, color: theme.added, striped: false),
            Part(id: 1, lines: uncommitted.additions, color: theme.added, striped: true),
            Part(id: 2, lines: committed.deletions, color: theme.removed, striped: false),
            Part(id: 3, lines: uncommitted.deletions, color: theme.removed, striped: true),
            Part(id: 4, lines: committedGenerated, color: Self.generatedColor, striped: false),
            Part(id: 5, lines: uncommittedGenerated, color: Self.generatedColor, striped: true),
        ].filter { $0.lines > 0 }
    }

    var body: some View {
        GeometryReader { geometry in
            let parts = parts
            let lines = CGFloat(max(1, parts.reduce(0) { $0 + $1.lines }))
            // Every part gets enough to be seen, and shares out the rest.
            let least: CGFloat = 4, gap: CGFloat = 2
            let room = max(0, geometry.size.width - gap * CGFloat(max(0, parts.count - 1)) - least * CGFloat(parts.count))
            let width = { (part: Part) in least + room * CGFloat(part.lines) / lines }
            HStack(spacing: gap) {
                if parts.isEmpty { Rectangle().fill(Theme.Fill.selected) }
                ForEach(parts) { part in
                    BarFill(color: part.color, striped: part.striped)
                        .overlay(alignment: .leading) {
                            if part.striped, sealed > 0 {
                                let stripes = parts.filter(\.striped)
                                let before = stripes.prefix { $0.id != part.id }.reduce(0) { $0 + width($1) }
                                let reach = stripes.reduce(0) { $0 + width($1) } * sealed - before
                                part.color.frame(width: min(max(0, reach), width(part)))
                                    // A bright edge, while it's on its way across.
                                    .overlay(alignment: .trailing) {
                                        if reach > 0, reach < width(part) { Color.white.opacity(0.75).frame(width: 2) }
                                    }
                            }
                        }
                        .frame(width: width(part))
                        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .animation(motionLevel == .still || switches ? nil : Theme.Motion.layout.flourish, value: parts.map(\.lines))
        }
        .accessibilityHidden(true)
    }
}

/// A flat color, or that color in stripes for what isn't committed.
private struct BarFill: View {
    let color: Color
    let striped: Bool

    var body: some View {
        if striped {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.35)))
                var stripes = Path()
                var x = -size.height
                while x < size.width {
                    stripes.move(to: CGPoint(x: x, y: size.height))
                    stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 5
                }
                context.stroke(stripes, with: .color(color), lineWidth: 2)
            }
        } else {
            color
        }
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
