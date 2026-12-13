import BenchKit
import SwiftUI

/// Sessions, projects, and words inside saved conversations, all from the
/// phone's own copy. A session or project is found by its name, its repo,
/// its branch, its pull request's title or its ticket, and a session also
/// by what it's doing or asking.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @State private var query = ""
    @State private var hits: [AppDatabase.Hit] = []

    var body: some View {
        List {
            if query.isEmpty {
                Text("Search sessions, projects, branches, pull requests and what was said in conversations saved on this device.")
                    .font(.subheadline).foregroundStyle(palette.inkMuted)
            } else {
                let words = query.trimmingCharacters(in: .whitespaces)
                let sessions = model.allSessions.filter { matches(words, $0.project, $0.session) }
                    // A session found by its own name comes before one found by its project's.
                    .enumerated().sorted { a, b in
                        let (x, y) = (a.element.session.title.localizedCaseInsensitiveContains(words),
                                      b.element.session.title.localizedCaseInsensitiveContains(words))
                        return x == y ? a.offset < b.offset : x
                    }.map(\.element)
                if !sessions.isEmpty {
                    Section("Sessions") {
                        ForEach(sessions.prefix(20)) { ref in
                            Button { router.open(.session(mac: ref.mac, id: ref.id)) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ref.session.title).foregroundStyle(palette.ink).lineLimit(1)
                                        Text(detail(words, ref)).font(.caption).foregroundStyle(palette.inkMuted).lineLimit(2)
                                    }
                                } icon: {
                                    StateDot(activity: ref.session.activity)
                                }
                            }
                        }
                    }
                }
                let projects = model.macs.flatMap { mac in mac.snapshot.projects.filter { matches(words, $0, nil) }.map { (mac, $0) } }
                if !projects.isEmpty {
                    Section("Projects") {
                        ForEach(projects.prefix(20), id: \.1.id) { mac, project in
                            Button { router.open(.project(mac: mac.id, id: project.id)) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name).foregroundStyle(palette.ink).lineLimit(1)
                                        let detail = detail(project, macName: model.macs.count > 1 ? mac.name : nil)
                                        if !detail.isEmpty {
                                            Text(detail).font(.caption).foregroundStyle(palette.inkMuted).lineLimit(2)
                                        }
                                    }
                                } icon: {
                                    Image(systemName: project.isWorktree ? "arrow.triangle.branch" : "folder")
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                        }
                    }
                }
                if !hits.isEmpty {
                    Section("In conversations") {
                        ForEach(hits) { hit in
                            if let (mac, session, _) = model.session(hit.chat) {
                                Button { router.open(.session(mac: mac.id, id: hit.chat)) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(session.title).font(.caption.weight(.semibold)).foregroundStyle(palette.inkMuted)
                                        Text(hit.snippet).font(.subheadline).foregroundStyle(palette.ink).lineLimit(3)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .canvas(forest: true)
        .searchable(text: $query, prompt: "Sessions, projects, branches, messages")
        .navigationTitle("Search")
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let query = query, database = model.database
            hits = query.count < 2 ? [] : await Task.detached { database.search(query) }.value
        }
    }

    /// Whether a project, or a session in it, has the words anywhere a
    /// person would look for them.
    private func matches(_ words: String, _ project: CompanionProject, _ session: CompanionSession?) -> Bool {
        guard !words.isEmpty else { return false }
        var haystack = [project.name, project.repoName, project.branch ?? "", project.pullRequest?.title ?? "",
                        project.ticket?.identifier ?? ""]
        if let session { haystack += [session.title, session.action ?? "", session.question ?? ""] }
        return haystack.contains { $0.localizedCaseInsensitiveContains(words) }
    }

    /// Under a session's name: what it's asking or doing when that's what
    /// was found, and otherwise where it lives.
    private func detail(_ words: String, _ ref: SessionRef) -> String {
        if !ref.session.title.localizedCaseInsensitiveContains(words) {
            if let question = ref.session.question, question.localizedCaseInsensitiveContains(words) { return question }
            if let action = ref.session.action, action.localizedCaseInsensitiveContains(words) { return action }
        }
        return detail(ref.project, macName: model.macs.count > 1 ? ref.macName : nil, named: true)
    }

    /// "Workbench · camera-picker · PR #41 Fix the picker · ENG-412"
    private func detail(_ project: CompanionProject, macName: String?, named: Bool = false) -> String {
        var parts: [String] = []
        if named { parts.append(project.name) }
        if !project.repoName.isEmpty, project.repoName != project.name { parts.append(project.repoName) }
        if let branch = project.branch, !branch.isEmpty, branch != project.name { parts.append(branch) }
        if let pr = project.pullRequest { parts.append("PR #\(pr.number) \(pr.title)") }
        if let ticket = project.ticket { parts.append(ticket.identifier) }
        if let macName { parts.append(macName) }
        return parts.joined(separator: " · ")
    }
}
