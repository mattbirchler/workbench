import Foundation
import Observation

/// Whether an agent may click and type in a browser tab. You're asked the
/// first time: once per project for local pages, where "always" is on
/// offer, and each time an agent starts on any other site.
@MainActor
@Observable
final class PagePermissions {
    enum Answer: Equatable {
        case deny, once, always
        /// Nobody answered in time.
        case unanswered
    }

    /// A question waiting in a browser tab.
    struct Request: Identifiable, Equatable {
        let id = UUID()
        /// The agent's own tab, whose conversation shows the question too.
        var agentTab: UUID?
        /// The project "always" would be for.
        var projectID: UUID
        /// "Claude", "Codex".
        var agent: String
        /// "localhost:5173", "example.com".
        var site: String
        var projectName: String
        /// Local pages can be allowed for good. Other sites can't.
        var offersAlways: Bool

        static func == (a: Request, b: Request) -> Bool { a.id == b.id }
    }

    /// An agent may carry on in a tab it was let into this long after its
    /// last step there, without being asked again.
    static let onceLasts: TimeInterval = 120
    /// How long a question waits for you before the agent is told to move on.
    static let patience: TimeInterval = 120

    /// The projects where agents may always use local pages.
    private(set) var always: Set<UUID> = []
    /// The question showing in each browser tab.
    private(set) var asking: [UUID: Request] = [:]
    /// Tells you a question is waiting, when the tab might not be in view.
    @ObservationIgnored var announce: ((_ request: Request, _ tabID: UUID, _ projectID: UUID) -> Void)?
    /// Called when a question goes up or comes down, so paired devices hear.
    @ObservationIgnored var changed: (() -> Void)?

    @ObservationIgnored private var waiting: [UUID: [CheckedContinuation<Answer, Never>]] = [:]
    @ObservationIgnored private var timeouts: [UUID: Task<Void, Never>] = [:]
    /// Who was let in "once": the agent, the site, and when it last acted.
    @ObservationIgnored private var passes: [UUID: (agentTab: UUID?, site: String, at: Date)] = [:]
    @ObservationIgnored private let file: URL

    init(file: URL = BenchPaths.support.appendingPathComponent("page-permissions.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([UUID].self, from: data) {
            always = Set(saved)
        }
    }

    /// Whether the agent may act now without asking.
    func allows(tab: UUID, project: UUID, agentTab: UUID?, site: String, isLocal: Bool, now: Date = .now) -> Bool {
        if isLocal, always.contains(project) { return true }
        if let pass = passes[tab], pass.agentTab == agentTab, pass.site == site, now.timeIntervalSince(pass.at) < Self.onceLasts {
            passes[tab]?.at = now
            return true
        }
        return false
    }

    /// Asks you in the tab, and waits for the answer. A second agent
    /// asking about the same tab waits on the same question.
    func ask(tab: UUID, project: UUID, agentTab: UUID?, request: Request) async -> Answer {
        if asking[tab] == nil {
            asking[tab] = request
            announce?(request, tab, project)
            changed?()
            timeouts[tab] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.patience))
                guard !Task.isCancelled else { return }
                self?.answer(tab, .unanswered, project: project)
            }
        }
        #if DEBUG
        // BENCH_PAGE_ANSWER=always, once or deny answers the question after
        // 4 seconds, for trying the whole trip where nothing can press the
        // card's buttons.
        if let canned = ProcessInfo.processInfo.environment["BENCH_PAGE_ANSWER"] {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                self?.answer(tab, canned == "always" ? .always : canned == "once" ? .once : .deny, project: project)
            }
        }
        #endif
        let answer = await withCheckedContinuation { waiting[tab, default: []].append($0) }
        if answer == .once || answer == .always {
            passes[tab] = (agentTab, request.site, .now)
        }
        return answer
    }

    /// Your answer to the question in a tab.
    func answer(_ tab: UUID, _ answer: Answer, project: UUID) {
        guard let request = asking[tab] else { return }
        asking[tab] = nil
        timeouts[tab]?.cancel()
        timeouts[tab] = nil
        if answer == .always, request.offersAlways {
            always.insert(project)
            save()
        }
        for continuation in waiting.removeValue(forKey: tab) ?? [] { continuation.resume(returning: answer) }
        changed?()
    }

    /// Agents ask again in this project.
    func revoke(_ project: UUID) {
        always.remove(project)
        save()
    }

    /// A closed tab's question is answered no, and its pass is gone.
    func forget(_ tab: UUID) {
        passes[tab] = nil
        guard asking[tab] != nil else { return }
        asking[tab] = nil
        timeouts[tab]?.cancel()
        timeouts[tab] = nil
        for continuation in waiting.removeValue(forKey: tab) ?? [] { continuation.resume(returning: .deny) }
        changed?()
    }

    private func save() {
        try? JSONEncoder().encode(always.sorted { $0.uuidString < $1.uuidString }).write(to: file, options: .atomic)
    }
}
