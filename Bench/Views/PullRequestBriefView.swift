import BenchKit
import SwiftUI

/// A pull request's page. It opens on a choice of two reviews, each with
/// the model that writes it: a basic one (below) and a deep one
/// (`PullRequestReviewView`). Nothing is written until you pick.
///
/// The basic review is what merging it does, in plain words, for
/// someone who let their agent do the work and wants to know what they're
/// about to merge. It's laid out around that decision: the gist, a line
/// that says what's left to do, then the things to try, each with the
/// real lines of the diff beside it. What is simply true of the pull
/// request (its checks, its tests, where the change is, what it left
/// alone) sits in a rail to the right, or underneath in a narrow tab.
///
/// The words come from `PullRequestBriefs`, which writes them once when
/// you ask and keeps them with the commit they describe.
struct PullRequestBriefView: View {
    let project: Project
    let monitor: RepoMonitor
    let number: Int
    var briefs = PullRequestBriefs.shared
    var reviews = PullRequestReviews.shared
    /// For a preview drawn on its own: the pull request and its diff.
    var previewPullRequest: PullRequestInfo?
    var previewDiff: ReviewDiff?
    /// False for a tab that doesn't have the keyboard, so 1 and 2 are
    /// left for the one that does.
    var takesKeys = true

    // Optional, so the page can be drawn on its own for a preview.
    @Environment(AppStore.self) private var store: AppStore?
    @Environment(TerminalManager.self) private var terminals: TerminalManager?
    @Environment(PullRequests.self) private var pullRequests: PullRequests?
    @Environment(ClaudeActions.self) private var actions: ClaudeActions?

    @State private var diff: ReviewDiff?
    /// The commit `diff` ends on, so an updated brief gets its own.
    @State private var diffCommit: String?
    /// What the diff says on its own, for the rail.
    @State private var facts: PullRequestFacts?
    /// Concerns you've opened or closed yourself. The rest follow
    /// `isOpen`: only the first thing still to try starts open.
    @State private var toggled: [Int: Bool] = [:]
    @State private var pageWidth: CGFloat = 0
    /// How many commits the pull request has gained since the brief.
    @State private var newCommits: Int?
    /// Why a button's message didn't reach the agent.
    @State private var sendProblem: String?
    /// The review you picked. Nil until you do, which shows whichever
    /// has been written.
    @State var mode: Mode?

    /// The quick brief, or the deep review.
    enum Mode: Hashable { case basic, deep }

    private var shownMode: Mode {
        if let mode { return mode }
        if saved != nil || isWriting { return .basic }
        return hasDeepReview ? .deep : .basic
    }

    private var hasDeepReview: Bool {
        reviews.review(for: project, number: number) != nil || reviews.started(for: project, number: number) != nil
    }

    /// Nothing written, nothing being written, and nothing picked.
    private var isChoosing: Bool {
        mode == nil && saved == nil && !isWriting && !hasDeepReview && pullRequest != nil
    }

    /// The pull request as GitHub has it now, while this branch still has it.
    private var pullRequest: PullRequestInfo? {
        let pr = previewPullRequest ?? pullRequests?.info[project.id]
        return pr?.number == number ? pr : nil
    }

    private var saved: PullRequestBriefs.Saved? { briefs.brief(for: project, number: number) }
    private var isWriting: Bool { briefs.isWriting(for: project, number: number) }
    private var isStale: Bool {
        guard let saved, let head = pullRequest?.headCommit else { return false }
        return saved.commit != head
    }

    var body: some View {
        VStack(spacing: 0) {
            if isChoosing {
                chooser
            } else {
                modeBar
                Divider()
                if shownMode == .deep {
                    PullRequestReviewView(project: project, monitor: monitor, number: number, reviews: reviews,
                                          previewPullRequest: previewPullRequest, previewDiff: previewDiff,
                                          previewCanFix: previewPullRequest != nil)
                } else {
                    summary
                }
            }
        }
        .background(TerminalTheme.shared.canvas)
    }

    /// Basic Review or Deep Review, with a dot while a deep one is being
    /// written, and the model that writes the next of the one shown.
    private var modeBar: some View {
        HStack(spacing: 8) {
            Picker("Show", selection: Binding(get: { shownMode }, set: { mode = $0 })) {
                Text("Basic Review").tag(Mode.basic)
                Text("Deep Review").tag(Mode.deep)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if reviews.started(for: project, number: number) != nil {
                ProgressView().controlSize(.mini)
                    .help("A deep review is running")
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            ReviewModelMenu(kind: shownMode == .deep ? .deep : .basic)
                .padding(.trailing, 14)
        }
        .padding(.vertical, 8)
    }

    // MARK: Picking a review

    /// The two reviews, side by side while there's room. Clicking one
    /// starts it, and so do the 1 and 2 keys.
    private var chooser: some View {
        let basic = ReviewChoice(key: "1", title: "Basic Review", kind: .basic,
                                 text: "What merging this does, in plain English, with a few things to try first.",
                                 note: "Usually under a minute.") { start(.basic) }
        let deep = ReviewChoice(key: "2", title: "Deep Review", kind: .deep,
                                text: "A picky read of the diff and the code around it, looking for bugs, slow code and security holes.",
                                note: "3 to 10 minutes, and a lot more of your plan.") { start(.deep) }
        return VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("Review Pull Request #\(String(number))")
                    .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                if let title = pullRequest?.title, !title.isEmpty {
                    Text(title)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) { basic; deep }
                VStack(spacing: 14) { basic; deep }
            }
            Text("Press 1 or 2 to start.")
                .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                .foregroundStyle(.tertiary)
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.ui))
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ReviewKeys(isOn: takesKeys) { start($0 == 1 ? .basic : .deep) })
    }

    /// Shows a review and has it written.
    private func start(_ kind: Mode) {
        mode = kind
        guard let pr = pullRequest else { return }
        switch kind {
        case .basic: write()
        case .deep:
            let profile = ClaudeAccounts.shared.profile(store?.claudeAccountID(for: project.id))
            reviews.write(for: project, pullRequest: pr, baseRef: monitor.snapshot?.baseRef ?? project.baseRef, profile: profile)
        }
    }

    private var summary: some View {
        VStack(spacing: 0) {
            if let saved {
                ScrollView {
                    page(saved)
                        .frame(maxWidth: isWide ? 940 : 680, alignment: .leading)
                        .padding(.horizontal, 36)
                        .padding(.top, 24)
                        .padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                }
                Divider()
                footer(saved)
            } else {
                waiting
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .task(id: LoadKey(commit: saved?.commit, head: pullRequest?.headCommit)) { await load() }
    }

    /// Room for the rail beside the page.
    private var isWide: Bool { pageWidth >= 900 }

    private var shownDiff: ReviewDiff? { previewDiff ?? diff }
    private var shownFacts: PullRequestFacts? { facts ?? previewDiff.map { PullRequestFacts(diff: $0) } }

    private struct LoadKey: Equatable {
        var commit: String?
        var head: String?
    }

    // MARK: Before there's a brief

    @ViewBuilder private var waiting: some View {
        if isWriting {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading pull request #\(String(number))")
                    .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                Text("Usually under a minute. You can keep working in other tabs.")
                    .font(Theme.TypeScale.font(Theme.TypeScale.ui))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if pullRequest == nil {
            EmptyState(title: "No Pull Request",
                       message: "Pull request #\(String(number)) isn't the one for this branch any more.",
                       symbol: "arrow.triangle.pull")
        } else {
            VStack(spacing: 10) {
                Text(briefs.problem(for: project, number: number) == nil ? "Basic Review" : "Couldn't Write This")
                    .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                Text(briefs.problem(for: project, number: number)
                     ?? "Reads the diff and explains what merging it does, in plain English, with a few things to try first.")
                    .font(Theme.TypeScale.font(Theme.TypeScale.ui))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button(briefs.problem(for: project, number: number) == nil ? "Start Basic Review" : "Try Again") { write() }
                    .buttonStyle(.prominent)
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: The page

    private func page(_ saved: PullRequestBriefs.Saved) -> some View {
        let brief = saved.brief
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                meta(saved)
                Text(brief.headline)
                    .font(Theme.TypeScale.font(19, weight: .semibold))
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
            if isStale || (isWriting && pullRequest != nil) { staleBanner }
            verdictBanner(saved)
            if isWide {
                HStack(alignment: .top, spacing: 28) {
                    main(saved).frame(maxWidth: .infinity, alignment: .leading)
                    rail(saved).frame(width: 250, alignment: .leading)
                }
            } else {
                main(saved)
                Divider()
                rail(saved)
            }
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.ui))
        .lineSpacing(2)
    }

    /// What you do: the things to try, what changes, and what's good to know.
    private func main(_ saved: PullRequestBriefs.Saved) -> some View {
        let brief = saved.brief
        let todos = brief.concerns.filter { $0.level == .check }
        let minors = brief.concerns.filter { $0.level == .minor }
        return VStack(alignment: .leading, spacing: 22) {
            section("Before you merge") {
                if todos.isEmpty {
                    Text("Nothing you need to try.").foregroundStyle(.secondary)
                }
                ForEach(todos) { concern in
                    card(concern, saved: saved)
                }
            }
            if let resolved = saved.resolved, !resolved.isEmpty {
                section("Resolved since the last review") {
                    ForEach(Array(resolved.enumerated()), id: \.offset) { _, title in
                        fact(title, tone: .good)
                    }
                }
            }
            if !brief.changes.isEmpty {
                section("What changes for people using it") {
                    if let kinds = brief.changeKinds {
                        // Each with its kind, in a column of their own.
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                            ForEach(Array(zip(kinds, brief.changes).enumerated()), id: \.offset) { _, change in
                                GridRow {
                                    chip(Self.label(change.0), color: Self.color(change.0)).gridColumnAlignment(.leading)
                                    Text(change.1).textSelection(.enabled)
                                }
                            }
                        }
                    } else {
                        ForEach(Array(brief.changes.enumerated()), id: \.offset) { _, change in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                                Text(change).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if !minors.isEmpty {
                section("Good to know") {
                    ForEach(minors) { concern in
                        card(concern, saved: saved)
                    }
                }
            }
        }
    }

    private func meta(_ saved: PullRequestBriefs.Saved) -> some View {
        HStack(spacing: 6) {
            if let branch = monitor.snapshot?.branch, pullRequest != nil {
                Text(branch).font(.ui(size: Theme.TypeScale.bodySmall, design: .monospaced))
                if let base = pullRequest?.base ?? shortBase {
                    Text("into")
                    Text(base).font(.ui(size: Theme.TypeScale.bodySmall, design: .monospaced))
                }
                Text("·")
            }
            Text(Self.counts(files: saved.files, commits: saved.commits))
            Spacer(minLength: 8)
            if let url = pullRequest?.url {
                Button("Open on GitHub") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.link)
            }
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    static func counts(files: Int, commits: Int) -> String {
        "\(files) \(files == 1 ? "file" : "files"), \(commits) \(commits == 1 ? "commit" : "commits")"
    }

    /// "Read 6 of 7 files in full. Skipped: package-lock.json." for how
    /// much of the pull request the model was shown.
    static func readNote(_ saved: PullRequestBriefs.Saved) -> String {
        func list(_ paths: [String]) -> String {
            let names = paths.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            return paths.count > 2 ? "\(names) and \(paths.count - 2) more" : names
        }
        guard !saved.skipped.isEmpty || !saved.shortened.isEmpty else {
            return saved.files == 1 ? "Read its 1 file in full." : "Read all \(saved.files) files in full."
        }
        let full = max(0, saved.files - saved.skipped.count - saved.shortened.count)
        var parts = ["Read \(full) of \(saved.files) \(saved.files == 1 ? "file" : "files") in full."]
        if !saved.shortened.isEmpty { parts.append("Read in part, because it's a big pull request: \(list(saved.shortened)).") }
        if !saved.skipped.isEmpty { parts.append("Skipped (lockfiles, generated files and pictures): \(list(saved.skipped)).") }
        return parts.joined(separator: " ")
    }

    private var staleBanner: some View {
        HStack(spacing: 10) {
            if isWriting {
                ProgressView().controlSize(.small)
                Text("Reading the latest commits. What's below describes the pull request as it was.")
            } else {
                Text(Self.staleText(newCommits))
                Spacer(minLength: 8)
                Button("Update") { write() }
                    .buttonStyle(.prominent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Status.fill(Theme.Status.remote)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Status.remote.opacity(0.3)))
    }

    static func staleText(_ newCommits: Int?) -> String {
        switch newCommits {
        case 1?: "1 new commit since this was written."
        case let count? where count > 1: "\(count) new commits since this was written."
        default: "This pull request has changed since this was written."
        }
    }

    // MARK: The verdict

    /// The line that answers "can I merge this?": how many things are
    /// left to try, in the risk's color, then why.
    private func verdictBanner(_ saved: PullRequestBriefs.Saved) -> some View {
        let brief = saved.brief
        let color = Self.color(brief.risk)
        let progress = Self.progress(saved)
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            (Text(Self.verdict(todo: progress.todo, left: progress.todo - progress.done, risk: brief.risk))
                .fontWeight(.semibold).foregroundStyle(color)
             + Text(brief.riskNote.isEmpty ? "" : " " + brief.riskNote))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                if progress.todo > 0 {
                    Text("\(progress.done) of \(progress.todo) done").fontWeight(.semibold).monospacedDigit()
                }
                Text(Self.title(brief.risk))
                    .font(Theme.TypeScale.font(Theme.TypeScale.meta))
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Status.fill(color)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(color.opacity(0.28)))
    }

    /// How many things there are to try, and how many are ticked off.
    static func progress(_ saved: PullRequestBriefs.Saved) -> (todo: Int, done: Int) {
        let todos = saved.brief.concerns.filter { $0.level == .check }
        return (todos.count, todos.count { saved.looked.contains($0.id) })
    }

    static func verdict(todo: Int, left: Int, risk: PullRequestBrief.Risk) -> String {
        if todo == 0 {
            switch risk {
            case .low: return "Nothing to try before you merge."
            case .some: return "Nothing specific to try, but give it a read."
            case .high: return "Nothing specific to try, but read this closely."
            }
        }
        if left <= 0 { return "You've tried everything here." }
        if left == todo { return left == 1 ? "1 thing to try before you merge." : "\(left) things to try before you merge." }
        return left == 1 ? "1 more thing to try before you merge." : "\(left) more things to try before you merge."
    }

    static func title(_ risk: PullRequestBrief.Risk) -> String {
        switch risk {
        case .low: "Low risk"
        case .some: "Some risk"
        case .high: "High risk"
        }
    }

    private static func color(_ risk: PullRequestBrief.Risk) -> Color {
        switch risk {
        case .low: Theme.Status.done
        case .some: Theme.Status.waiting
        case .high: Theme.Status.failed
        }
    }

    /// A word in a small rounded box: the kind of a change or a concern.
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

    static func label(_ kind: PullRequestBrief.ChangeKind) -> String {
        switch kind {
        case .new: "New"
        case .changed: "Changed"
        case .removed: "Removed"
        case .inside: "Behind the scenes"
        }
    }

    private static func color(_ kind: PullRequestBrief.ChangeKind) -> Color? {
        switch kind {
        case .new: Theme.Status.done
        case .changed: Theme.Status.remote
        case .removed: Theme.Status.failed
        case .inside: nil
        }
    }

    static func label(_ kind: PullRequestBrief.Concern.Kind) -> String {
        switch kind {
        case .data: "Saved data"
        case .behavior: "Changed behavior"
        case .security: "Security"
        case .dependency: "Dependency"
        case .removed: "Removed code"
        case .untested: "No tests"
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: The rail

    /// What's true of the pull request whatever anyone thinks of it.
    private func rail(_ saved: PullRequestBriefs.Saved) -> some View {
        let facts = shownFacts
        let checks = pullRequest.flatMap(Self.checks)
        let asked = saved.request.flatMap { label in saved.brief.asked.map { (label, $0) } }
        return VStack(alignment: .leading, spacing: 16) {
            if checks != nil || facts != nil || asked != nil {
                section("Backing it up") {
                    if let checks { fact(checks.text, tone: checks.tone) }
                    if let facts {
                        let tests = Self.tests(facts)
                        fact(tests.text, tone: tests.tone)
                    }
                    if let (label, asked) = asked {
                        let done = Self.asked(asked, label: label)
                        fact(done.text, tone: done.tone)
                        ForEach(Array(asked.extras.enumerated()), id: \.offset) { _, extra in
                            fact("Not asked for: " + extra, tone: .extra)
                        }
                    }
                }
                Divider()
            }
            // What it changed goes with the change, and what it didn't
            // goes under "Left alone".
            let leftAlone = facts.map { [Self.dependencies($0), Self.deleted($0)] } ?? []
            section("Where the change is") {
                if let facts {
                    let most = max(1, facts.areas.map(\.size).max() ?? 1)
                    ForEach(facts.areas) { area in
                        areaRow(area, most: most, saved: saved)
                    }
                }
                ForEach(leftAlone.filter { $0.tone != .good }, id: \.text) { fact($0.text, tone: $0.tone) }
                Text(Self.readNote(saved))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if leftAlone.contains(where: { $0.tone == .good }) || !saved.brief.untouched.isEmpty {
                Divider()
                section("Left alone") {
                    ForEach(leftAlone.filter { $0.tone == .good }, id: \.text) { fact($0.text, tone: $0.tone) }
                    if !saved.brief.untouched.isEmpty {
                        Text(saved.brief.untouched).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
    }

    /// How a fact reads: fine, worth knowing, wrong, or neither.
    enum Tone { case good, note, bad, plain, extra }

    private func fact(_ text: String, tone: Tone) -> some View {
        let (symbol, color): (String, Color) = switch tone {
        case .good: ("checkmark", Theme.Status.done)
        case .note: ("exclamationmark", Theme.Status.waiting)
        case .bad: ("xmark", Theme.Status.failed)
        case .plain: ("minus", .secondary)
        case .extra: ("plus", Theme.Status.waiting)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 9, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 11)
                .accessibilityHidden(true)
            Text(text).textSelection(.enabled)
        }
    }

    /// "All 3 checks passed", or nil with no checks to speak of.
    static func checks(_ pr: PullRequestInfo) -> (text: String, tone: Tone)? {
        switch pr.checks {
        case .none: nil
        case .pending: ("Checks running: \(pr.passedCount) of \(pr.totalCount) passed so far", .plain)
        case .passing: (pr.totalCount == 1 ? "Its check passed" : "All \(pr.totalCount) checks passed", .good)
        case .failing: ("Failing: " + pr.failingNames.joined(separator: ", "), .bad)
        }
    }

    /// "Does what #118 asked", or how it falls short.
    static func asked(_ asked: PullRequestBrief.Asked, label: String) -> (text: String, tone: Tone) {
        let missing = asked.missing.isEmpty ? "" : ". " + asked.missing
        switch asked.done {
        case .yes: return ("Does what \(label) asked", .good)
        case .partly: return ("Does part of what \(label) asked" + missing, .note)
        case .no: return ("Doesn't do what \(label) asked" + missing, .bad)
        }
    }

    static func tests(_ facts: PullRequestFacts) -> (text: String, tone: Tone) {
        func count(_ number: Int) -> String { "\(number) \(number == 1 ? "test" : "tests")" }
        if facts.testsAdded > 0, facts.testsRemoved > 0 {
            return ("\(count(facts.testsAdded)) added, \(facts.testsRemoved) removed", .note)
        }
        if facts.testsAdded > 0 { return ("\(count(facts.testsAdded)) added, none removed", .good) }
        if facts.testsRemoved > 0 { return ("\(count(facts.testsRemoved)) removed, none added", .note) }
        if facts.testFiles > 0 {
            return ("Tests changed in \(facts.testFiles) \(facts.testFiles == 1 ? "file" : "files")", .plain)
        }
        return ("No tests added or changed", .plain)
    }

    static func dependencies(_ facts: PullRequestFacts) -> (text: String, tone: Tone) {
        guard !facts.dependencyFiles.isEmpty else { return ("No dependency changes", .good) }
        return ("Dependencies changed: " + names(facts.dependencyFiles), .note)
    }

    static func deleted(_ facts: PullRequestFacts) -> (text: String, tone: Tone) {
        guard !facts.deletedFiles.isEmpty else { return ("No files deleted", .good) }
        let count = facts.deletedFiles.count
        return ("\(count) \(count == 1 ? "file" : "files") deleted: " + names(facts.deletedFiles), .note)
    }

    private static func names(_ paths: [String]) -> String {
        let names = paths.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        return paths.count > 2 ? "\(names) and \(paths.count - 2) more" : names
    }

    /// One area of the change: its name, how big it is beside the rest,
    /// and whether something to try is in it. Opens the diff there.
    private func areaRow(_ area: PullRequestFacts.Area, most: Int, saved: PullRequestBriefs.Saved) -> some View {
        let todos = saved.brief.concerns.filter { concern in
            concern.level == .check && !saved.looked.contains(concern.id)
                && concern.file.map { file in area.paths.contains { PullRequestFacts.same($0, file) } } == true
        }
        // The file with something to try in it, or the first.
        let target = todos.first?.file.flatMap { file in area.paths.first { PullRequestFacts.same($0, file) } } ?? area.paths.first
        let tint = Theme.Status.waiting
        return Button {
            if let target { showDiff(target) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(area.name).lineLimit(1).truncationMode(.head)
                    if !todos.isEmpty {
                        Text("\(todos.count) to try").foregroundStyle(tint).fontWeight(.semibold).fixedSize()
                    }
                    Spacer(minLength: 6)
                    Text(Self.size(area)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                Capsule().fill(Theme.Fill.hairline).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(todos.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
                                .frame(width: max(4, proxy.size.width * CGFloat(area.size) / CGFloat(most)))
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store == nil)
        .help("Show this part of the diff")
        .accessibilityLabel("\(area.name), \(Self.size(area))\(todos.isEmpty ? "" : ", \(todos.count) to try")")
    }

    /// "4 files · +312 −9".
    static func size(_ area: PullRequestFacts.Area) -> String {
        var text = "\(area.paths.count) \(area.paths.count == 1 ? "file" : "files") · +\(area.additions)"
        if area.deletions > 0 { text += " −\(area.deletions)" }
        return text
    }

    // MARK: Concerns

    /// Whether a concern shows its details. Until you open or close one
    /// yourself, only the first thing still to try is open.
    private func isOpen(_ concern: PullRequestBrief.Concern, saved: PullRequestBriefs.Saved) -> Bool {
        if let chosen = toggled[concern.id] { return chosen }
        let next = saved.brief.concerns.first { $0.level == .check && !saved.looked.contains($0.id) }
        return next?.id == concern.id
    }

    /// One concern. Something to try leads with what to do and has a box
    /// to tick; a minor one is a line you can open.
    private func card(_ concern: PullRequestBrief.Concern, saved: PullRequestBriefs.Saved) -> some View {
        let isCheck = concern.level == .check
        let looked = saved.looked.contains(concern.id)
        // What to do comes first when the brief says what that is.
        let leadsWithAction = isCheck && !concern.howToCheck.isEmpty
        let hasMore = !concern.what.isEmpty || !concern.why.isEmpty || !concern.howToCheck.isEmpty || concern.file != nil
        let isOpen = hasMore && isOpen(concern, saved: saved)
        let tint = Theme.Status.waiting
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if isCheck {
                Button {
                    briefs.setLooked(!looked, concern: concern.id, for: project, number: number)
                } label: {
                    Image(benchSymbol: looked ? "checkmark.square.fill" : "square")
                        .font(.ui(size: 15))
                        .foregroundStyle(looked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .help(looked ? "Mark as not tried" : "Mark as tried")
                .accessibilityLabel(looked ? "Tried" : "Not tried")
            }
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    guard hasMore else { return }
                    toggled[concern.id] = !isOpen
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Group {
                            if leadsWithAction {
                                Text(concern.howToCheck).fontWeight(.semibold)
                            } else {
                                Text(concern.title).fontWeight(.semibold)
                                    + Text(isOpen || concern.what.isEmpty ? "" : "  " + concern.what).foregroundStyle(.secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let kind = concern.kind {
                            chip(Self.label(kind), color: isCheck && !looked ? tint : nil)
                        }
                        if hasMore {
                            Image(benchSymbol: "chevron.right")
                                .font(.ui(size: 9, weight: .bold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(hasMore ? (isOpen ? "Hides the details" : "Shows the details") : "")
                // The gap above the details is theirs, so a closed card
                // has none of it.
                Fold(isOpen: isOpen) {
                    details(concern, saved: saved, leadsWithAction: leadsWithAction).padding(.top, 10)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(isCheck && !looked ? Theme.Status.fill(tint).opacity(0.6) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(isCheck && !looked ? tint.opacity(0.3) : Theme.Fill.hairline))
    }

    private func details(_ concern: PullRequestBrief.Concern, saved: PullRequestBriefs.Saved, leadsWithAction: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if leadsWithAction {
                // The action is the card's first line, so the rest reads
                // as one paragraph under it: what it is, then why.
                (Text(Self.sentence(concern.title)).fontWeight(.semibold)
                 + Text([concern.what, concern.why].filter { !$0.isEmpty }.map { " " + $0 }.joined()))
                    .textSelection(.enabled)
            } else {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    row("What", concern.what)
                    row("Why it matters", concern.why)
                    row("How to check", concern.howToCheck)
                }
            }
            if let file = concern.file, saved.shortened.contains(where: { PullRequestFacts.same($0, file) }) {
                Text("Only part of this file was read, so there may be more to it.")
                    .foregroundStyle(Theme.Status.waiting)
            }
            if let lines = shownDiff.flatMap({ PullRequestBrief.excerpt(for: concern, in: $0) }), let file = concern.file {
                DiffExcerpt(lines: lines, file: file)
            }
            let fixAsked = saved.fixAsked?.contains(concern.id) == true
            if fixAsked {
                Text(Self.fixStatus(agent: agentName, newCommits: isStale ? newCommits : 0))
                    .foregroundStyle(.secondary)
            }
            let showsDiff = concern.file != nil && store != nil
            let canFix = terminals != nil && (pullRequest?.state == .open || pullRequest?.state == .draft)
            if showsDiff || canFix {
                HStack(spacing: 8) {
                    if showsDiff, let file = concern.file {
                        Button("Show the Full Diff") { showDiff(file) }
                    }
                    if canFix {
                        Button(fixAsked ? "Ask Again" : "Ask \(agentName) to Fix This") { askToFix(concern) }
                            .help("Asks the agent to fix this on the branch, commit and push, without merging")
                    }
                }
                .controlSize(.small)
            }
        }
    }

    /// What became of asking the agent to fix a concern. Whether new
    /// commits fixed it is for the next brief to say.
    static func fixStatus(agent: String, newCommits: Int?) -> String {
        switch newCommits {
        case 0?: "You asked \(agent) to fix this. No new commits yet."
        case 1?: "You asked \(agent) to fix this, and there's 1 new commit since. Update to see if it's resolved."
        case let count?: "You asked \(agent) to fix this, and there are \(count) new commits since. Update to see if it's resolved."
        case nil: "You asked \(agent) to fix this, and the pull request has changed since. Update to see if it's resolved."
        }
    }

    /// A title as a sentence: with a full stop when it has no ending of its own.
    static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?".contains(last) ? text : text + "."
    }

    @ViewBuilder private func row(_ label: String, _ text: String) -> some View {
        if !text.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                Text(text).textSelection(.enabled)
            }
        }
    }

    static func excerptTitle(file: String, lines: [DiffLine]) -> String {
        let name = (file as NSString).lastPathComponent
        guard let number = lines.first(where: { $0.kind == .added })?.newNumber
                ?? lines.first(where: { $0.kind == .removed })?.oldNumber else { return name }
        return "\(name) · line \(number)"
    }

    // MARK: Footer

    private func footer(_ saved: PullRequestBriefs.Saved) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("Written by \(saved.writer) from the diff, \(Self.ago(saved.writtenAt, now: context.date)).")
                }
                if let sendProblem {
                    Text(sendProblem).foregroundStyle(Theme.Status.failed)
                } else if let pr = pullRequest, let state = Self.state(pr) {
                    Text(state)
                }
            }
            .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer(minLength: 8)
            if pullRequest != nil, !isWriting {
                Button { write() } label: { BenchIcon("arrow.clockwise") }
                    .buttonStyle(.borderlessIcon)
                    .help("Write this again")
                    .accessibilityLabel("Write this again")
            }
            if terminals != nil {
                Button("Ask \(agentName) About This") { ask() }
                    .help("Starts a message to the agent about this pull request, for you to finish")
            }
            if let pr = pullRequest, pr.state == .open || pr.state == .draft, Self.progress(saved).todo > 0 {
                let progress = Self.progress(saved)
                Text("\(progress.done) of \(progress.todo) tried")
                    .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            mergeButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// "just now", "2 minutes ago", "yesterday".
    static func ago(_ date: Date, now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// "Merged", or nil for a pull request that's open and ready.
    static func state(_ pr: PullRequestInfo) -> String? {
        switch pr.state {
        case .merged: "Merged."
        case .closed: "Closed without merging."
        case .draft: "A draft: mark it ready on GitHub to merge it."
        case .open: nil
        }
    }

    /// Merge, by the pull request's checks, the way the Changes panel's
    /// button goes: now once they've passed, when they pass while they
    /// run, and not at all while they fail.
    @ViewBuilder private var mergeButton: some View {
        if let pr = pullRequest, pr.state == .open || pr.state == .draft, terminals != nil,
           let action = actions?.all.first(where: { $0.role == .merge }) {
            let prompt = action.filledPrompt(branch: monitor.snapshot?.branch, base: pr.base ?? shortBase, pullRequest: pr.number)
            let waits = pullRequests?.mergeWhenReady[project.id] != nil
            if pr.checks == .pending, waits {
                Button("Cancel Merge") { pullRequests?.cancelMerge(project.id) }
                    .buttonStyle(.secondary)
                    .help("Stop waiting to merge #\(pr.number)")
            } else if pr.checks == .pending {
                Button("Merge When Ready") { pullRequests?.mergeWhenReady(project.id, prompt: prompt) }
                    .buttonStyle(.prominent)
                    .help("Workbench waits for the checks to pass, then asks the agent: \(prompt)")
            } else {
                Button(action.name) { sendProblem = terminals?.sendToClaude(prompt, in: project, send: true) }
                    .buttonStyle(.prominent)
                    .disabled(pr.state == .draft || pr.checks == .failing)
                    .help(pr.state == .draft ? "#\(pr.number) is a draft" : pr.checks == .failing ? "Its checks are failing" : "Asks the agent: \(prompt)")
            }
        }
    }

    // MARK: Doing things

    private var agentName: String { terminals?.agentName(in: project) ?? "the Agent" }

    /// The base without its remote: "main" for "origin/main".
    private var shortBase: String? {
        guard let base = monitor.snapshot?.baseRef else { return nil }
        for remote in [monitor.snapshot?.remoteName, "origin"].compactMap({ $0 }) where base.hasPrefix(remote + "/") {
            return String(base.dropFirst(remote.count + 1))
        }
        return base
    }

    private func write() {
        guard let pr = pullRequest else { return }
        let profile = ClaudeAccounts.shared.profile(store?.claudeAccountID(for: project.id))
        briefs.write(for: project, pullRequest: pr, baseRef: monitor.snapshot?.baseRef ?? project.baseRef, profile: profile)
    }

    private func showDiff(_ file: String) {
        store?.openTurnReview(.branch(monitor.snapshot?.branch), file: (project.path as NSString).appendingPathComponent(file), in: project.id)
    }

    private func ask() {
        sendProblem = terminals?.sendToClaude("About pull request #\(number): ", in: project)
    }

    private func askToFix(_ concern: PullRequestBrief.Concern) {
        sendProblem = terminals?.sendToClaude(Self.fixPrompt(concern, number: number), in: project, send: true)
        if sendProblem == nil { briefs.setFixAsked(concern: concern.id, for: project, number: number) }
    }

    static func fixPrompt(_ concern: PullRequestBrief.Concern, number: Int) -> String {
        var text = "A review of pull request #\(number) raised this: \(concern.title)."
        for part in [concern.what, concern.why] where !part.isEmpty { text += " " + part }
        if let file = concern.file { text += " It's in \(file)." }
        return text + " Check whether that's right. If it is, fix it on this branch, commit and push. Don't merge."
    }

    /// The pull request's diff, for the lines beside each concern, and
    /// how far it has moved on since the brief.
    private func load() async {
        guard previewDiff == nil, let saved else { return }
        let root = project.url
        let baseRef = monitor.snapshot?.baseRef ?? project.baseRef
        if diffCommit != saved.commit, let source = await PullRequestBriefs.source(root: root, head: saved.commit, baseRef: baseRef) {
            let read = await Task.detached {
                let diff = ReviewDiff(parsing: source.diff)
                return (diff, PullRequestFacts(diff: diff))
            }.value
            diff = read.0
            facts = read.1
            diffCommit = saved.commit
        }
        if let head = pullRequest?.headCommit, head != saved.commit {
            let count = await GitClient(root: root).optionalString(["rev-list", "--count", "\(saved.commit)..\(head)"])
            newCommits = count.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        } else {
            newCommits = nil
        }
    }
}

/// One of the two reviews to pick from: its name and key, what it's for
/// and what it costs, with the model that writes it underneath.
private struct ReviewChoice: View {
    let key: String
    let title: String
    let kind: ReviewModels.Kind
    let text: String
    let note: String
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(spacing: 8) {
            Button(action: start) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                        Spacer(minLength: 8)
                        Text(key)
                            .font(.ui(size: Theme.TypeScale.meta, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Theme.Fill.hairline))
                            .accessibilityHidden(true)
                    }
                    Text(text)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(note)
                        .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                        .foregroundStyle(.tertiary)
                }
                .lineSpacing(2)
                .padding(16)
                .frame(width: 290, height: 150, alignment: .topLeading)
                .background(shape.fill(hovering ? Theme.Fill.selected : Theme.Fill.subtle))
                .overlay(shape.strokeBorder(Theme.Fill.hairline))
                .contentShape(shape)
            }
            .buttonStyle(.pressable)
            .onHover { hovering = $0 }
            .accessibilityLabel(title)
            .accessibilityHint("\(text) \(note) Or press \(key).")
            ReviewModelMenu(kind: kind)
        }
    }
}

/// A few lines of the real diff, the way the diff view colors them, under
/// the file's name and line.
struct DiffExcerpt: View {
    let lines: [DiffLine]
    let file: String

    var body: some View {
        // Without the indentation every line shares, so more of each fits.
        let indent = lines.filter { !$0.text.allSatisfy(\.isWhitespace) }.map { $0.text.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        VStack(alignment: .leading, spacing: 0) {
            Text(PullRequestBriefView.excerptTitle(file: file, lines: lines))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            ForEach(lines) { line in
                let mark = line.kind == .added ? "+" : line.kind == .removed ? "-" : " "
                let color = line.kind == .added ? Theme.Status.done : line.kind == .removed ? Theme.Status.failed : nil
                Text(verbatim: "\(mark) \(line.text.dropFirst(min(indent, line.text.count)))")
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 1.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(color?.opacity(0.10) ?? .clear)
            }
        }
        .font(.ui(size: 11.5, design: .monospaced))
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Fill.subtle))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// The page for a made-up pull request, up to date and out of date, drawn to PNGs.
/// BENCH_RENDER_PR_BRIEF=<folder>.
enum PullRequestBriefPreview {
    static let diff = """
        diff --git a/Recipes/RecipeStore.swift b/Recipes/RecipeStore.swift
        --- a/Recipes/RecipeStore.swift
        +++ b/Recipes/RecipeStore.swift
        @@ -46,5 +46,5 @@ final class RecipeStore {
             func save() throws {
                 let encoder = JSONEncoder()
        -        try encoder.encode(recipes).write(to: file)
        +        try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)
             }
         }
        diff --git a/Recipes/List/ShoppingList.swift b/Recipes/List/ShoppingList.swift
        new file mode 100644
        --- /dev/null
        +++ b/Recipes/List/ShoppingList.swift
        @@ -0,0 +1,6 @@
        +final class ShoppingList {
        +    var items: [Item] = []
        +    func add(_ recipe: Recipe) { items += recipe.ingredients.map(Item.init) }
        +    func remove(_ recipe: Recipe) { items.removeAll { $0.recipe == recipe.id } }
        +    func toggle(_ item: Item) { item.isChecked.toggle() }
        +}
        diff --git a/Recipes/List/ShoppingListView.swift b/Recipes/List/ShoppingListView.swift
        new file mode 100644
        --- /dev/null
        +++ b/Recipes/List/ShoppingListView.swift
        @@ -0,0 +1,5 @@
        +struct ShoppingListView: View {
        +    var body: some View {
        +        List(list.items) { ItemRow(item: $0) }
        +    }
        +}
        diff --git a/RecipesTests/ShoppingListTests.swift b/RecipesTests/ShoppingListTests.swift
        new file mode 100644
        --- /dev/null
        +++ b/RecipesTests/ShoppingListTests.swift
        @@ -0,0 +1,4 @@
        +@Test func addingARecipeAddsItsIngredients() {}
        +@Test func removingARecipeRemovesItsItems() {}
        +@Test func checkedItemsStayChecked() {}
        +@Test func theListIsSavedWithTheRecipes() {}
        diff --git a/package-lock.json b/package-lock.json
        --- a/package-lock.json
        +++ b/package-lock.json
        @@ -1,2 +1,2 @@
        -  "version": "1.0.0",
        +  "version": "1.1.0",
        """

    static let brief = PullRequestBrief(
        headline: "Adds a shopping list, with an Add to List button on every recipe and a screen for checking items off.",
        risk: .some,
        riskNote: "Mostly new code that nothing else depends on. One change touches how recipes are saved, and that is the part to read.",
        changes: ["Each recipe has a new Add to Shopping List button that adds all of its ingredients.",
                  "A new Shopping List screen sits in the tab bar. Items can be checked off, and they stay checked after a relaunch.",
                  "Deleting a recipe now also removes its items from the list."],
        changeKinds: [.new, .new, .changed],
        concerns: [
            .init(id: 0, level: .check, kind: .data, title: "The saved file format changed",
                  what: "The shopping list is now written into the same file as the recipes.",
                  why: "An older version of the app can't read the new file. Anyone who goes back a version would see an empty recipe list.",
                  howToCheck: "Open the app with your existing recipes and make sure they all still load.",
                  file: "Recipes/RecipeStore.swift", quote: "try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)"),
            .init(id: 1, level: .minor, kind: .behavior, title: "Items disappear without asking",
                  what: "Deleting a recipe clears its list items, checked or not.", why: "Someone could lose a list they were using."),
            .init(id: 2, level: .minor, kind: .untested, title: "The new screen has no tests", what: "The list's logic has 6 tests. The screen itself has none."),
        ],
        untouched: "Sync, recipe editing, search and settings are unchanged.",
        asked: .init(done: .yes, extras: ["Deleting a recipe clears its list items."]))

    static let review = PullRequestReview(
        summary: "The list logic is solid, but the new save path can lose recipes, and the list view sorts on every redraw.",
        findings: [
            .init(id: 0, category: .bug, severity: .critical, title: "A failed save leaves the file empty",
                  detail: "save() encodes straight into write(to:) without .atomic, so a crash or full disk mid-write truncates recipes.json.",
                  impact: "Someone could open the app to find every recipe gone.",
                  fix: "Write with the .atomic option, or to a temporary file that replaces the old one.",
                  file: "Recipes/RecipeStore.swift", line: 49,
                  quote: "try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)"),
            .init(id: 1, category: .performance, severity: .high, title: "Saving runs on the main thread",
                  detail: "toggle() calls save() synchronously from the view, encoding every recipe each time an item is checked.",
                  impact: "Checking items off stutters for people with a lot of recipes.",
                  fix: "Debounce saves and encode on a background task.", file: "Recipes/List/ShoppingList.swift", line: 5,
                  quote: "func toggle(_ item: Item) { item.isChecked.toggle() }"),
            .init(id: 2, category: .bug, severity: .medium, title: "Removing one recipe drops shared items",
                  detail: "remove(_:) filters by recipe id, but merged items keep only the first recipe's id.",
                  impact: "Two recipes that both need eggs lose the eggs when either is removed.",
                  fix: "Track every recipe an item came from.", file: "Recipes/List/ShoppingList.swift", line: 4,
                  quote: "func remove(_ recipe: Recipe) { items.removeAll { $0.recipe == recipe.id } }"),
            .init(id: 3, category: .security, severity: .low, confidence: .low, title: "Shared lists are written world-readable",
                  detail: "The file is created with default permissions in a shared container.",
                  impact: "Other apps in the group could read the list.", fix: "Set file protection when writing."),
        ])

    static func render(to folder: URL) {
        _ = NSApplication.shared
        let project = Project(path: "/tmp/recipes")
        let monitor = RepoMonitor(project: project)
        let briefs = PullRequestBriefs(file: folder.appendingPathComponent("pr-briefs-preview.json"))
        let reviews = PullRequestReviews(file: folder.appendingPathComponent("pr-reviews-preview.json"))
        reviews.setForTesting(.init(key: PullRequestBriefs.key(root: project.url, number: 42), number: 42, commit: "abc", review: review,
                                    writtenAt: Date().addingTimeInterval(-300), seconds: 260, writer: "Claude", files: 5, commits: 5,
                                    fixAsked: [2], resolved: ["Checked items were lost on relaunch"]))
        let emptyReviews = PullRequestReviews(file: folder.appendingPathComponent("pr-reviews-empty.json"))
        briefs.setForTesting(.init(key: PullRequestBriefs.key(root: project.url, number: 42), number: 42, commit: "abc", brief: brief,
                                   writtenAt: Date().addingTimeInterval(-120), writer: "Claude", files: 5, commits: 5,
                                   skipped: ["package-lock.json"], request: "#118",
                                   resolved: ["Checked items were lost on relaunch"], fixAsked: [0]))
        var pr = PullRequestInfo(number: 42, title: "Add a shopping list", url: URL(string: "https://github.com")!, state: .open, checks: .passing)
        pr.totalCount = 3
        pr.passedCount = 3
        let emptyBriefs = PullRequestBriefs(file: folder.appendingPathComponent("pr-briefs-empty.json"))
        let pages: [(String, String, Double, PullRequestBriefView.Mode?, PullRequestBriefs, PullRequestReviews)] = [
            ("", "abc", 1040, .basic, briefs, reviews), ("-stale", "def", 1040, .basic, briefs, reviews),
            ("-narrow", "abc", 720, .basic, briefs, reviews),
            ("-deep", "abc", 1040, .deep, briefs, reviews), ("-deep-stale", "def", 1040, .deep, briefs, reviews),
            ("-deep-start", "abc", 1040, .deep, briefs, emptyReviews),
            ("-choose", "abc", 1040, nil, emptyBriefs, emptyReviews), ("-choose-narrow", "abc", 560, nil, emptyBriefs, emptyReviews),
            ("-basic-start", "abc", 1040, .basic, emptyBriefs, emptyReviews),
        ]
        for (name, head, width, pageMode, briefs, reviews) in pages {
            pr.headCommit = head
            // Light only: drawn on its own, the page's background comes from
            // the terminal theme, which a dark window here wouldn't match.
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let size = NSSize(width: width, height: 900)
                let view = PullRequestBriefView(project: project, monitor: monitor, number: 42, briefs: briefs, reviews: reviews,
                                                previewPullRequest: pr, previewDiff: ReviewDiff(parsing: diff), mode: pageMode)
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                host.setFrameSize(size)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("pr-brief\(name)-\(mode).png"))
            }
        }
    }
}
#endif
