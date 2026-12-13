import BenchKit
import SwiftUI

/// What's changed in a project: uncommitted work, the branch against its
/// base, and the commits, with Commit, Push and Open PR.
struct ChangesScreen: View {
    let mac: MacState
    let projectID: UUID
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock
    @Environment(\.companionPalette) private var palette
    @State private var view: Pane = .uncommitted
    @State private var running: (ChangesAction, Date)?
    @State private var runTarget: UUID?

    enum Pane: String, CaseIterable, Identifiable {
        case uncommitted = "Uncommitted", branch = "Branch", commits = "Commits"
        var id: String { rawValue }
    }

    var body: some View {
        let changes = mac.changes[projectID]
        let project = mac.project(projectID)
        List {
            if let changes {
                if let error = changes.error {
                    Text(error).foregroundStyle(DK.error)
                }
                Picker("Show", selection: $view) {
                    ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                summary(changes)

                switch view {
                case .uncommitted:
                    fileList(changes.staged + changes.unstaged, empty: "No uncommitted changes.")
                case .branch:
                    if let branches = changes.branches, !branches.isEmpty {
                        Picker("Compared with", selection: Binding(
                            get: { changes.chosenBase ?? changes.baseRef ?? "" },
                            set: { mac.ask(.setBaseRef(projectID: projectID, ref: $0.isEmpty ? nil : $0)) })) {
                            ForEach(branches, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    fileList(changes.againstBase, empty: "Nothing on this branch that isn't on \(changes.baseRef ?? "the base").")
                case .commits:
                    if changes.commits.isEmpty { Text("No commits on this branch yet.").foregroundStyle(palette.inkMuted) }
                    ForEach(changes.commits) { commit in
                        Button {
                            router.open(.commit(mac: mac.id, project: projectID, hash: commit.hash))
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(commit.subject).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(commit.shortHash).font(.caption.monospaced())
                                    Text(commit.date, format: .relative(presentation: .named))
                                    LineCounts(additions: commit.additions, deletions: commit.deletions)
                                }
                                .font(.caption).foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }

                Section {
                    // The Mac's grid of actions, each asking Claude to do it.
                    let actions = ChangesAction.available(in: changes, pullRequest: project?.pullRequest)
                    if !actions.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(actions) { action in
                                Button {
                                    Task { await run(action, changes: changes, project: project) }
                                } label: {
                                    Label(action.name, systemImage: action.symbol).labelStyle(.titleAndIcon)
                                }
                                .buttonStyle(.bench(.secondary, .large, scale: 1.3, fullWidth: true))
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    if let running {
                        HStack(spacing: 8) {
                            if runningSession?.activity == .working { ProgressView().controlSize(.small) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(runLine(running.0)).font(.subheadline).foregroundStyle(palette.ink)
                                if let action = runningSession?.action, runningSession?.activity == .working {
                                    Text(action).font(.caption).foregroundStyle(palette.inkMuted).lineLimit(1)
                                }
                            }
                            Spacer()
                            if let session = runningSession {
                                Button(session.activity == .waiting ? "Answer" : "Watch") {
                                    router.select(.session(mac: mac.id, id: session.id))
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    if let pr = project?.pullRequest {
                        Link(destination: pr.url) {
                            HStack {
                                PullRequestBadge(pr: pr)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pr.title).lineLimit(1).foregroundStyle(palette.ink)
                                    Text(checksText(pr)).font(.caption).foregroundStyle(pr.checks == .failing ? DK.error : palette.inkMuted)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .canvas()
        .navigationTitle("Changes")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { mac.ask(.refreshChanges(projectID: projectID)) }
        .onAppear { mac.ask(.watchChanges(projectID: projectID)) }
        .onDisappear { mac.ask(.unwatchChanges(projectID: projectID)) }
    }

    @ViewBuilder
    private func summary(_ changes: ChangesSnapshot) -> some View {
        HStack(spacing: 12) {
            if let branch = changes.branch { Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1) }
            Spacer()
            if let ahead = changes.unpushed, ahead > 0 { Label("\(ahead) to push", systemImage: "arrow.up") }
            if let behind = changes.unpulled, behind > 0 { Label("\(behind) to pull", systemImage: "arrow.down") }
        }
        .font(.caption)
        .foregroundStyle(palette.inkMuted)
    }

    @ViewBuilder
    private func fileList(_ files: [FileChange], empty: String) -> some View {
        if files.isEmpty { Text(empty).foregroundStyle(palette.inkMuted) }
        ForEach(files) { change in
            Button {
                router.open(.diff(mac: mac.id, project: projectID, change: change))
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol(change.kind)).foregroundStyle(color(change.kind)).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.fileName).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
                        let folder = (change.path as NSString).deletingLastPathComponent
                        if !folder.isEmpty { Text(folder).font(.caption).foregroundStyle(palette.inkMuted).lineLimit(1).truncationMode(.head) }
                    }
                    Spacer()
                    LineCounts(additions: change.additions, deletions: change.deletions).font(.caption.monospacedDigit())
                }
            }
        }
    }

    private func symbol(_ kind: ChangeKind) -> String {
        switch kind {
        case .added, .untracked: "plus.circle"
        case .deleted: "minus.circle"
        case .renamed: "arrow.right.circle"
        default: "pencil.circle"
        }
    }

    private func color(_ kind: ChangeKind) -> Color {
        switch kind {
        case .added, .untracked: DK.added
        case .deleted: DK.error
        default: palette.accent
        }
    }

    private func checksText(_ pr: CompanionPullRequest) -> String {
        if pr.state == .merged { return "Merged" }
        let draft = pr.state == .draft ? "Draft · " : ""
        switch pr.checks {
        case .passing: return draft + "Checks passed"
        case .failing:
            let names = pr.failingNames.prefix(2).joined(separator: ", ")
            return draft + (names.isEmpty ? "Checks failing" : "Failing: \(names)")
        case .pending: return draft + "\(pr.passedCount) of \(pr.totalCount) checks done"
        case .none: return draft + "Open"
        }
    }

    /// The session asked to do the action, once it's known.
    private var runningSession: CompanionSession? {
        runTarget.flatMap { id in mac.session(id)?.0 }
    }

    private func runLine(_ action: ChangesAction) -> String {
        guard let session = runningSession else { return "Asked Claude: \(action.name)" }
        switch session.activity {
        case .working, .remoteWorking: return "Claude is on it: \(action.name)"
        case .waiting, .attention: return "Claude needs an answer to carry on"
        default: return "Asked Claude: \(action.name)"
        }
    }

    /// Asks Claude in the project to do it: the newest session that can
    /// take a message, or a new one.
    private func run(_ action: ChangesAction, changes: ChangesSnapshot, project: CompanionProject?) async {
        if action == .push, !(await lock.confirm("Push \(changes.branch ?? "this branch")")) { return }
        let prompt = action.filledPrompt(for: changes)
        if let target = project?.sessions.last(where: \.canReply) {
            mac.perform(.reply(sessionID: target.id, text: prompt), chat: target.id, text: prompt)
            runTarget = target.id
        } else {
            runTarget = nil
            mac.perform(.newClaudeTab(projectID: projectID, prompt: prompt))
        }
        running = (action, .now)
        Haptics.tap()
    }
}

/// One file's diff. Swipe sideways for the next file. Kept for reading
/// without the Mac.
struct DiffScreen: View {
    let mac: MacState
    let projectID: UUID
    let change: FileChange
    @State private var current: FileChange?

    var body: some View {
        let files = siblings
        TabView(selection: Binding(get: { current ?? change }, set: { current = $0 })) {
            ForEach(files) { file in
                DiffPage(mac: mac, projectID: projectID, change: file).tag(file)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .canvas()
        .navigationTitle((current ?? change).fileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if files.count > 1, let index = files.firstIndex(of: current ?? change) {
                    Text("\(index + 1) of \(files.count)").font(.caption.monospacedDigit())
                }
            }
        }
    }

    private var siblings: [FileChange] {
        guard let changes = mac.changes[projectID] else { return [change] }
        let all: [FileChange] = switch change.section {
        case .againstBase: changes.againstBase
        default: changes.staged + changes.unstaged
        }
        return all.contains(change) ? all : [change]
    }
}

private struct DiffPage: View {
    let mac: MacState
    let projectID: UUID
    let change: FileChange
    @State private var opened: Set<Int> = []
    @Environment(\.companionPalette) private var palette

    private var key: String { "\(projectID)/\(change.id)" }

    var body: some View {
        let lines = mac.diffs[key] ?? mac.database.value("diff/\(mac.id)/\(key)", as: [DiffLine].self)
        ScrollView([.vertical, .horizontal]) {
            if let lines {
                if lines.isEmpty {
                    Text(change.isBinary ? "This file isn't text." : "No changes to show.").foregroundStyle(palette.inkMuted).padding()
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows(lines), id: \.id) { row in
                            switch row.kind {
                            case .line(let line): DiffLineRow(line: line, minWidth: 600)
                            case .fold(let count, let index):
                                DiffFoldRow(text: "\(count) unchanged lines", minWidth: 600) { opened.insert(index) }
                            }
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.vertical, 8)
                }
            } else {
                ProgressView().padding(40)
            }
        }
        .onAppear { mac.ask(.diff(projectID: projectID, change: change)) }
        .onChange(of: mac.diffs[key]) { _, lines in
            if let lines { mac.database.save(lines, as: "diff/\(mac.id)/\(key)") }
        }
    }

    private struct Row {
        enum Kind { case line(DiffLine), fold(Int, Int) }
        var id: Int
        var kind: Kind
    }

    /// Long stretches of unchanged lines folded to one row, keeping three
    /// on each side of a change.
    private func rows(_ lines: [DiffLine]) -> [Row] {
        var rows: [Row] = []
        var index = 0
        while index < lines.count {
            if lines[index].kind == .context {
                var end = index
                while end < lines.count, lines[end].kind == .context { end += 1 }
                let run = end - index
                if run > 10, !opened.contains(index) {
                    let keepTop = index == 0 ? 0 : 3
                    let keepBottom = end == lines.count ? 0 : 3
                    for i in index..<(index + keepTop) { rows.append(Row(id: i, kind: .line(lines[i]))) }
                    rows.append(Row(id: -index - 1, kind: .fold(run - keepTop - keepBottom, index)))
                    for i in (end - keepBottom)..<end { rows.append(Row(id: i, kind: .line(lines[i]))) }
                } else {
                    for i in index..<end { rows.append(Row(id: i, kind: .line(lines[i]))) }
                }
                index = end
            } else {
                rows.append(Row(id: index, kind: .line(lines[index])))
                index += 1
            }
        }
        return rows
    }
}

struct CommitScreen: View {
    let mac: MacState
    let projectID: UUID
    let hash: String
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let review = mac.commitReviews["\(projectID)/\(hash)"]
        ScrollView([.vertical, .horizontal]) {
            if let review {
                VStack(alignment: .leading, spacing: 8) {
                    Text(review.commit.subject).font(.headline).foregroundStyle(palette.ink)
                    if !review.commit.body.isEmpty { Text(review.commit.body).font(.subheadline).foregroundStyle(palette.inkMuted) }
                    Text("\(review.commit.author), \(review.commit.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(palette.inkMuted)
                }
                .padding()
                .frame(maxWidth: 600, alignment: .leading)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(review.diff.lines.enumerated()), id: \.offset) { _, line in DiffLineRow(line: line, minWidth: 600) }
                }
                .font(.system(size: 12, design: .monospaced))
                if review.truncated { Text("This commit is too big to show all of it.").font(.footnote).foregroundStyle(palette.inkMuted).padding() }
            } else {
                ProgressView().padding(40)
            }
        }
        .canvas()
        .navigationTitle(String(hash.prefix(7)))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { mac.ask(.reviewCommit(projectID: projectID, hash: hash)) }
    }
}
