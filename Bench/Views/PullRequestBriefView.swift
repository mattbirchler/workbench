import BenchKit
import SwiftUI

/// A pull request's page: what merging it does, in plain words, for
/// someone who let their agent do the work and wants to know what they're
/// about to merge. One column, read top to bottom: the gist, how risky it
/// is, what changes for the people using the product, then a card for
/// each thing worth a look, with the real lines of the diff beside it.
///
/// The words come from `PullRequestBriefs`, which writes them once when
/// you ask and keeps them with the commit they describe.
struct PullRequestBriefView: View {
    let project: Project
    let monitor: RepoMonitor
    let number: Int
    var briefs = PullRequestBriefs.shared
    /// For a preview drawn on its own: the pull request and its diff.
    var previewPullRequest: PullRequestInfo?
    var previewDiff: ReviewDiff?

    // Optional, so the page can be drawn on its own for a preview.
    @Environment(AppStore.self) private var store: AppStore?
    @Environment(TerminalManager.self) private var terminals: TerminalManager?
    @Environment(PullRequests.self) private var pullRequests: PullRequests?
    @Environment(ClaudeActions.self) private var actions: ClaudeActions?

    @State private var diff: ReviewDiff?
    /// Minor concerns opened to show their details.
    @State private var opened: Set<Int> = []
    /// How many commits the pull request has gained since the brief.
    @State private var newCommits: Int?
    /// Why a button's message didn't reach the agent.
    @State private var sendProblem: String?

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
            if let saved {
                ScrollView {
                    page(saved)
                        .frame(maxWidth: 680, alignment: .leading)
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
        .background(TerminalTheme.shared.canvas)
        .task(id: LoadKey(commit: saved?.commit, head: pullRequest?.headCommit)) { await load() }
    }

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
                Text(briefs.problem(for: project, number: number) == nil ? "Pull Request #\(String(number))" : "Couldn't Write This")
                    .font(Theme.TypeScale.font(Theme.TypeScale.title, weight: .semibold))
                Text(briefs.problem(for: project, number: number)
                     ?? "Your agent reads the diff and explains what merging it does, in plain English.")
                    .font(Theme.TypeScale.font(Theme.TypeScale.ui))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button(briefs.problem(for: project, number: number) == nil ? "Explain This Pull Request" : "Try Again") { write() }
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
        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                meta(saved)
                Text(brief.headline)
                    .font(Theme.TypeScale.font(21, weight: .semibold))
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
            if isStale || (isWriting && pullRequest != nil) { staleBanner }
            riskBanner(brief)
            if !brief.changes.isEmpty {
                section("What changes for people using it") {
                    ForEach(Array(brief.changes.enumerated()), id: \.offset) { _, change in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                            Text(change).textSelection(.enabled)
                        }
                    }
                }
            }
            section("Worth a look before you merge") {
                if brief.concerns.isEmpty {
                    Text("Nothing stood out.").foregroundStyle(.secondary)
                }
                ForEach(brief.concerns) { concern in
                    card(concern, saved: saved)
                }
            }
            if !brief.untouched.isEmpty {
                section("Not touched") {
                    Text(brief.untouched).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if let note = Self.unreadNote(saved) {
                Text(note)
                    .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
            }
        }
        .font(Theme.TypeScale.font(Theme.TypeScale.ui))
        .lineSpacing(2)
    }

    private func meta(_ saved: PullRequestBriefs.Saved) -> some View {
        HStack(spacing: 6) {
            if let branch = monitor.snapshot?.branch, pullRequest != nil {
                Text(branch).font(.ui(size: Theme.TypeScale.bodySmall, design: .monospaced))
                if let base = shortBase {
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

    /// "Not read: package-lock.json and 2 more." for what the model wasn't shown.
    static func unreadNote(_ saved: PullRequestBriefs.Saved) -> String? {
        func list(_ paths: [String]) -> String {
            let names = paths.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            return paths.count > 2 ? "\(names) and \(paths.count - 2) more" : names
        }
        var parts: [String] = []
        if !saved.skipped.isEmpty { parts.append("Not read (lockfiles, generated files and pictures): \(list(saved.skipped)).") }
        if !saved.shortened.isEmpty { parts.append("This is a big pull request, so these were read only in part: \(list(saved.shortened)).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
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

    private func riskBanner(_ brief: PullRequestBrief) -> some View {
        let color = Self.color(brief.risk)
        let level = switch brief.risk { case .low: 1; case .some: 2; case .high: 3 }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 3) {
                ForEach(1...3, id: \.self) { step in
                    Capsule().fill(step <= level ? AnyShapeStyle(color) : AnyShapeStyle(Color.primary.opacity(0.15)))
                        .frame(width: 18, height: 6)
                }
            }
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            .accessibilityElement()
            .accessibilityLabel("Risk level \(level) of 3")
            (Text(Self.title(brief.risk)).fontWeight(.semibold).foregroundStyle(color) + Text(brief.riskNote.isEmpty ? "" : " " + brief.riskNote))
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Status.fill(color)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(color.opacity(0.28)))
    }

    static func title(_ risk: PullRequestBrief.Risk) -> String {
        switch risk {
        case .low: "Low risk."
        case .some: "Some risk."
        case .high: "High risk."
        }
    }

    private static func color(_ risk: PullRequestBrief.Risk) -> Color {
        switch risk {
        case .low: Theme.Status.done
        case .some: Theme.Status.waiting
        case .high: Theme.Status.failed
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

    // MARK: Concerns

    /// One thing to look at. The ones to check start open; a minor one
    /// is a line you can open.
    private func card(_ concern: PullRequestBrief.Concern, saved: PullRequestBriefs.Saved) -> some View {
        let isCheck = concern.level == .check
        let looked = saved.looked.contains(concern.id)
        let hasMore = !concern.why.isEmpty || !concern.howToCheck.isEmpty || concern.file != nil
        let isOpen = isCheck ? !looked || opened.contains(concern.id) : opened.contains(concern.id)
        let tint = Theme.Status.waiting
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                briefs.setLooked(!looked, concern: concern.id, for: project, number: number)
            } label: {
                Image(systemName: looked ? "checkmark.square.fill" : "square")
                    .font(.ui(size: 15))
                    .foregroundStyle(looked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help(looked ? "Mark as not looked at" : "Mark as looked at")
            .accessibilityLabel(looked ? "Looked at" : "Not looked at")
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    guard hasMore else { return }
                    if opened.contains(concern.id) { opened.remove(concern.id) } else { opened.insert(concern.id) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        (Text(concern.title).fontWeight(.semibold)
                         + Text(isOpen || concern.what.isEmpty ? "" : "  " + concern.what).foregroundStyle(.secondary))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(isCheck ? "Check" : "Minor")
                            .font(.ui(size: Theme.TypeScale.micro, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(isCheck ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .fill(isCheck ? Theme.Status.fill(tint) : Theme.Fill.hairline))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(hasMore ? (isOpen ? "Hides the details" : "Shows the details") : "")
                // The gap above the details is theirs, so a closed card
                // has none of it.
                Fold(isOpen: isOpen) {
                    details(concern).padding(.top, 10)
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

    private func details(_ concern: PullRequestBrief.Concern) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                row("What", concern.what)
                row("Why it matters", concern.why)
                row("How to check", concern.howToCheck)
            }
            if let lines = (previewDiff ?? diff).flatMap({ PullRequestBrief.excerpt(for: concern, in: $0) }), let file = concern.file {
                excerpt(lines, file: file)
            }
            let showsDiff = concern.file != nil && store != nil
            let canFix = terminals != nil && (pullRequest?.state == .open || pullRequest?.state == .draft)
            if showsDiff || canFix {
                HStack(spacing: 8) {
                    if showsDiff, let file = concern.file {
                        Button("Show the Full Diff") { showDiff(file) }
                    }
                    if canFix {
                        Button("Ask \(agentName) to Fix This") { askToFix(concern) }
                            .help("Asks the agent to fix this on the branch, commit and push, without merging")
                    }
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func row(_ label: String, _ text: String) -> some View {
        if !text.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                Text(text).textSelection(.enabled)
            }
        }
    }

    /// A few lines of the real diff, the way the diff view colors them.
    private func excerpt(_ lines: [DiffLine], file: String) -> some View {
        // Without the indentation every line shares, so more of each fits.
        let indent = lines.filter { !$0.text.allSatisfy(\.isWhitespace) }.map { $0.text.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            Text(Self.excerptTitle(file: file, lines: lines))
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
                } else if let pr = pullRequest, let checks = Self.status(pr) {
                    Text(checks)
                }
            }
            .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer(minLength: 8)
            if pullRequest != nil, !isWriting {
                Button { write() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Write this again")
                    .accessibilityLabel("Write this again")
            }
            if terminals != nil {
                Button("Ask \(agentName) About This") { ask() }
                    .help("Starts a message to the agent about this pull request, for you to finish")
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

    /// "All 3 checks passed", "Merged", or nil with nothing to say.
    static func status(_ pr: PullRequestInfo) -> String? {
        switch pr.state {
        case .merged: return "Merged."
        case .closed: return "Closed without merging."
        case .draft: return "A draft: mark it ready on GitHub to merge it."
        case .open: break
        }
        switch pr.checks {
        case .none: return nil
        case .pending: return "Checks running: \(pr.passedCount) of \(pr.totalCount) passed so far."
        case .passing: return pr.totalCount == 1 ? "Its check passed." : "All \(pr.totalCount) checks passed."
        case .failing: return "Failing: " + pr.failingNames.joined(separator: ", ")
        }
    }

    /// Merge, by the pull request's checks, the way the Changes panel's
    /// button goes: now once they've passed, when they pass while they
    /// run, and not at all while they fail.
    @ViewBuilder private var mergeButton: some View {
        if let pr = pullRequest, pr.state == .open || pr.state == .draft, terminals != nil,
           let action = actions?.all.first(where: { $0.role == .merge }) {
            let prompt = action.filledPrompt(branch: monitor.snapshot?.branch, base: shortBase, pullRequest: pr.number)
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
        if diff == nil, let source = await PullRequestBriefs.source(root: root, head: saved.commit, baseRef: baseRef) {
            diff = await Task.detached { ReviewDiff(parsing: source.diff) }.value
        }
        if let head = pullRequest?.headCommit, head != saved.commit {
            let count = await GitClient(root: root).optionalString(["rev-list", "--count", "\(saved.commit)..\(head)"])
            newCommits = count.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        } else {
            newCommits = nil
        }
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
        """

    static let brief = PullRequestBrief(
        headline: "Adds a shopping list. Every recipe gets an Add to List button, and there is a new screen for checking items off.",
        risk: .some,
        riskNote: "Mostly new code that nothing else depends on. One change touches how recipes are saved, and that is the part to read.",
        changes: ["Each recipe has a new Add to Shopping List button that adds all of its ingredients.",
                  "A new Shopping List screen sits in the tab bar. Items can be checked off, and they stay checked after a relaunch.",
                  "Deleting a recipe now also removes its items from the list."],
        concerns: [
            .init(id: 0, level: .check, title: "The saved file format changed",
                  what: "The shopping list is now written into the same file as the recipes.",
                  why: "An older version of the app can't read the new file. Anyone who goes back a version would see an empty recipe list.",
                  howToCheck: "Open the app with your existing recipes and make sure they all still load.",
                  file: "Recipes/RecipeStore.swift", quote: "try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)"),
            .init(id: 1, level: .minor, title: "Items disappear without asking",
                  what: "Deleting a recipe clears its list items, checked or not.", why: "Someone could lose a list they were using."),
            .init(id: 2, level: .minor, title: "The new screen has no tests", what: "The list's logic has 6 tests. The screen itself has none."),
        ],
        untouched: "Sync, recipe editing, search and settings are unchanged. No new dependencies, and nothing was deleted.")

    static func render(to folder: URL) {
        _ = NSApplication.shared
        let project = Project(path: "/tmp/recipes")
        let monitor = RepoMonitor(project: project)
        let briefs = PullRequestBriefs(file: folder.appendingPathComponent("pr-briefs-preview.json"))
        briefs.setForTesting(.init(key: PullRequestBriefs.key(root: project.url, number: 42), number: 42, commit: "abc", brief: brief,
                                   writtenAt: Date().addingTimeInterval(-120), writer: "Claude", files: 7, commits: 5,
                                   skipped: ["package-lock.json"], looked: [1]))
        var pr = PullRequestInfo(number: 42, title: "Add a shopping list", url: URL(string: "https://github.com")!, state: .open, checks: .passing)
        pr.totalCount = 3
        pr.passedCount = 3
        for (name, head) in [("", "abc"), ("-stale", "def")] {
            pr.headCommit = head
            // Light only: drawn on its own, the page's background comes from
            // the terminal theme, which a dark window here wouldn't match.
            for (mode, appearance) in [("light", NSAppearance.Name.aqua)] {
                let size = NSSize(width: 760, height: 860)
                let view = PullRequestBriefView(project: project, monitor: monitor, number: 42, briefs: briefs,
                                                previewPullRequest: pr, previewDiff: ReviewDiff(parsing: diff))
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
