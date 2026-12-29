import BenchKit
import CryptoKit
import Foundation
import Observation
import Synchronization

/// One Claude Code sign-in that Workbench can start Claude tabs with.
///
/// Claude Code keeps an account's sign-in, settings, and past sessions in
/// one folder: `~/.claude` normally, or whatever `CLAUDE_CONFIG_DIR` names.
/// So a second account is just a second folder. The standard one, in
/// `~/.claude`, leaves `CLAUDE_CONFIG_DIR` alone; every other one sets it.
///
/// Which one is your main account is a separate choice, kept in
/// `ClaudeAccountList`: any of them can be.
nonisolated struct ClaudeProfile: Codable, Identifiable, Hashable, Sendable {
    /// The standard account, the one Claude Code uses without being told.
    static let standardID = UUID(uuidString: "00000000-0000-0000-0000-00000000C1A0")!

    var id: UUID
    var name: String
    /// What `CLAUDE_CONFIG_DIR` is set to, exactly as written: Claude Code
    /// names the account's Keychain item after this string, so "~/x/" and
    /// "~/x" are different sign-ins. Nil for the standard account.
    var folder: String?
    /// True when Workbench made the folder, rather than finding it.
    var madeByWorkbench: Bool?

    /// True for the account in `~/.claude`. It says where the account's
    /// files, sign-in, and saved numbers are, not whether it's your main one.
    var isStandard: Bool { folder == nil }

    /// What the standard account is called until you rename it or make
    /// another account your main one.
    static let standardName = "Main"

    static func standard(named name: String = standardName) -> ClaudeProfile {
        ClaudeProfile(id: standardID, name: name, folder: nil)
    }

    /// The account's folder on disk.
    var configURL: URL {
        if let folder { return URL(fileURLWithPath: (folder as NSString).expandingTildeInPath) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    /// Where Claude Code keeps this account's session transcripts.
    var projectsURL: URL { configURL.appendingPathComponent("projects", isDirectory: true) }

    /// The Keychain item Claude Code keeps this account's sign-in in. With
    /// `CLAUDE_CONFIG_DIR` set, its name ends in the first 8 hex digits of
    /// the SHA-256 of that setting.
    var keychainService: String {
        guard let folder else { return "Claude Code-credentials" }
        let digest = SHA256.hash(data: Data(folder.precomposedStringWithCanonicalMapping.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "Claude Code-credentials-\(hex.prefix(8))"
    }

    /// Where Bench's status line step saved this account's plan numbers up
    /// to 0.16, every session writing over the last. Sessions started back
    /// then still do. `BENCH_STATUS_FILE` still names it, and `statusFolder`
    /// sits beside it.
    var statusFile: URL {
        isStandard ? BenchPaths.support.appendingPathComponent("claude-status.json")
            : BenchPaths.support.appendingPathComponent("claude-status-\(id.uuidString).json")
    }

    /// Where the status line step of each of this account's sessions keeps
    /// the plan numbers from its own last reply, one file per session.
    var statusFolder: URL { statusFile.appendingPathExtension("d") }

    /// What to type before `claude` to use this account. Empty for the standard one.
    var shellPrefix: String {
        guard let folder else { return "" }
        return "CLAUDE_CONFIG_DIR=\(Self.quote(folder)) "
    }

    /// The folder as people write it, with ~ for the home folder.
    var displayFolder: String {
        guard let folder else { return "~/.claude" }
        let home = NSHomeDirectory()
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}

/// The accounts and which is main, as saved in `claude-accounts.json`.
///
/// Taking an account off the list only stops Workbench offering it. It's
/// remembered in `removed`, so the tabs and past conversations that ran
/// under it still find their folder.
nonisolated struct ClaudeAccountList: Codable, Equatable, Sendable {
    /// The accounts to choose from: the standard one first unless it was
    /// removed, then the rest in the order they were added.
    private(set) var profiles: [ClaudeProfile] = [.standard()]
    /// Folders you removed, so a scan doesn't add them back.
    private(set) var ignored: [String] = []
    /// Accounts found on this Mac since you last looked at the list.
    var newlyFound: [UUID]?
    /// Your main account. Nil in files from before it could be changed,
    /// when it was always the standard one.
    private var chosenMain: UUID?
    private var removedProfiles: [ClaudeProfile]?

    private enum CodingKeys: String, CodingKey {
        case profiles, ignored, newlyFound
        case chosenMain = "main"
        case removedProfiles = "removed"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try values.decode([ClaudeProfile].self, forKey: .profiles)
        ignored = try values.decode([String].self, forKey: .ignored)
        newlyFound = try values.decodeIfPresent([UUID].self, forKey: .newlyFound)
        chosenMain = try values.decodeIfPresent(UUID.self, forKey: .chosenMain)
        removedProfiles = try values.decodeIfPresent([ClaudeProfile].self, forKey: .removedProfiles)

        // The standard account is always known, listed or removed, and
        // there's always one account to be main.
        let name = profiles.first(where: \.isStandard)?.name
        profiles.removeAll(where: \.isStandard)
        if let name {
            removedProfiles?.removeAll(where: \.isStandard)
            profiles.insert(.standard(named: name), at: 0)
        } else if profiles.isEmpty || !removed.contains(where: \.isStandard) {
            restore(ClaudeProfile.standardID)
        }
        newlyFound = newlyFound?.filter { id in profiles.contains { $0.id == id } }
    }

    /// Accounts you took off the list.
    var removed: [ClaudeProfile] { removedProfiles ?? [] }
    /// Every account whose conversations Workbench reads.
    var known: [ClaudeProfile] { profiles + removed }

    /// The account projects use unless they pick another.
    var main: ClaudeProfile {
        profiles.first { $0.id == chosenMain } ?? profiles.first(where: \.isStandard) ?? profiles[0]
    }

    /// The account with this id if it can be picked, or the main one.
    func offered(_ id: UUID?) -> ClaudeProfile {
        profiles.first { $0.id == id } ?? main
    }

    /// The account with this id, even one you removed, or the main one.
    func profile(_ id: UUID?) -> ClaudeProfile {
        known.first { $0.id == id } ?? main
    }

    /// The account a tab's sessions are under. A tab from before tabs kept
    /// their account, or whose account is long gone, ran under the standard
    /// one, whichever is main now.
    func profile(ofTab tabAccount: UUID?, project: UUID?) -> ClaudeProfile {
        let id = tabAccount ?? project
        return known.first { $0.id == id } ?? known.first(where: \.isStandard) ?? main
    }

    mutating func add(_ profile: ClaudeProfile) {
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
        if id != ClaudeProfile.standardID,
           let index = profiles.firstIndex(where: { $0.isStandard && $0.name == ClaudeProfile.standardName }) {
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
        if id == ClaudeProfile.standardID {
            profiles.insert(saved ?? .standard(), at: 0)
        } else if let saved {
            add(saved)
        }
    }
}

/// The Claude accounts Workbench knows: the one in `~/.claude`, plus any
/// others it found on this Mac or you added. One is your main account, and
/// each project can pick another.
@Observable
final class ClaudeAccounts {
    static let shared = ClaudeAccounts()

    private var list: ClaudeAccountList

    /// The accounts to choose from, in the order they were added.
    var profiles: [ClaudeProfile] { list.profiles }
    /// Accounts found on this Mac since you last looked at the list, for
    /// the "Workbench found…" note.
    var newlyFound: [UUID] { list.newlyFound ?? [] }
    private(set) var isScanning = false

    @ObservationIgnored private var accounts: [UUID: ClaudeAccount] = [:]
    @ObservationIgnored private var monitors: [UUID: PlanUsageMonitor] = [:]
    @ObservationIgnored private var started = false

    nonisolated private static let file = BenchPaths.support.appendingPathComponent("claude-accounts.json")

    private init() {
        var list = Self.snapshot.withLock { $0 }
        #if DEBUG
        // BENCH_EXTRA_ACCOUNT=<folder> adds a second account, for testing.
        if let folder = ProcessInfo.processInfo.environment["BENCH_EXTRA_ACCOUNT"], !folder.isEmpty,
           !list.known.contains(where: { $0.folder == folder }) {
            list.add(ClaudeProfile(id: UUID(), name: Self.name(forFolder: folder), folder: folder))
        }
        #endif
        self.list = list
        Self.publish(list)
    }

    nonisolated private static func load() -> ClaudeAccountList {
        guard let data = try? Data(contentsOf: file) else { return ClaudeAccountList() }
        if let saved = try? JSONDecoder().decode(ClaudeAccountList.self, from: data) { return saved }
        BenchPaths.setAside(file)
        return ClaudeAccountList()
    }

    /// The account projects use unless they pick another.
    var main: ClaudeProfile { list.main }
    var mainID: UUID { list.main.id }
    /// True once there's more than one account to choose from.
    var hasSeveral: Bool { profiles.count > 1 }

    /// The account with this id, even one taken off the list, or the main
    /// one if there's no such account.
    func profile(_ id: UUID?) -> ClaudeProfile { list.profile(id) }

    /// The account with this id if it's still on the list, or the main
    /// one. For anything new.
    func offered(_ id: UUID?) -> ClaudeProfile { list.offered(id) }

    /// The account a tab runs under.
    func profile(of tab: TabRecord, in project: Project?) -> ClaudeProfile {
        list.profile(ofTab: tab.claudeAccountID, project: project?.claudeAccountID)
    }

    /// The account whose folder holds this session transcript, or the main one.
    func profile(forTranscript path: String) -> ClaudeProfile {
        let known = list.known
        return TranscriptOwner.index(of: path, amongProjectFolders: known.map(\.projectsURL.path)).map { known[$0] } ?? main
    }

    /// Checks each account's sign-in now and then, and looks for accounts
    /// made outside Workbench.
    func start() {
        guard !started else { return }
        started = true
        for profile in profiles { account(for: profile.id).start() }
        for profile in profiles { monitor(for: profile.id).start() }
        scan()
    }

    /// Who's signed in to an account, and how it pays.
    func account(for id: UUID?) -> ClaudeAccount {
        let profile = profile(id)
        if let existing = accounts[profile.id] { return existing }
        let account = ClaudeAccount(profile: profile)
        accounts[profile.id] = account
        if started { account.start() }
        return account
    }

    /// An account's plan limits or spending.
    func monitor(for id: UUID?) -> PlanUsageMonitor {
        let profile = profile(id)
        if let existing = monitors[profile.id] { return existing }
        let monitor = PlanUsageMonitor(profile: profile, account: account(for: profile.id))
        monitors[profile.id] = monitor
        if started { monitor.start() }
        return monitor
    }

    // MARK: Changing the list

    /// Adds an account for `folder`, or returns the one already using it,
    /// back on the list if you had removed it.
    @discardableResult
    func add(name: String, folder: String, madeByWorkbench: Bool) -> ClaudeProfile {
        if let existing = list.known.first(where: { $0.folder == folder }) {
            restore(existing.id)
            return existing
        }
        let profile = ClaudeProfile(id: UUID(), name: name.isEmpty ? Self.name(forFolder: folder) : name,
                                    folder: folder, madeByWorkbench: madeByWorkbench)
        list.add(profile)
        save()
        _ = account(for: profile.id)
        _ = monitor(for: profile.id)
        return profile
    }

    /// Puts an account you removed back on the list.
    func restore(_ id: UUID) {
        guard !profiles.contains(where: { $0.id == id }) else { return }
        list.restore(id)
        save()
        account(for: id).start()
        monitor(for: id).start()
    }

    /// Makes an account your main one. Projects that haven't picked an
    /// account use it for new tabs from now on. Open tabs keep theirs.
    func makeMain(_ id: UUID) {
        guard id != mainID else { return }
        list.makeMain(id)
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, profiles.contains(where: { $0.id == id && $0.name != trimmed }) else { return }
        list.rename(id, to: trimmed)
        save()
    }

    /// Takes an account off the list, unless it's the main one. Its folder
    /// and sign-in stay where they are, so it still works in your own
    /// terminal, and so do the tabs and conversations that use it.
    func remove(_ id: UUID) {
        guard list.remove(id) else { return }
        accounts[id] = nil
        monitors[id]?.stop()
        monitors[id] = nil
        save()
    }

    /// You've seen the accounts Workbench found.
    func dismissFound() {
        guard !newlyFound.isEmpty else { return }
        list.newlyFound = []
        save()
    }

    private func save() {
        Self.publish(list)
        do {
            let data = try JSONEncoder().encode(list)
            try FileManager.default.createDirectory(at: BenchPaths.support, withIntermediateDirectories: true)
            try data.write(to: Self.file, options: .atomic)
        } catch {
            // Silent, this is an account that vanishes on the next launch.
            NSLog("Bench: couldn't save the account list: \(error)")
        }
    }

    // MARK: For code off the main thread

    /// Loaded on first use, so it never answers before the file is read.
    nonisolated private static let snapshot = Mutex(load())

    /// Every account, even ones taken off the list, readable from any
    /// thread, as for reading transcripts.
    nonisolated static var all: [ClaudeProfile] { snapshot.withLock { $0.known } }

    /// The main account, readable from any thread, for background work
    /// that no project is behind.
    nonisolated static var mainProfile: ClaudeProfile { snapshot.withLock { $0.main } }

    private static func publish(_ list: ClaudeAccountList) {
        snapshot.withLock { $0 = list }
    }

    // MARK: Finding accounts made outside Workbench

    /// Looks for Claude Code folders on this Mac that are signed in, and
    /// adds the ones Workbench doesn't know yet.
    func scan() {
        guard !isScanning else { return }
        isScanning = true
        let known = Set(list.known.compactMap(\.folder)).union(list.ignored)
        Task {
            let found = await Task.detached(priority: .utility) { Self.findSignedIn(skipping: known) }.value
            isScanning = false
            var added: [UUID] = []
            for folder in found where !list.known.contains(where: { $0.folder == folder }) && !list.ignored.contains(folder) {
                added.append(add(name: Self.name(forFolder: folder), folder: folder, madeByWorkbench: false).id)
            }
            if !added.isEmpty {
                list.newlyFound = newlyFound + added
                save()
                Analytics.capture(.claudeAccountsFound, ["count": added.count])
            }
        }
    }

    /// Folders that look like Claude Code's and are signed in.
    nonisolated static func findSignedIn(skipping known: Set<String>) -> [String] {
        Tools.resolveIfNeeded()
        guard let claude = Tools.path("claude") else { return [] }
        var result: [String] = []
        for folder in candidateFolders() where !known.contains(folder) {
            // The Keychain item is named after the exact string, so try it
            // with and without a trailing slash.
            let variants = folder.hasSuffix("/") ? [folder, String(folder.dropLast())] : [folder, folder + "/"]
            for variant in variants where !known.contains(variant) {
                if ClaudeAccount.read(claude: claude, folder: variant)?.loggedIn == true {
                    result.append(variant)
                    break
                }
            }
        }
        return result
    }

    /// Folders named like `~/.claude-work`, and any `CLAUDE_CONFIG_DIR` set
    /// in a shell profile or alias, that hold a Claude Code setup.
    nonisolated static func candidateFolders() -> [String] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let main = home + "/.claude"
        var folders: [String] = []
        func consider(_ path: String) {
            let expanded = expand(path)
            guard expanded != main, expanded != main + "/", !folders.contains(expanded) else { return }
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue else { return }
            let looksLikeClaude = [".claude.json", "projects", "settings.json", ".credentials.json"]
                .contains { fm.fileExists(atPath: (expanded as NSString).appendingPathComponent($0)) }
            if looksLikeClaude { folders.append(expanded) }
        }
        for name in (try? fm.contentsOfDirectory(atPath: home)) ?? [] where name.hasPrefix(".claude") && name != ".claude" {
            consider(home + "/" + name)
        }
        let config = home + "/.config"
        for name in (try? fm.contentsOfDirectory(atPath: config)) ?? [] where name.lowercased().hasPrefix("claude") {
            consider(config + "/" + name)
        }
        for path in profileSettings() { consider(path) }
        return folders
    }

    /// Every `CLAUDE_CONFIG_DIR=…` in the usual shell startup files.
    nonisolated static func profileSettings() -> [String] {
        let home = NSHomeDirectory()
        let files = [".zshrc", ".zprofile", ".zshenv", ".bashrc", ".bash_profile", ".profile",
                     ".config/fish/config.fish", ".aliases", ".zsh_aliases", ".bash_aliases"]
        // CLAUDE_CONFIG_DIR=~/x, ="~/x", ='~/x', and fish's `set -x CLAUDE_CONFIG_DIR ~/x`.
        let pattern = #"CLAUDE_CONFIG_DIR(?:=|\s+)["']?([^"'\s;)`]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var result: [String] = []
        for file in files {
            guard let text = try? String(contentsOfFile: home + "/" + file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                let line = String(line)
                for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let range = Range(match.range(at: 1), in: line) else { continue }
                    let value = String(line[range])
                    if !value.hasPrefix("-"), !result.contains(value) { result.append(value) }
                }
            }
        }
        return result
    }

    /// Expands ~ and $HOME the way the shell does for an unquoted path.
    nonisolated static func expand(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        for variable in ["${HOME}", "$HOME"] where path.hasPrefix(variable) {
            return home + path.dropFirst(variable.count)
        }
        return path
    }

    /// "Work" for `~/.claude-work`, "Account 2" for `~/.claude2`.
    nonisolated static func name(forFolder folder: String) -> String {
        var name = (folder.hasSuffix("/") ? String(folder.dropLast()) : folder)
        name = (name as NSString).lastPathComponent
        for prefix in [".claude", "claude"] where name.lowercased().hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
            break
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        if name.isEmpty || name.allSatisfy(\.isNumber) { return "Account \(name.isEmpty ? "2" : name)" }
        return name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// A new folder for an account you're adding: `~/.claude-<name>`, or
    /// `~/.claude-<name>-2` if that's taken.
    nonisolated static func newFolder(for name: String) -> String {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { result, c in if !(c == "-" && result.hasSuffix("-")) { result.append(c) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = NSHomeDirectory() + "/.claude-" + (slug.isEmpty ? "account" : slug)
        var folder = base
        var n = 2
        while FileManager.default.fileExists(atPath: folder) {
            folder = "\(base)-\(n)"
            n += 1
        }
        return folder
    }

    /// What a new account shares with `~/.claude`, as links, so a change
    /// to your settings or skills shows up in both.
    nonisolated static let shareable = ["settings.json", "CLAUDE.md", "commands", "agents", "skills",
                                        "output-styles", "plugins", "keybindings.json", "hooks"]

    /// Makes an account's folder, linking in what it should share.
    nonisolated static func makeFolder(_ folder: String, sharing: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard sharing else { return }
        let main = ClaudeProfile.standard().configURL
        for name in shareable {
            let source = main.appendingPathComponent(name)
            let target = URL(fileURLWithPath: folder).appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: target.path) else { continue }
            try? fm.createSymbolicLink(at: target, withDestinationURL: source)
        }
    }
}
