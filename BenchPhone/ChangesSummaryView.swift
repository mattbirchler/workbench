import BenchKit
import SwiftUI

/// Changes as the Mac's Summary has it: the latest recap, how much changed
/// in big numbers over a bar, where the branch stands with its steps, what
/// there is to try, and the commits.
struct ChangesSummaryView: View {
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator
    @Environment(\.showInMain) private var showInMain
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let projectID: UUID
    let snapshot: ChangesSnapshot
    let project: CompanionProject?
    let recap: ChangesRecap?
    let progress: BranchProgress
    let openFiles: () -> Void

    @State private var merging: CompanionPullRequest?
    @State private var foldsCommits = false
    /// The hashes of the commits listed: all of them, except that one just
    /// made joins once the stripes above have turned solid. nil before the
    /// first look.
    @State private var listedCommits: Set<String>?
    /// Counts the changes to them, so a wait doesn't end over a later one.
    @State private var listings = 0
    /// The ones just made, which arrive with a wash of green.
    @State private var newCommits: Set<String> = []

    private var mark: CommitMark { CommitMark(snapshot, place: projectID) }
    private var working: CompanionSession? {
        project?.sessions.first { [.working, .remoteWorking].contains($0.activity) }
    }
    private var servers: [CompanionDevServer] { client.canPreview ? project?.servers ?? [] : [] }
    private var pages: [ArtifactLink] {
        (client.artifacts[projectID] ?? []).toTry().filter { !$0.isLocal || client.canOpenArtifactPages }
    }
    private var plays: Bool { !reduceMotion && scenePhase == .active }

    var body: some View {
        let servers = servers, pages = pages
        ScrollView {
            // Re-render every 30s so "4m ago" stays current.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 12) {
                    if let error = snapshot.error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(PhoneTheme.error)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    if let recap {
                        latest(recap, now: context.date).summaryCard()
                    } else if let working {
                        workingRow(working).summaryCard()
                    }
                    if snapshot.fileCount > 0 {
                        SummaryNumbers(snapshot: snapshot, mark: mark, plays: { plays }, open: openFiles).summaryCard(padded: false)
                    }
                    branch.summaryCard()
                    if !servers.isEmpty || !pages.isEmpty {
                        tryIt(servers, pages, now: context.date).summaryCard(padded: false)
                    }
                    if !snapshot.commits.isEmpty {
                        commits(now: context.date).summaryCard(padded: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: Parts(
            recap: recap, isWorking: working != nil, hasFiles: snapshot.fileCount > 0, progress: progress,
            servers: servers.map(\.id), pages: pages.map(\.id)))
        // For the bar, which the Mac shares: its Still is this Reduce Motion.
        .environment(\.motionLevel, reduceMotion ? .still : .full)
        .mergeConfirmation($merging, base: snapshot.shortBase) { start(.merge) }
        .onChange(of: mark, initial: true) { old, new in listCommits(from: old, to: new) }
        // Again when the agent stops, which is when there's a new page.
        .task(id: "\(client.status == .connected)\(working != nil)") {
            if client.status == .connected { client.loadArtifacts(projectID: projectID) }
        }
    }

    /// What moves the cards when it changes.
    private struct Parts: Equatable {
        var recap: ChangesRecap?
        var isWorking: Bool
        var hasFiles: Bool
        var progress: BranchProgress
        var servers: [Int]
        var pages: [String]
    }

    private func start(_ action: ChangesAction) {
        if action == .merge, merging == nil {
            merging = project?.pullRequest
        } else {
            ChangesActionRuns.shared.start(action, in: projectID, client: client, navigator: navigator)
        }
    }

    private func listCommits(from old: CommitMark, to new: CommitMark) {
        listings += 1
        guard listedCommits != nil, old.isCommitted(in: new), plays else {
            listedCommits = Set(new.commits)
            newCommits = []
            return
        }
        let listing = listings
        Task {
            // The bar goes first.
            try? await Task.sleep(for: .seconds(CommitSeal.seconds * FlourishPace.slowdown))
            guard listings == listing else { return }
            newCommits = Set(new.commits).subtracting(old.commits)
            withAnimation(CommitSeal.settle) { listedCommits = Set(new.commits) }
        }
    }

    // MARK: Cards

    private func header(_ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PhoneTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(.footnote).foregroundStyle(PhoneTheme.inkMuted)
            }
        }
    }

    private func latest(_ recap: ChangesRecap, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header("Latest", trailing: recap.at.shortAgo(now: now))
            MarkdownDigest(recap.text, codeFont: .footnote.monospaced())
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.ink)
                .lineSpacing(2)
                // For a reply that opens with a very long sentence.
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// While the agent works there's no recap yet, so this says it's at it,
    /// and for how long.
    private func workingRow(_ session: CompanionSession) -> some View {
        HStack(spacing: 9) {
            ActivityMark(activity: .working, size: 14)
            Text("Working").font(.subheadline.weight(.semibold)).foregroundStyle(PhoneTheme.ink)
            Spacer(minLength: 4)
            if let since = session.since {
                ActiveTimer(since: since, activity: .working).font(.footnote)
            }
        }
    }

    /// "3 commits to push" over the steps to done, then the branch.
    private var branch: some View {
        let actions = ChangesActionRuns.shared.actions(in: projectID, client: client)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.headline)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(PhoneTheme.ink)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)
                    if let detail = progress.detail {
                        Text(detail).font(.subheadline).foregroundStyle(PhoneTheme.inkMuted).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let pullRequest = project?.pullRequest {
                    Button { openURL(pullRequest.url) } label: {
                        HStack(spacing: 3) {
                            Text("#\(String(pullRequest.number))").monospacedDigit()
                            Image(benchSymbol: "arrow.up.right").imageScale(.small)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PhoneTheme.accent)
                        .touchArea(horizontal: 8, vertical: 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pull request \(pullRequest.number)")
                    .accessibilityHint("Opens the pull request")
                }
            }
            if !progress.steps.isEmpty {
                BranchSteps(steps: progress.steps, actions: actions, take: start)
            }
            if progress.isToPull, actions.contains(.pull) {
                Button { start(.pull) } label: { Label("Pull", benchSymbol: ChangesAction.pull.symbol) }
                    .buttonStyle(.phonePrimary)
            } else if actions.contains(.pull) {
                Button { start(.pull) } label: {
                    Label("Pull", benchSymbol: ChangesAction.pull.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PhoneTheme.accent)
                        .touchArea(vertical: 10)
                }
                .buttonStyle(.plain)
            }
            if let name = snapshot.branch {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(benchSymbol: "arrow.triangle.branch")
                        Text(name).fontWeight(.semibold).foregroundStyle(PhoneTheme.ink).truncationMode(.middle).layoutPriority(1)
                        // On main itself "main → main" would say nothing.
                        if let base = name == snapshot.shortBase ? snapshot.baseRef : snapshot.shortBase {
                            Image(benchSymbol: "arrow.right").imageScale(.small)
                            Text(base).truncationMode(.middle)
                        }
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(snapshot.baseRef.map { "\(name), compared with \($0)" } ?? name)
                    if !progress.notes.isEmpty { Text(progress.notes.joined(separator: " · ")) }
                }
                .font(.footnote)
                .foregroundStyle(PhoneTheme.inkMuted)
            }
        }
    }

    /// The project's running servers and today's pages.
    private func tryIt(_ servers: [CompanionDevServer], _ pages: [ArtifactLink], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Try it").padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
            ForEach(servers) { server in
                tryRow(symbol: "antenna.radiowaves.left.and.right", tint: PhoneTheme.added, title: "localhost:\(String(server.port))",
                       detail: server.tabTitle.map { "Running in “\($0)”" } ?? "Running", isMono: true) {
                    navigator.push(PreviewRoute(projectID: projectID, port: server.port, from: "summary"))
                }
            }
            ForEach(pages) { page in
                tryRow(symbol: page.symbol, tint: PhoneTheme.accent, title: page.title, detail: page.updated.shortAgo(now: now),
                       opensBrowser: !page.isLocal) {
                    if page.isLocal {
                        navigator.push(ArtifactRoute(projectID: projectID, url: page.url, title: page.title))
                    } else if let url = URL(string: page.url) {
                        openURL(url)
                    }
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func tryRow(symbol: String, tint: Color, title: String, detail: String, isMono: Bool = false,
                        opensBrowser: Bool = false, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(benchSymbol: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(isMono ? .subheadline.weight(.semibold).monospaced() : .subheadline.weight(.semibold))
                        .foregroundStyle(PhoneTheme.ink)
                    Text(detail).font(.footnote).foregroundStyle(PhoneTheme.inkMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Image(benchSymbol: opensBrowser ? "arrow.up.right" : "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private func commits(now: Date) -> some View {
        let commits = snapshot.commits.filter { listedCommits?.contains($0.hash) ?? true }
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.25)) { foldsCommits.toggle() } } label: {
                HStack(spacing: 6) {
                    Text("Commits").fontWeight(.semibold).foregroundStyle(PhoneTheme.ink)
                    Text("\(commits.count)").monospacedDigit().contentTransition(.numericText())
                    Spacer(minLength: 4)
                    Image(benchSymbol: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(foldsCommits ? -90 : 0))
                }
                .font(.footnote)
                .foregroundStyle(PhoneTheme.inkMuted)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(foldsCommits ? "Collapsed" : "Expanded")
            if !foldsCommits {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(commits) { commit in
                        commitRow(commit, now: now)
                            .background { if newCommits.contains(commit.hash) { CommitWash(color: PhoneTheme.added) } }
                            .overlay(alignment: .top) { PhoneTheme.hairline.frame(height: 1).padding(.leading, 16) }
                            .transition(CommitArrival())
                    }
                }
            }
        }
    }

    /// A Mac that can show a commit on one page makes it tappable.
    @ViewBuilder
    private func commitRow(_ commit: Commit, now: Date) -> some View {
        let isShown = navigator.shownInspectorItem == .commit(route(commit))
        if client.canReviewCode {
            Group {
                if let showInMain {
                    Button { showInMain(.commit(route(commit))) } label: { commitText(commit, now: now) }
                } else {
                    NavigationLink(value: route(commit)) { commitText(commit, now: now) }
                }
            }
            .buttonStyle(.pressable)
            .background(isShown ? PhoneTheme.accent.opacity(0.16) : .clear)
        } else {
            commitText(commit, now: now)
        }
    }

    private func route(_ commit: Commit) -> CommitRoute {
        CommitRoute(projectID: projectID, hash: commit.hash, shortHash: commit.shortHash)
    }

    private func commitText(_ commit: Commit, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(commit.subject)
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(commit.shortHash).monospaced()
                Text(commit.date.shortAgo(now: now))
                Spacer(minLength: 4)
                LineCounts(additions: commit.additions, deletions: commit.deletions)
            }
            .font(.caption)
            .foregroundStyle(PhoneTheme.inkMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private extension View {
    /// One of Summary's cards. Not `padded` when its rows reach the edges.
    func summaryCard(padded: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous)
        return padding(padded ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTheme.surface, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(PhoneTheme.hairline))
    }
}

/// How much the branch changed, in numbers you can read at arm's length,
/// over a bar of what was added and removed. The striped part isn't
/// committed, and turns solid from one end to the other when it is.
/// Generated files are gray and get a row of their own. Tapping anywhere
/// opens the files.
private struct SummaryNumbers: View {
    let snapshot: ChangesSnapshot
    let mark: CommitMark
    let plays: () -> Bool
    let open: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 42
    @ScaledMetric(relativeTo: .largeTitle) private var small: CGFloat = 27

    private var total: ChangeTotals { snapshot.totals }
    private var generated: ChangeTotals { snapshot.generatedTotals }
    /// The big numbers. The file count beside them is still every file.
    private var lead: ChangeTotals { total.headline(generated: generated) }
    private var generatedTitle: String {
        GeneratedFiles.title(for: (snapshot.staged + snapshot.unstaged + snapshot.againstBase).filter(\.isGenerated))
    }

    var body: some View {
        SealedChanges(snapshot: snapshot, mark: mark, plays: plays) { content($0) }
    }

    private func content(_ shown: ChangeSplit.Shown) -> some View {
        let split = shown.split
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if lead.additions > 0 || lead.deletions == 0 {
                        number("+", lead.additions, size: large, color: PhoneTheme.added)
                    }
                    if lead.deletions > 0 {
                        number("−", lead.deletions, size: lead.additions > 0 ? small : large, color: PhoneTheme.error)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Text(files(total.files)).contentTransition(.numericText())
                        Image(benchSymbol: "chevron.right").font(.footnote.weight(.semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .fixedSize()
                }
                ChangeBar(shown, colors: .init(added: PhoneTheme.added, removed: PhoneTheme.error, empty: PhoneTheme.hairline))
                    .frame(height: 12)
                VStack(spacing: 5) {
                    if split.uncommitted.files > 0, split.committed.files > 0 {
                        key("Not committed", split.uncommitted.without(split.uncommittedGenerated), striped: true)
                        key("Committed", split.committed.without(split.committedGenerated), striped: false)
                    } else {
                        // One kind, so the numbers above are its own.
                        key(split.uncommitted.files > 0 ? "Not committed" : "All committed", nil, striped: split.uncommitted.files > 0)
                    }
                    if generated.files > 0 { generatedKey(striped: split.uncommittedGenerated.files > 0) }
                }
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .animation(.snappy(duration: 0.2), value: total)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Shows the changed files")
        .accessibilityAddTraits(.isButton)
    }

    private func files(_ count: Int) -> String { "\(count) \(count == 1 ? "file" : "files")" }

    private var spoken: String {
        var text = "\(files(total.files)) changed, \(lead.additions) lines added, \(lead.deletions) removed"
        if generated.files > 0 {
            text += ", \(generatedTitle): \(files(generated.files)), \(generated.additions) lines added, \(generated.deletions) removed"
        }
        let uncommitted = ChangeTotals(snapshot.staged + snapshot.unstaged).files
        if uncommitted > 0 { text += ", \(files(uncommitted)) not committed" }
        return text
    }

    private func number(_ sign: String, _ value: Int, size: CGFloat, color: Color) -> some View {
        Text(sign + value.formatted())
            .font(.system(size: size, weight: .bold).monospacedDigit())
            .tracking(-0.02 * size)
            .foregroundStyle(color)
            .lineLimit(1)
            // "+128,406 −91,220" still has to fit.
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText())
    }

    private func swatch(_ color: Color, striped: Bool) -> some View {
        BarFill(color: color, striped: striped)
            .frame(width: 11, height: 11)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    /// "Snapshots … +4,020 1 file", all in gray.
    private func generatedKey(striped: Bool) -> some View {
        HStack(spacing: 8) {
            swatch(ChangeBar.generatedColor, striped: striped)
            Text(generatedTitle)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if generated.additions > 0 { Text("+\(generated.additions.formatted())") }
                if generated.deletions > 0 { Text("−\(generated.deletions.formatted())") }
                Text(files(generated.files))
            }
            .monospacedDigit()
            .fixedSize()
        }
        .font(.footnote)
        .foregroundStyle(PhoneTheme.inkMuted)
        .lineLimit(1)
    }

    private func key(_ title: String, _ totals: ChangeTotals?, striped: Bool) -> some View {
        HStack(spacing: 8) {
            swatch(PhoneTheme.added, striped: striped)
            Text(title).foregroundStyle(PhoneTheme.inkMuted)
            Spacer(minLength: 4)
            if let totals {
                HStack(spacing: 6) {
                    if totals.additions > 0 { Text("+\(totals.additions.formatted())").foregroundStyle(PhoneTheme.added) }
                    if totals.deletions > 0 { Text("−\(totals.deletions.formatted())").foregroundStyle(PhoneTheme.error) }
                }
                .monospacedDigit()
            }
        }
        .font(.footnote)
        .lineLimit(1)
    }
}

/// The steps to done, side by side. The one the branch is on is the main
/// button, and any other that can be taken is a button too. Steps already
/// done lie flat.
private struct BranchSteps: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let steps: [BranchProgress.Item]
    /// What can be done now.
    let actions: [ChangesAction]
    let take: (ChangesAction) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(steps, id: \.step) { cell($0) }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: steps)
    }

    private func action(for item: BranchProgress.Item) -> ChangesAction? {
        let action: ChangesAction? = switch (item.step, item.state) {
        case (_, .done): nil
        case (.commit, _): .commit
        case (.push, _): .push
        case (.pullRequest, _): .pullRequest
        case (.merge, _): actions.contains(.fixChecks) ? .fixChecks : .merge
        }
        return action.flatMap { actions.contains($0) ? $0 : nil }
    }

    @ViewBuilder
    private func cell(_ item: BranchProgress.Item) -> some View {
        let action = action(for: item)
        let look = StepLook(item, canTake: action != nil)
        if let action {
            Button { take(action) } label: { tile(look, item) }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(action.name)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Asks the agent on your Mac")
        } else {
            tile(look, item)
                .opacity(item.state == .upcoming ? 0.45 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(look.spoken)
        }
    }

    /// The step's icon over its name.
    private func tile(_ look: StepLook, _ item: BranchProgress.Item) -> some View {
        let shape = RoundedRectangle(cornerRadius: PhoneTheme.Radius.control, style: .continuous)
        return VStack(spacing: 5) {
            Group {
                if case .checking(let passed) = item.state {
                    CheckRing(passed: passed, color: look.mark)
                } else {
                    Image(benchSymbol: look.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(look.mark)
            .frame(height: 20)
            Text(look.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(look.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(look.fill ?? PhoneTheme.raised, in: shape)
        .overlay { shape.strokeBorder(look.edge ?? (look.fill == nil ? PhoneTheme.hairline : .clear), lineWidth: look.edge == nil ? 1 : 1.5) }
        .contentShape(shape)
    }
}

/// How a step looks in each state, as on the Mac.
private struct StepLook {
    var title: String
    var symbol: String
    var ink = PhoneTheme.ink
    var mark = PhoneTheme.ink
    /// Set for the main action, which is filled in.
    var fill: Color?
    var edge: Color?
    var spoken: String

    init(_ item: BranchProgress.Item, canTake: Bool) {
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
        spoken = "\(name), later"
        switch item.state {
        case .done:
            symbol = "checkmark"
            ink = PhoneTheme.inkMuted
            mark = PhoneTheme.added
            spoken = "\(name), done"
        case .current:
            if item.step == .pullRequest { title = "Open PR" }
            spoken = "\(title), next"
            // Lit only when it can be taken: not while the last one is
            // still going, or with no Mac to send it to.
            if canTake {
                fill = PhoneTheme.accent
                ink = PhoneTheme.onAccent
                mark = PhoneTheme.onAccent
            } else {
                edge = PhoneTheme.accent
            }
        case .checking:
            title = "Checks"
            mark = PhoneTheme.waiting
            edge = PhoneTheme.waiting
            spoken = "Checks running"
        case .failing:
            title = canTake ? "Fix" : "Checks"
            symbol = canTake ? "wrench.and.screwdriver" : "xmark"
            spoken = "Checks failing"
            if canTake {
                fill = PhoneTheme.error
                ink = PhoneTheme.canvas
                mark = PhoneTheme.canvas
            } else {
                mark = PhoneTheme.error
                edge = PhoneTheme.error
            }
        case .upcoming: break
        }
    }
}

/// How many of the checks have passed, as a ring filling up.
private struct CheckRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let passed: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: 3)
            Circle().trim(from: 0, to: max(0.04, passed))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 17, height: 17)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: passed)
    }
}
