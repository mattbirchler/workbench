import BenchKit
import SwiftUI

/// The Deep Review side of a pull request's page: an adversarial review
/// by the model you picked (`ReviewModels`), as a list of what it found. You pick
/// the ones worth fixing, and one button sends them to the agent to fix
/// on the branch.
///
/// Nothing runs until you press Start, since a review reads the code
/// around the diff too and costs much more than a basic review. The reviews
/// come from `PullRequestReviews`, which keeps each with its commit.
struct PullRequestReviewView: View {
    let project: Project
    let monitor: RepoMonitor
    let number: Int
    var reviews = PullRequestReviews.shared
    /// For a preview drawn on its own: the pull request and its diff.
    var previewPullRequest: PullRequestInfo?
    var previewDiff: ReviewDiff?
    /// For a preview: draw the buttons that send to the agent.
    var previewCanFix = false

    @Environment(AppStore.self) private var store: AppStore?
    @Environment(TerminalManager.self) private var terminals: TerminalManager?
    @Environment(PullRequests.self) private var pullRequests: PullRequests?

    @State private var diff: ReviewDiff?
    @State private var diffCommit: String?
    /// The findings ticked to fix. Nil until you change it, which means
    /// the suggested ones.
    @State private var chosen: Set<Int>?
    /// Only findings of this kind, or all of them.
    @State private var filter: PullRequestReview.Category?
    /// Findings you've opened.
    @State private var open: Set<Int> = []
    @State private var showsSetAside = false
    /// What happened when you last sent findings to the agent.
    @State private var sent: String?
    @State private var sendProblem: String?
    /// The model picked for deep reviews, to name it before one starts.
    @AppStorage(ReviewModels.Kind.deep.key) private var savedModel = ""

    private var pullRequest: PullRequestInfo? {
        let pr = previewPullRequest ?? pullRequests?.info[project.id]
        return pr?.number == number ? pr : nil
    }

    private var saved: PullRequestReviews.Saved? { reviews.review(for: project, number: number) }
    private var started: Date? { reviews.started(for: project, number: number) }
    private var isStale: Bool {
        guard let saved, let head = pullRequest?.headCommit else { return false }
        return saved.commit != head
    }
    private var canFix: Bool { (terminals != nil || previewCanFix) && (pullRequest?.state == .open || pullRequest?.state == .draft) }
    private var agentName: String { terminals?.agentName(in: project) ?? "the Agent" }
    private var shownDiff: ReviewDiff? { previewDiff ?? diff }

    var body: some View {
        VStack(spacing: 0) {
            if let saved {
                ScrollView {
                    page(saved)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 36)
                        .padding(.top, 24)
                        .padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                }
                Divider()
                footer(saved)
            } else if let started {
                running(since: started)
            } else {
                intro
            }
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.ui))
        .task(id: saved?.commit) { await load() }
        .onChange(of: saved?.writtenAt) {
            chosen = nil
            open = []
        }
    }

    // MARK: Before there's a review

    private var intro: some View {
        let problem = reviews.problem(for: project, number: number)
        return VStack(spacing: 10) {
            Image(benchSymbol: "magnifyingglass")
                .font(.ui(size: 22, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(problem == nil ? "Deep Review" : "Couldn't Review This")
                .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
            Text(problem ?? "\(ReviewModels.reviewer(for: .deep, saved: savedModel).name) reads this pull request and the code around it, looking for security holes, slow code and bugs. It's picky on purpose.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if problem == nil {
                Text("A review takes a few minutes and uses a lot more of your plan than a basic review does, so it only runs when you ask.")
                    .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Button(problem == nil ? "Start Deep Review" : "Try Again") { write() }
                .buttonStyle(.prominent)
                .disabled(pullRequest == nil)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func running(since started: Date) -> some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Reviewing pull request #\(String(number)) · \(Self.elapsed(from: started, to: context.date))")
                    .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                    .monospacedDigit()
            }
            Text("Usually 3 to 10 minutes. You can keep working in other tabs.")
                .foregroundStyle(.secondary)
            Button("Stop") { reviews.stop(for: project, number: number) }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// "2:05".
    static func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: The review

    private func page(_ saved: PullRequestReviews.Saved) -> some View {
        let findings = saved.review.findings
        let active = findings.filter { !saved.dismissed.contains($0.id) }
        let setAside = findings.filter { saved.dismissed.contains($0.id) }
        let shown = active.filter { filter == nil || $0.category == filter }
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(PullRequestBriefView.counts(files: saved.files, commits: saved.commits))
                    .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
                Text(Self.headline(active.count))
                    .font(Theme.TypeScale.font(19, weight: .semibold))
                if !saved.review.summary.isEmpty {
                    Text(saved.review.summary).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if let started {
                banner(color: Theme.Status.remote) {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Reviewing again · \(Self.elapsed(from: started, to: context.date)). What's below is the last review.")
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Button("Stop") { reviews.stop(for: project, number: number) }
                }
            } else if isStale {
                banner(color: Theme.Status.remote) {
                    Text("The pull request has changed since this review.")
                    Spacer(minLength: 8)
                    Button("Review Again") { write() }.buttonStyle(.prominent)
                }
            } else if let problem = reviews.problem(for: project, number: number) {
                banner(color: Theme.Status.failed) { Text(problem) }
            }
            if active.count > 1 { filters(active) }
            if let resolved = saved.resolved, !resolved.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("Resolved since the last review")
                    ForEach(Array(resolved.enumerated()), id: \.offset) { _, title in
                        Label { Text(title) } icon: {
                            Image(benchSymbol: "checkmark").foregroundStyle(Theme.Status.done)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                if active.isEmpty {
                    Text(findings.isEmpty ? "Nothing found. It checked and came up empty." : "You've set everything aside.")
                        .foregroundStyle(.secondary)
                }
                ForEach(shown) { finding in
                    row(finding, saved: saved)
                }
            }
            if !setAside.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        showsSetAside.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(benchSymbol: "chevron.right")
                                .font(.ui(size: 9, weight: .bold))
                                .rotationEffect(.degrees(showsSetAside ? 90 : 0))
                            Text("Set aside (\(setAside.count))")
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showsSetAside {
                        ForEach(setAside) { finding in
                            row(finding, saved: saved)
                        }
                    }
                }
            }
        }
        .lineSpacing(2)
    }

    static func headline(_ count: Int) -> String {
        switch count {
        case 0: "No problems found"
        case 1: "1 problem found"
        default: "\(count) problems found"
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func banner(color: Color, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 10) { content() }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Status.fill(color)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(color.opacity(0.3)))
    }

    /// All, then each kind with how many there are.
    private func filters(_ findings: [PullRequestReview.Finding]) -> some View {
        HStack(spacing: 6) {
            filterButton("All \(findings.count)", category: nil)
            ForEach(PullRequestReview.Category.allCases, id: \.self) { category in
                let count = findings.count { $0.category == category }
                if count > 0 { filterButton("\(PullRequestReview.label(category)) \(count)", category: category) }
            }
        }
    }

    private func filterButton(_ title: String, category: PullRequestReview.Category?) -> some View {
        let isOn = filter == category
        return Button { filter = category } label: {
            Text(title)
                .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall, weight: isOn ? .semibold : .regular))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                .background(Capsule().fill(isOn ? Theme.Status.fill(Theme.accent) : Color.clear))
                .overlay(Capsule().strokeBorder(isOn ? Theme.accent.opacity(0.3) : Theme.Fill.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: A finding

    private var selection: Set<Int> {
        if let chosen { return chosen }
        guard let saved else { return [] }
        return Set(PullRequestReview.suggested(saved.review.findings)
            .filter { !saved.fixAsked.contains($0.id) && !saved.dismissed.contains($0.id) }.map(\.id))
    }

    private func toggle(_ id: Int) {
        var next = selection
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        chosen = next
    }

    private func row(_ finding: PullRequestReview.Finding, saved: PullRequestReviews.Saved) -> some View {
        let isSetAside = saved.dismissed.contains(finding.id)
        let isChosen = selection.contains(finding.id) && !isSetAside
        let isOpen = open.contains(finding.id)
        let color = Self.color(finding.severity)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { toggle(finding.id) } label: {
                Image(benchSymbol: isChosen ? "checkmark.square.fill" : "square")
                    .font(.ui(size: 15))
                    .foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .disabled(isSetAside || !canFix)
            .help(isChosen ? "Don't fix this" : "Fix this")
            .accessibilityLabel(isChosen ? "Chosen to fix" : "Not chosen")
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    if isOpen { open.remove(finding.id) } else { open.insert(finding.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            chip(Self.title(finding.severity), color: color)
                            Text(finding.title).fontWeight(.semibold)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if finding.confidence == .low { chip("Unsure", color: nil) }
                            chip(PullRequestReview.label(finding.category), color: nil)
                            Image(benchSymbol: "chevron.right")
                                .font(.ui(size: 9, weight: .bold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        if !isOpen, !finding.impact.isEmpty {
                            Text(finding.impact).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        if saved.fixAsked.contains(finding.id) {
                            Text(isStale ? "You asked \(agentName) to fix this. Review again to see if it's resolved."
                                 : "You asked \(agentName) to fix this.")
                                .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
                Fold(isOpen: isOpen) {
                    details(finding, saved: saved, isSetAside: isSetAside).padding(.top, 10)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isSetAside ? 0.6 : 1)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(isChosen ? Theme.Status.fill(Theme.accent).opacity(0.6) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(isChosen ? Theme.accent.opacity(0.3) : Theme.Fill.hairline))
    }

    private func details(_ finding: PullRequestReview.Finding, saved: PullRequestReviews.Saved, isSetAside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                detailRow("What happens", finding.impact)
                detailRow("Why", finding.detail)
                detailRow("Fix", finding.fix)
                detailRow("Where", finding.location ?? "")
            }
            if let lines = shownDiff.flatMap({ PullRequestBrief.excerpt(file: finding.file, quote: finding.quote, in: $0) }),
               let file = finding.file {
                DiffExcerpt(lines: lines, file: file)
            }
            HStack(spacing: 8) {
                if let file = finding.file, store != nil {
                    Button("Show in Diff") { showDiff(file) }
                }
                Button(isSetAside ? "Bring Back" : "Set Aside") {
                    reviews.setDismissed(!isSetAside, finding: finding.id, for: project, number: number)
                    if !isSetAside, var next = chosen { next.remove(finding.id); chosen = next }
                }
                .help(isSetAside ? "Put this back on the list" : "Not worth fixing: move it out of the list")
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private func detailRow(_ label: String, _ text: String) -> some View {
        if !text.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                Text(text).textSelection(.enabled)
            }
        }
    }

    private func chip(_ text: String, color: Color?) -> some View {
        Text(text)
            .font(.ui(size: Theme.TypeScale.micro, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .fill(color.map { Theme.Status.fill($0) } ?? Theme.Fill.hairline))
            .fixedSize()
    }

    static func title(_ severity: PullRequestReview.Severity) -> String {
        switch severity {
        case .critical: "Critical"
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }

    private static func color(_ severity: PullRequestReview.Severity) -> Color? {
        switch severity {
        case .critical, .high: Theme.Status.failed
        case .medium: Theme.Status.waiting
        case .low: nil
        }
    }

    // MARK: Footer

    private func footer(_ saved: PullRequestReviews.Saved) -> some View {
        let ids = selection.subtracting(saved.dismissed)
        let chosenFindings = saved.review.findings.filter { ids.contains($0.id) }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("Reviewed by \(saved.writer) in \(Self.duration(saved.seconds)), \(PullRequestBriefView.ago(saved.writtenAt, now: context.date)).")
                }
                if let sendProblem {
                    Text(sendProblem).foregroundStyle(Theme.Status.failed)
                } else if let sent {
                    Text(sent)
                } else if !canFix, let pr = pullRequest, let state = PullRequestBriefView.state(pr) {
                    Text(state)
                }
            }
            .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer(minLength: 8)
            if pullRequest != nil, started == nil {
                Button { write() } label: { BenchIcon("arrow.clockwise") }
                    .buttonStyle(.borderlessIcon)
                    .help("Review this again")
                    .accessibilityLabel("Review this again")
            }
            if canFix, !saved.review.findings.isEmpty {
                Menu("Select") {
                    Button("Suggested") { chosen = nil }
                    Button("All") {
                        chosen = Set(saved.review.findings.map(\.id)).subtracting(saved.dismissed)
                    }
                    Button("None") { chosen = [] }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button(chosenFindings.isEmpty ? "Fix Selected" : "Fix \(chosenFindings.count) Selected") {
                    fix(chosenFindings)
                }
                .buttonStyle(.prominent)
                .disabled(chosenFindings.isEmpty)
                .help("Asks \(agentName) to check and fix these on the branch, commit and push, without merging")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// "4 minutes", "under a minute".
    static func duration(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        switch minutes {
        case 0: return "under a minute"
        case 1: return "1 minute"
        default: return "\(minutes) minutes"
        }
    }

    // MARK: Doing things

    private func write() {
        guard let pr = pullRequest else { return }
        let profile = ClaudeAccounts.shared.profile(store?.claudeAccountID(for: project.id))
        sent = nil
        reviews.write(for: project, pullRequest: pr, baseRef: monitor.snapshot?.baseRef ?? project.baseRef, profile: profile)
    }

    private func fix(_ findings: [PullRequestReview.Finding]) {
        guard !findings.isEmpty else { return }
        sendProblem = terminals?.sendToClaude(PullRequestReview.fixPrompt(findings, number: number), in: project, send: true)
        guard sendProblem == nil else { return }
        reviews.setFixAsked(Set(findings.map(\.id)), for: project, number: number)
        chosen = []
        sent = findings.count == 1 ? "Sent 1 finding to \(agentName)." : "Sent \(findings.count) findings to \(agentName)."
    }

    private func showDiff(_ file: String) {
        store?.openTurnReview(.branch(monitor.snapshot?.branch), file: (project.path as NSString).appendingPathComponent(file), in: project.id)
    }

    private func load() async {
        guard previewDiff == nil, let saved, diffCommit != saved.commit else { return }
        let baseRef = monitor.snapshot?.baseRef ?? project.baseRef
        guard let source = await PullRequestBriefs.source(root: project.url, head: saved.commit, baseRef: baseRef) else { return }
        diff = await Task.detached { ReviewDiff(parsing: source.diff) }.value
        diffCommit = saved.commit
    }
}
