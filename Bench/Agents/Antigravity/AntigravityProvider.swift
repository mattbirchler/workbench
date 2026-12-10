import BenchKit
import Foundation

/// Google's Antigravity CLI (`agy`), which runs Gemini.
///
/// In beta, and offered on a Mac that has `agy`. A tab starts `agy`,
/// with a first message or a past conversation, and the chat offers its
/// models. Its hooks tell Workbench what it's doing once you've
/// installed Workbench's plugin (`AntigravityPlugin`: `agy` takes no
/// hooks for a single launch). Its conversations are read for the chat,
/// recaps, past sessions and the meters, its terminal is worked from
/// the chat, and it answers Workbench's own questions (recaps,
/// splitting a message into tasks). See `docs/antigravity.md`.
struct AntigravityProvider: AgentProvider {
    nonisolated init() {}

    let id = AgentID.antigravity
    let name = "Antigravity"
    let productName = "Antigravity CLI"
    let symbol = "atom"
    let program = "agy"
    /// What new Antigravity tabs run in place of plain `agy`.
    let commandKey = "antigravityCommand"
    nonisolated var managedCommandOptions: [String: String] {
        [
            "-p": "-p makes Antigravity print one reply and quit.",
            "--prompt": "--prompt makes Antigravity print one reply and quit.",
            "-r": "Workbench resumes sessions itself, so leave out -r.",
            "--resume": "Workbench resumes sessions itself, so leave out --resume.",
            "--conversation": "Workbench resumes sessions itself, so leave out --conversation.",
        ]
    }
    let missingProgramNote = "Workbench could not find the Antigravity CLI. Install it from https://antigravity.google then open a new Antigravity tab."

    /// One account, the one `agy` is signed in to.
    func accountPrefix(claude: ClaudeProfile, agentAccount: UUID?) -> String { "" }

    nonisolated var hookInstaller: (any AgentHookInstaller)? { AntigravityPluginInstaller() }
    nonisolated func hookEvent(_ event: [String: Any]) -> [String: Any] { AntigravityPlugin.normalized(event) }

    nonisolated var driver: any AgentTerminalDriver { AntigravityTerminalDriver() }
    var catalog: AgentCatalog { AntigravityCatalog.catalog }
    /// `agy` keeps effort with the model it was picked for, and says
    /// which in its own footer.
    nonisolated func savedEffort(forModel model: String?) -> String? { nil }
    nonisolated var background: any AgentBackground { AntigravityBackground() }
    nonisolated var transcripts: any AgentTranscripts { AntigravityTranscripts() }

    /// `-i` starts with a message and stays open. `-r` picks a
    /// conversation back up by its id. The prompt goes in through the
    /// environment (see `AgentLaunch.Start.prompt`), and so does the note
    /// about `bench`, which the plugin's session-start hook hands over.
    ///
    /// That hook doesn't run when a conversation is picked back up, so
    /// the tab's record of its session is written here instead, the way
    /// the hook would have: the chat then has the conversation to show
    /// before you've said anything new.
    func launchArguments(for launch: AgentLaunch, environment: inout [String: String]) -> String {
        if let note = environment[launch.noteVariable], !note.isEmpty {
            environment[AntigravityPlugin.startVariable] = AntigravityPlugin.startOutput(note: note)
        }
        switch launch.start {
        case .fresh: return ""
        case .prompt(let variable): return #" -i "$\#(variable)""#
        case .resume(let session):
            if let record = environment["BENCH_SESSION_FILE"] {
                let event: [String: Any] = ["conversationId": session, "cwd": launch.folder, "hookEventName": "SessionStart",
                                            "transcriptPath": AntigravityTranscripts.file(ofConversation: session).path]
                try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]).write(to: URL(fileURLWithPath: record), options: .atomic)
            }
            return " -r \(shellQuote(session))"
        }
    }
}

/// What Antigravity offers in the chat.
enum AntigravityCatalog {
    /// Its own model list and the effort levels those models take. The
    /// chat's extras wait on the rest of the support.
    nonisolated static var catalog: AgentCatalog {
        let list = AntigravityModelList.current
        return AgentCatalog(models: list.models, efforts: list.efforts, quickCommands: [], features: [])
    }
}

/// The models `agy` offers, asked of `agy` itself (`agy models`) so the
/// list keeps up with it and with the account's plan. The last answer is
/// kept, and asked for again once each time the app runs.
///
/// `agy` lists a model once per effort level, as `gemini-4-neon-high`
/// and "Gemini 4 Neon (High)". `--model` also takes the name without the
/// level (`gemini-4-neon`) beside `--effort`, so the chat shows each
/// model once, with effort as its own setting like the other agents.
nonisolated enum AntigravityModelList {
    struct Listed: Equatable {
        var models: [ModelChoice] = []
        var efforts: [EffortLevel] = []
    }

    static let key = "antigravityModels"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var loaded: Listed?
    nonisolated(unsafe) private static var asked = false

    static var current: Listed {
        lock.lock()
        defer { lock.unlock() }
        if loaded == nil { loaded = parse(UserDefaults.standard.string(forKey: key) ?? "") }
        // Not from a test run, which shouldn't start agy.
        if !asked, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            asked = true
            Task.detached(priority: .utility) { refresh() }
        }
        return loaded ?? Listed()
    }

    /// The quick, cheap one, for a sentence or two. Nil leaves it to `agy`.
    static var small: String? { current.models.first { $0.alias.contains("hydrogen") }?.alias }

    private static func refresh() {
        guard let output = Tools.runInShell("agy models 2>/dev/null", timeout: 20) else { return }
        let found = parse(output)
        guard !found.models.isEmpty else { return }
        lock.lock()
        loaded = found
        lock.unlock()
        UserDefaults.standard.set(output, forKey: key)
    }

    /// One model per line, its id and its name with a tab between. Lines
    /// without a tab ("Fetching available models...") aren't models.
    static func parse(_ output: String) -> Listed {
        var listed = Listed()
        var seen = Set<EffortLevel>()
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(" ") else { continue }
            var slug = parts[0], name = parts[1]
            // "gemini-4-neon-high", "Gemini 4 Neon (High)": the level comes off both.
            if let dash = slug.lastIndex(of: "-"), let effort = EffortLevel(rawValue: String(slug[slug.index(after: dash)...])) {
                slug = String(slug[..<dash])
                if let open = name.lastIndex(of: "("), name.hasSuffix(")") { name = name[..<open].trimmingCharacters(in: .whitespaces) }
                seen.insert(effort)
            }
            if !listed.models.contains(where: { $0.alias == slug }) { listed.models.append(ModelChoice(alias: slug, name: name)) }
        }
        listed.efforts = EffortLevel.allCases.filter(seen.contains)
        return listed
    }
}

nonisolated extension AgentSetup {
    /// Getting the Antigravity CLI onto a Mac. `agy` asks you to sign in
    /// the first time it runs.
    static var antigravity: AgentSetup {
        AgentSetup(id: .antigravity, name: "Antigravity", product: "Antigravity CLI", maker: "Google's coding agent.", program: "agy",
                   symbol: "atom", page: URL(string: "https://antigravity.google")!,
                   isBeta: true, signInCommand: "agy",
                   install: { Install(command: "curl -fsSL https://antigravity.google/cli/install.sh | bash") })
    }
}
