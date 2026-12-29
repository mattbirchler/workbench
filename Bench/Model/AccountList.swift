import Foundation

/// One sign-in of an agent that keeps each account in a folder of its own:
/// Claude Code (`ClaudeProfile`) or Codex (`CodexProfile`).
nonisolated protocol AccountProfile: Codable, Identifiable, Hashable, Sendable where ID == UUID {
    /// The standard account's id: the one the agent uses without being told.
    static var standardID: UUID { get }
    static func standard(named name: String) -> Self

    var id: UUID { get }
    var name: String { get set }
    /// The folder the agent is pointed at. Nil for the standard account.
    var folder: String? { get }
}

nonisolated extension AccountProfile {
    /// True for the account in the agent's usual folder. It says where the
    /// account's files and sign-in are, not whether it's your main one.
    var isStandard: Bool { folder == nil }

    /// What the standard account is called until you rename it or make
    /// another account your main one.
    static var standardName: String { "Main" }
}

/// The accounts and which is main, for one agent, as saved
/// in `claude-accounts.json` and `codex-accounts.json`.
///
/// Taking an account off the list only stops Workbench offering it. It's
/// remembered in `removed`, so the tabs and past conversations that ran
/// under it still find their folder.
nonisolated struct AccountList<Profile: AccountProfile>: Codable, Equatable, Sendable {
    /// The accounts to choose from: the standard one first unless it was
    /// removed, then the rest in the order they were added.
    private(set) var profiles: [Profile] = [Profile.standard(named: Profile.standardName)]
    /// Folders you removed, so a scan doesn't add them back.
    private(set) var ignored: [String] = []
    /// Accounts found on this Mac since you last looked at the list.
    var newlyFound: [UUID]?
    /// Your main account. Nil in files from before it could be changed,
    /// when it was always the standard one.
    private var chosenMain: UUID?
    private var removedProfiles: [Profile]?

    private enum CodingKeys: String, CodingKey {
        case profiles, ignored, newlyFound
        case chosenMain = "main"
        case removedProfiles = "removed"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try values.decode([Profile].self, forKey: .profiles)
        ignored = try values.decode([String].self, forKey: .ignored)
        newlyFound = try values.decodeIfPresent([UUID].self, forKey: .newlyFound)
        chosenMain = try values.decodeIfPresent(UUID.self, forKey: .chosenMain)
        removedProfiles = try values.decodeIfPresent([Profile].self, forKey: .removedProfiles)

        // The standard account is always known, listed or removed, and
        // there's always one account to be main.
        let name = profiles.first(where: \.isStandard)?.name
        profiles.removeAll(where: \.isStandard)
        if let name {
            removedProfiles?.removeAll(where: \.isStandard)
            profiles.insert(Profile.standard(named: name), at: 0)
        } else if profiles.isEmpty || !removed.contains(where: \.isStandard) {
            restore(Profile.standardID)
        }
        newlyFound = newlyFound?.filter { id in profiles.contains { $0.id == id } }
    }

    /// Accounts you took off the list.
    var removed: [Profile] { removedProfiles ?? [] }
    /// Every account whose conversations Workbench reads.
    var known: [Profile] { profiles + removed }

    /// The account projects use unless they pick another.
    var main: Profile {
        profiles.first { $0.id == chosenMain } ?? profiles.first(where: \.isStandard) ?? profiles[0]
    }

    /// The account with this id if it can be picked, or the main one.
    func offered(_ id: UUID?) -> Profile {
        profiles.first { $0.id == id } ?? main
    }

    /// The account with this id, even one you removed, or the main one.
    func profile(_ id: UUID?) -> Profile {
        known.first { $0.id == id } ?? main
    }

    /// The account a tab's sessions are under. A tab from before tabs kept
    /// their account, or whose account is long gone, ran under the standard
    /// one, whichever is main now.
    func profile(ofTab tabAccount: UUID?, project: UUID?) -> Profile {
        let id = tabAccount ?? project
        return known.first { $0.id == id } ?? known.first(where: \.isStandard) ?? main
    }

    mutating func add(_ profile: Profile) {
        profiles.append(profile)
        if let folder = profile.folder { ignored.removeAll { $0 == folder } }
    }

    mutating func rename(_ id: UUID, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = name
    }

    /// Makes an account the one projects use unless they pick another.
    mutating func makeMain(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        chosenMain = id
        // An account called "Main" that isn't would only confuse.
        if id != Profile.standardID,
           let index = profiles.firstIndex(where: { $0.isStandard && $0.name == Profile.standardName }) {
            profiles[index].name = "Account 1"
        }
    }

    /// Takes an account off the list. The main one stays: make another main
    /// first. Returns whether it was removed.
    @discardableResult
    mutating func remove(_ id: UUID) -> Bool {
        guard id != main.id, let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        let profile = profiles.remove(at: index)
        removedProfiles = removed.filter { $0.id != id } + [profile]
        if let folder = profile.folder, !ignored.contains(folder) { ignored.append(folder) }
        newlyFound?.removeAll { $0 == id }
        return true
    }

    /// Puts an account you removed back. The standard one can always be.
    mutating func restore(_ id: UUID) {
        guard !profiles.contains(where: { $0.id == id }) else { return }
        let saved = removed.first { $0.id == id }
        removedProfiles?.removeAll { $0.id == id }
        if id == Profile.standardID {
            profiles.insert(saved ?? Profile.standard(named: Profile.standardName), at: 0)
        } else if let saved {
            add(saved)
        }
    }
}
