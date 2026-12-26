import BenchKit
import Foundation
import Security

/// Your Linear tickets, asked of Linear's API with the key from Settings.
/// Listing and picking up tickets only reads, and works with a key that
/// has Read access. The Linear tab's changes (status, priority, who has
/// it, comments) need a key with Write access; one without is told so.
enum LinearIssues {
    /// The last list, so a picker can show tickets the moment it opens
    /// while a fresh list loads.
    @MainActor private static var cache: [LinearIssue] = []

    @MainActor static var cached: [LinearIssue] { cache }

    /// Your tickets that aren't finished, most recently touched first.
    /// A failure keeps the last list for `cached`.
    @MainActor static func load() async -> Result<[LinearIssue], LinearFailure> {
        let result = await ask(LinearAPI.assignedBody()).flatMap { LinearAPI.parseAssigned($0.data, status: $0.status) }
        if case .success(let issues) = result { cache = issues }
        return result
    }

    // MARK: Other scopes

    /// A scope's tickets, and whether Linear has more than the list holds.
    struct Scoped: Equatable, Sendable {
        var issues: [LinearIssue] = []
        var hasMore = false
    }

    /// The last list for each scope and order, by `cacheKey`.
    @MainActor private static var scopedCache: [String: Scoped] = [:]
    @MainActor private static var teamCache: [LinearTeam] = []

    @MainActor static func cached(_ scope: LinearScope, sort: LinearSort = .status) -> Scoped {
        scope == .assigned ? Scoped(issues: cache) : scopedCache[cacheKey(scope, sort)] ?? Scoped()
    }

    private static func cacheKey(_ scope: LinearScope, _ sort: LinearSort) -> String { scope.id + "/" + sort.rawValue }

    @MainActor static var cachedTeams: [LinearTeam] { teamCache }

    /// Your own id in Linear, once the teams have been asked for.
    @MainActor private(set) static var viewerID: String?

    /// The teams you're on. A failure keeps the last list for `cachedTeams`.
    @MainActor static func teams() async -> Result<[LinearTeam], LinearFailure> {
        let reply = await ask(LinearAPI.body(LinearAPI.teamsQuery))
        if case .success(let answer) = reply, let id = LinearAPI.parseViewerID(answer.data, status: answer.status) { viewerID = id }
        let result = reply.flatMap { LinearAPI.parseTeams($0.data, status: $0.status) }
        if case .success(let teams) = result { teamCache = teams }
        return result
    }

    // MARK: Changing tickets

    /// Makes a change to a ticket in Linear, and gives it back as Linear
    /// now has it. The lists kept here take the change too.
    @MainActor static func update(_ issue: LinearIssue, _ change: LinearChange) async -> Result<LinearIssue, LinearFailure> {
        let result = await ask(LinearAPI.updateBody(issue.linearID ?? issue.identifier, change))
            .flatMap { LinearAPI.parseUpdate($0.data, status: $0.status) }
        switch result {
        case .success(let changed): remember(changed)
        case .failure(.readOnly): LinearAccount.shared.keyIsReadOnly()
        case .failure: break
        }
        return result
    }

    /// Moves a ticket an agent just started on to its team's first status
    /// for work under way (usually In Progress). Only from the backlog, to
    /// do or triage: a ticket already further along stays put. Quiet when
    /// it can't: a key that can only read is told once, and never again.
    @MainActor static func markStarted(_ issue: LinearIssue) async {
        guard ["backlog", "unstarted", "triage"].contains(issue.stateType), !LinearAccount.shared.isReadOnly else { return }
        if teamCache.first(where: { $0.key == issue.teamKey })?.states == nil { _ = await teams() }
        guard let state = teamCache.first(where: { $0.key == issue.teamKey })?.states?.first(where: { $0.type == "started" }) else { return }
        if case .failure(.readOnly) = await update(issue, .state(state)) {
            LinearAccount.shared.keyIsReadOnly(movingTicket: issue.identifier)
        }
    }

    /// Posted with the changed ticket as its object whenever a change
    /// reaches Linear, so a list showing it can catch up.
    static let didChange = Notification.Name("LinearIssueChanged")

    /// Adds a comment to a ticket.
    static func comment(on issue: LinearIssue, _ text: String) async -> Result<LinearTicket.Comment, LinearFailure> {
        await ask(LinearAPI.commentBody(issue.linearID ?? issue.identifier, text: text))
            .flatMap { LinearAPI.parseComment($0.data, status: $0.status) }
    }

    /// Puts a changed ticket in every list kept here that has it.
    @MainActor private static func remember(_ changed: LinearIssue) {
        func swap(_ issues: inout [LinearIssue]) {
            guard let at = issues.firstIndex(where: { $0.identifier == changed.identifier }) else { return }
            // A list of your own doesn't say whose each ticket is.
            var changed = changed
            if issues[at].isMine == nil, changed.isMine == true { changed.isMine = nil }
            issues[at] = changed
        }
        swap(&cache)
        for key in scopedCache.keys { swap(&scopedCache[key]!.issues) }
        NotificationCenter.default.post(name: didChange, object: changed)
    }

    /// A scope's open tickets, a page at a time up to
    /// `LinearAPI.scopeLimit`: the ones touched last, or for `.newest` the
    /// ones made last. Your own tickets come from `load()` whatever the
    /// order, and that list stays the one other devices are shown.
    @MainActor static func load(_ scope: LinearScope, teams: [LinearTeam], sort: LinearSort = .status) async -> Result<Scoped, LinearFailure> {
        if scope == .assigned { return await load().map { Scoped(issues: $0) } }
        // On no teams there's nothing nobody has taken, and nothing at all.
        if scope == .unassigned || scope == .all, teams.isEmpty { return .success(Scoped()) }
        var found = Scoped()
        var after: String?
        repeat {
            guard let body = LinearAPI.scopedBody(scope, teams: teams, sort: sort, after: after) else { break }
            switch await ask(body).flatMap({ LinearAPI.parsePage($0.data, status: $0.status) }) {
            case .failure(let failure): return .failure(failure)
            case .success(let page):
                found.issues += page.issues
                after = page.next
            }
            found.hasMore = after != nil
        } while after != nil && found.issues.count < LinearAPI.scopeLimit
        scopedCache[cacheKey(scope, sort)] = found
        return .success(found)
    }

    /// One of your tickets by its identifier, finished or not, for
    /// `bench agent --linear`. Someone else's ticket is a failure.
    static func issue(_ identifier: String) async -> Result<LinearIssue, LinearFailure> {
        await ask(LinearAPI.issueBody(identifier))
            .flatMap { LinearAPI.parseIssue($0.data, status: $0.status, identifier: identifier) }
            .flatMap { $0.isMine == false ? .failure(.notMine(identifier)) : .success($0) }
    }

    /// A ticket in full, for an agent to start from. It has to be yours
    /// unless `anyones` says a ticket nobody has, or a teammate's, will do.
    static func ticket(_ identifier: String, anyones: Bool = false) async -> Result<LinearTicket, LinearFailure> {
        await ask(LinearAPI.ticketBody(identifier))
            .flatMap { LinearAPI.parseTicket($0.data, status: $0.status, identifier: identifier) }
            .flatMap { !anyones && $0.issue.isMine == false ? .failure(.notMine(identifier)) : .success($0) }
    }

    /// The pictures in a ticket that Linear hosts, downloaded. One that
    /// can't be fetched is left out, and the ticket's file keeps its
    /// address instead.
    static func pictures(in ticket: LinearTicket) async -> [(image: LinearTask.Image, data: Data)] {
        let wanted = LinearTask.images(in: ticket, hosts: uploadHosts)
        guard !wanted.isEmpty, let key = await Task.detached(operation: { LinearKey.read() }).value else { return [] }
        return await withTaskGroup(of: (Int, Data?).self) { group in
            for (index, image) in wanted.enumerated() {
                group.addTask { (index, await picture(at: image.url, key: key)) }
            }
            var fetched: [Int: Data] = [:]
            for await (index, data) in group { fetched[index] = data }
            return wanted.enumerated().compactMap { index, image in fetched[index].map { (image, $0) } }
        }
    }

    /// The most one picture can weigh and still be saved.
    private static let pictureLimit = 10 * 1024 * 1024

    private static func picture(at url: URL, key: String) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(key, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, data.count <= pictureLimit else { return nil }
        return data
    }

    /// The hosts pictures are fetched from, and so the only ones the key
    /// is sent to besides the API itself.
    private static var uploadHosts: Set<String> {
        var hosts: Set<String> = [LinearTask.uploadHost]
        #if DEBUG
        // A stand-in for Linear serves its own pictures.
        if let other = ProcessInfo.processInfo.environment["BENCH_LINEAR_URL"].flatMap(URL.init(string:))?.host { hosts.insert(other) }
        #endif
        return hosts
    }

    /// The name on a key, which is also how a new key is checked.
    static func name(forKey key: String) async -> Result<String, LinearFailure> {
        await send(LinearAPI.body(LinearAPI.viewerQuery), key: key).flatMap { LinearAPI.parseViewer($0.data, status: $0.status) }
    }

    @MainActor static func forget() {
        cache = []
        scopedCache = [:]
        teamCache = []
        viewerID = nil
    }

    // MARK: Asking

    private struct Reply: Sendable {
        var data: Data
        var status: Int
    }

    /// Sends a query with the saved key.
    private static func ask(_ body: Data) async -> Result<Reply, LinearFailure> {
        // Off the main thread: the Keychain can stop to ask permission.
        guard let key = await Task.detached(operation: { LinearKey.read() }).value else { return .failure(.noKey) }
        return await send(body, key: key)
    }

    private static func send(_ body: Data, key: String) async -> Result<Reply, LinearFailure> {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // A personal key goes in bare. "Bearer" is for OAuth tokens.
        request.setValue(key, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return .success(Reply(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0))
        } catch {
            return .failure(.unreachable)
        }
    }

    private static var endpoint: URL {
        #if DEBUG
        // BENCH_LINEAR_URL points a test copy at a stand-in for Linear.
        if let other = ProcessInfo.processInfo.environment["BENCH_LINEAR_URL"].flatMap(URL.init(string:)) { return other }
        #endif
        return LinearAPI.endpoint
    }
}

/// Where the Linear key is kept: the Keychain. A test copy of Workbench
/// (one given its own support folder) keeps its key in that folder
/// instead, so trying things out never touches or asks for the real one.
enum LinearKey {
    private nonisolated static var service: String { (Bundle.main.bundleIdentifier ?? "me.birchtree.Bench") + ".linear" }
    private nonisolated static let account = "api-key"

    /// A key with the space around it taken off, or nil if that's all it was.
    private nonisolated static func tidy(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    nonisolated static func read() -> String? {
        #if DEBUG
        if let file = testFile {
            if let key = ProcessInfo.processInfo.environment["BENCH_LINEAR_KEY"], !key.isEmpty { return key }
            return tidy(try? String(contentsOf: file, encoding: .utf8))
        }
        #endif
        var query = match
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return tidy(String(data: data, encoding: .utf8))
    }

    @discardableResult
    nonisolated static func save(_ key: String) -> Bool {
        #if DEBUG
        if let file = testFile {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            return (try? key.write(to: file, atomically: true, encoding: .utf8)) != nil
        }
        #endif
        SecItemDelete(match as CFDictionary)
        var add = match
        add[kSecValueData] = Data(key.utf8)
        add[kSecAttrLabel] = "Workbench: Linear API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    nonisolated static func remove() {
        #if DEBUG
        if let file = testFile {
            try? FileManager.default.removeItem(at: file)
            return
        }
        #endif
        SecItemDelete(match as CFDictionary)
    }

    private nonisolated static var match: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    #if DEBUG
    /// The key's file in a test copy's own support folder, or nil in the
    /// real app.
    private nonisolated static var testFile: URL? {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_SUPPORT_DIR"], !dir.isEmpty else { return nil }
        return BenchPaths.support.appendingPathComponent("linear-key")
    }
    #endif
}

/// Whether Linear is connected, and as whom. The name is kept beside
/// Workbench's other files so the app knows it's connected without
/// reading the key.
@MainActor
@Observable
final class LinearAccount {
    static let shared = LinearAccount()

    /// The name on the saved key, or nil when Linear isn't connected.
    private(set) var name: String?
    private(set) var isChecking = false
    /// Why the last try at connecting didn't work.
    private(set) var problem: String?

    var isConnected: Bool { name != nil }

    @ObservationIgnored private let file: URL

    init(file: URL = BenchPaths.support.appendingPathComponent("linear-account.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            name = saved.name
            isReadOnly = saved.readOnly ?? false
            toldReadOnly = saved.toldReadOnly ?? false
        }
    }

    private struct Saved: Codable {
        var name: String
        /// Linear turned down a change with this key: it can only read.
        var readOnly: Bool?
        /// The note about it has been shown, so it never is again.
        var toldReadOnly: Bool?
    }

    /// True once Linear has turned down a change because the key can only
    /// read. Moving tickets when an agent starts then stops trying. A new
    /// key starts over.
    private(set) var isReadOnly = false
    @ObservationIgnored private var toldReadOnly = false

    private func save() {
        guard let name else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(name: name, readOnly: isReadOnly ? true : nil, toldReadOnly: toldReadOnly ? true : nil))
            .write(to: file, options: .atomic)
    }

    /// Notes that the key can only read. The first time, and only then,
    /// says so and what to do about it, for something Workbench tried on
    /// its own (a ticket moving when its agent starts). A change you made
    /// yourself says why it didn't stick each time, where it happens.
    func keyIsReadOnly(movingTicket identifier: String? = nil) {
        let first = !isReadOnly
        isReadOnly = true
        if let identifier, !toldReadOnly {
            toldReadOnly = true
            Toasts.shared.show("Linear tickets won't move when agents start",
                               subtitle: "\(identifier) kept its status: your key can only read. Add one with Write access in Settings.",
                               tone: .warning, for: .seconds(14))
            save()
        } else if first {
            save()
        }
    }

    /// Checks a key with Linear and keeps it if Linear knows it.
    func connect(_ key: String, check: (String) async -> Result<String, LinearFailure> = LinearIssues.name(forKey:),
                 save: (String) -> Bool = { LinearKey.save($0) }) async {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !isChecking else { return }
        isChecking = true
        problem = nil
        defer { isChecking = false }
        switch await check(key) {
        case .success(let name):
            guard save(key) else {
                problem = "Couldn't save the key in your Keychain."
                return
            }
            self.name = name
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A new key gets its own chance to change things.
            isReadOnly = false
            toldReadOnly = false
            try? JSONEncoder().encode(Saved(name: name)).write(to: file, options: .atomic)
        case .failure(let failure):
            problem = failure == .rejectedKey ? "Linear didn't accept that key. Copy it again and paste the whole thing." : failure.message
        }
    }

    /// Forgets the key and everything loaded with it.
    func disconnect(remove: () -> Void = { LinearKey.remove() }) {
        remove()
        name = nil
        problem = nil
        try? FileManager.default.removeItem(at: file)
        LinearIssues.forget()
    }
}
