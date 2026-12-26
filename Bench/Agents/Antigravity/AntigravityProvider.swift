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
            "--print": "--print makes Antigravity print one reply and quit.",
            "--prompt": "--prompt makes Antigravity print one reply and quit.",
            "-c": "Workbench resumes sessions itself, so leave out -c.",
            "--continue": "Workbench resumes sessions itself, so leave out --continue.",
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
    nonisolated func displayModel(for raw: String) -> (name: String, effort: String?) {
        let (name, effort) = AntigravityModels.split(raw)
        return (AntigravityModels.name(name), effort)
    }
    func slashCommands(forProject path: String) -> [SlashCommand] {
        AntigravitySlashCommands.shared.commands(forProject: path)
    }
    func version() -> String? { AntigravityVersion.shared.current() }
    func accountSummary(claudeAccountID: UUID?) -> String? { AntigravityAccountInfo.current() }
    nonisolated var background: any AgentBackground { AntigravityBackground() }
    nonisolated var transcripts: any AgentTranscripts { AntigravityTranscripts() }

    private static let settingsFile = BenchPaths.support.appendingPathComponent("antigravity-settings.json")

    /// Per-session `title` command passed via `--settings` (never saved to
    /// `settings.json`). `agy` pipes its full live state JSON to stdin on
    /// every change, which lets Workbench:
    /// - show the real conversation title in tabs, sidebar, and `bench status`
    /// - switch/clear the chat immediately on `/clear`, `/resume`, and `/fork`
    /// - update the model and effort pill immediately on `/model` and `/effort`
    /// - remember the signed-in email and plan tier for `/status`
    /// If the user already has their own `title` command configured, it runs
    /// that for the displayed title so their terminal looks unchanged.
    nonisolated static let titleCommand = #"e=$(cat); cid=$(printf '%s' "$e" | sed -nE 's/.*"conversation_id":"([0-9a-fA-F-]+)".*/\1/p' | head -n 1); title=$(printf '%s' "$e" | sed -nE 's/.*"conversation_title":"(([^"\\]|\\.)*)".*/\1/p' | head -n 1); model=$(printf '%s' "$e" | sed -nE 's/.*"model":\{[^}]*"display_name":"(([^"\\]|\\.)*)".*/\1/p' | head -n 1); effort=$(printf '%s' "$e" | sed -nE 's/.*"model":\{[^}]*"effort":"([a-z]+)".*/\1/p' | head -n 1); if [ -n "$BENCH_STATE_FILE" ]; then if [ -n "$cid" ] && [ "$cid" != "$(cat "$BENCH_STATE_FILE.cid" 2>/dev/null)" ]; then printf '%s' "$cid" > "$BENCH_STATE_FILE.cid"; tp="$HOME/.gemini/antigravity-cli/brain/$cid/.system_generated/logs/transcript_full.jsonl"; sj=$(printf '{"conversationId":"%s","hookEventName":"SessionStart","transcriptPath":"%s"}' "$cid" "$tp"); if [ -n "$BENCH_SESSION_FILE" ]; then printf '%s' "$sj" > "$BENCH_SESSION_FILE.$$.tmp" && mv -f "$BENCH_SESSION_FILE.$$.tmp" "$BENCH_SESSION_FILE"; fi; printf '%s' "$sj" > "$BENCH_STATE_FILE.start.$$.tmp" && mv -f "$BENCH_STATE_FILE.start.$$.tmp" "$BENCH_STATE_FILE.start.json"; fi; mv="$model|$effort"; if [ -n "$model" ] && [ "$mv" != "$(cat "$BENCH_STATE_FILE.mval" 2>/dev/null)" ]; then printf '%s' "$mv" > "$BENCH_STATE_FILE.mval"; if [ -n "$effort" ]; then mj=$(printf '{"to_model":"%s","effort":"%s"}' "$model" "$effort"); else mj=$(printf '{"to_model":"%s"}' "$model"); fi; printf '%s' "$mj" > "$BENCH_STATE_FILE.model.$$.tmp" && mv -f "$BENCH_STATE_FILE.model.$$.tmp" "$BENCH_STATE_FILE.model.json"; fi; if [ -n "$BENCH_ANTIGRAVITY_ACCOUNT_FILE" ]; then email=$(printf '%s' "$e" | sed -nE 's/.*"email":"([^"]+)".*/\1/p' | head -n 1); tier=$(printf '%s' "$e" | sed -nE 's/.*"plan_tier":"([^"]+)".*/\1/p' | head -n 1); if [ -n "$email" ]; then acct="$tier|$email"; if [ "$acct" != "$(cat "$BENCH_ANTIGRAVITY_ACCOUNT_FILE" 2>/dev/null)" ]; then printf '%s' "$acct" > "$BENCH_ANTIGRAVITY_ACCOUNT_FILE.$$.tmp" && mv -f "$BENCH_ANTIGRAVITY_ACCOUNT_FILE.$$.tmp" "$BENCH_ANTIGRAVITY_ACCOUNT_FILE"; fi; fi; fi; fi; if [ -n "$BENCH_USER_TITLE_COMMAND" ]; then printf '%s' "$e" | /bin/sh -c "$BENCH_USER_TITLE_COMMAND"; elif [ -n "$title" ]; then printf '✳ %s' "$title"; else printf '✳ Antigravity'; fi"#

    nonisolated static var sessionSettings: [String: Any] {
        ["title": ["type": "command", "command": titleCommand]]
    }

    /// The user's own `title` command in `~/.gemini/antigravity-cli/settings.json`,
    /// when configured and enabled, so Workbench's wrapper preserves it.
    nonisolated static func userTitleCommand(in settingsPath: URL = AntigravityTranscripts.home.appendingPathComponent("settings.json")) -> String? {
        guard let data = try? Data(contentsOf: settingsPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? [String: Any],
              (title["enabled"] as? Bool) != false,
              let command = title["command"] as? String, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return command
    }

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
        var arguments = ""
        if let note = environment[launch.noteVariable], !note.isEmpty {
            environment[AntigravityPlugin.startVariable] = AntigravityPlugin.startOutput(note: note)
        }
        environment["BENCH_ANTIGRAVITY_ACCOUNT_FILE"] = AntigravityAccountInfo.file.path
        if let ownTitle = Self.userTitleCommand() {
            environment["BENCH_USER_TITLE_COMMAND"] = ownTitle
        }
        let userWords = ClaudeCommandCheck.words(of: command())
        let userSetsSettings = userWords.contains { $0 == "--settings" || $0.hasPrefix("--settings=") || $0 == "-settings" || $0.hasPrefix("-settings=") }
        if !userSetsSettings,
           let data = try? JSONSerialization.data(withJSONObject: Self.sessionSettings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            if (try? Data(contentsOf: Self.settingsFile)) != data {
                try? FileManager.default.createDirectory(at: Self.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: Self.settingsFile, options: .atomic)
            }
            arguments += " --settings \(shellQuote(Self.settingsFile.path))"
        }
        if let model = launch.model { arguments += " --model \(shellQuote(model))" }
        if let effort = launch.effort { arguments += " --effort \(effort.rawValue)" }
        switch launch.start {
        case .fresh: return arguments
        case .prompt(let variable): return arguments + #" -i "$\#(variable)""#
        case .resume(let session):
            if let record = environment["BENCH_SESSION_FILE"] {
                let event: [String: Any] = ["conversationId": session, "cwd": launch.folder, "hookEventName": "SessionStart",
                                            "transcriptPath": AntigravityTranscripts.file(ofConversation: session).path]
                try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]).write(to: URL(fileURLWithPath: record), options: .atomic)
            }
            return arguments + " -r \(shellQuote(session))"
        }
    }
}

/// What Antigravity offers in the chat.
enum AntigravityCatalog {
    /// Its own model list, effort levels, quick commands, and supported chat
    /// features. Side questions (`/btw`) aren't supported in headless mode.
    nonisolated static var catalog: AgentCatalog {
        let list = AntigravityModelList.current
        return AgentCatalog(models: list.models, efforts: list.efforts, quickCommands: [.compact, .clear],
                            features: [.questionCards, .permissionModes, .subagents, .pictures])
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
        // Not from a test run, which shouldn't start agy, or depend on what
        // it calls its models on this Mac today.
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if loaded == nil { loaded = isTesting ? Listed() : parse(UserDefaults.standard.string(forKey: key) ?? "") }
        if !asked, !isTesting {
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

    /// One model per line, its id and its name with a tab (or multiple spaces
    /// when printed to a terminal) between. Lines without a pair ("Fetching
    /// available models...") aren't models.
    static func parse(_ output: String) -> Listed {
        var listed = Listed()
        var seen = Set<EffortLevel>()
        for rawLine in output.split(separator: "\n") {
            // Spinner frames use carriage returns ahead of the first model line.
            let line = rawLine.split(separator: "\r").last.map(String.init) ?? String(rawLine)
            let parts: [String]
            if line.contains("\t") {
                parts = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            } else if let gap = line.range(of: #"\s{2,}"#, options: .regularExpression) {
                parts = [String(line[..<gap.lowerBound]).trimmingCharacters(in: .whitespaces),
                         String(line[gap.upperBound...]).trimmingCharacters(in: .whitespaces)]
            } else {
                continue
            }
            guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(" "), !parts[1].isEmpty else { continue }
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

/// The installed `agy` CLI version, asked for once and cached for `/status`.
@MainActor @Observable
final class AntigravityVersion {
    static let shared = AntigravityVersion()
    private(set) var version: String?
    @ObservationIgnored private var asked = false

    func current() -> String? {
        if !asked {
            asked = true
            Task {
                version = await Task.detached(priority: .utility) { Self.read() }.value
            }
        }
        return version
    }

    nonisolated private static func read() -> String? {
        Tools.resolveIfNeeded()
        guard let agy = Tools.path("agy") else { return nil }
        return Tools.run(agy, ["--version"], environment: Tools.environment)?
            .split(whereSeparator: \.isWhitespace).first.map(String.init)
    }
}

/// Signed-in Antigravity account info (`plan_tier|email`) cached by the
/// per-session title command, shown in `/status`.
nonisolated enum AntigravityAccountInfo {
    static var file: URL { BenchPaths.support.appendingPathComponent("antigravity-account.txt") }

    static func current(at url: URL = file) -> String? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let items = [parts[0], parts[1]].filter { !$0.isEmpty }
        return items.isEmpty ? nil : items.joined(separator: " · ")
    }
}

/// Slash commands for Antigravity tabs: its own built-in commands plus
/// skills from the project (`.agents/skills`) and global config
/// (`~/.gemini/config/skills`, `~/.agents/skills`).
@Observable
final class AntigravitySlashCommands {
    static let shared = AntigravitySlashCommands()

    private(set) var commands: [String: [SlashCommand]] = [:]
    @ObservationIgnored private var loaded: [String: Date] = [:]
    @ObservationIgnored private var loading: Set<String> = []

    nonisolated static let builtIn: [SlashCommand] = [
        .init(name: "add-dir", description: "Add another folder to this workspace", argumentHint: "<path>", source: .builtIn),
        .init(name: "agents", description: "Switch custom agents or monitor subagents", source: .builtIn, opensInTerminal: true),
        .init(name: "artifact", description: "Review artifacts from this conversation", source: .builtIn, opensInTerminal: true),
        .init(name: "boost", description: "Run multi-agent deep reasoning on a hard problem", argumentHint: "<task>", source: .builtIn),
        .init(name: "browser", description: "Delegate web browsing and UI checks to the browser subagent", argumentHint: "<task>", source: .builtIn),
        .init(name: "changelog", description: "View Antigravity CLI release notes", source: .builtIn, opensInTerminal: true),
        .init(name: "clear", description: "Start over with an empty conversation", source: .builtIn),
        .init(name: "compact", description: "Summarize the conversation to free up context", argumentHint: "[instructions]", source: .builtIn),
        .init(name: "config", description: "Open Antigravity CLI settings", source: .builtIn, opensInTerminal: true),
        .init(name: "context", description: "Inspect context window usage", source: .builtIn, opensInTerminal: true),
        .init(name: "copy", description: "Copy the last response", argumentHint: "[n]", source: .builtIn),
        .init(name: "diff", description: "View changes, turns, and commits", source: .builtIn, opensInTerminal: true),
        .init(name: "effort", description: "Set reasoning effort for the active model", argumentHint: "<low|medium|high|xhigh|max>", source: .builtIn),
        .init(name: "fork", description: "Branch this conversation into a new session", source: .builtIn),
        .init(name: "goal", description: "Work autonomously until a goal is verified complete", argumentHint: "<objective>", source: .builtIn),
        .init(name: "grill-me", description: "Interview you one question at a time to lock down a plan", argumentHint: "[task]", source: .builtIn),
        .init(name: "help", description: "List every command", source: .builtIn, opensInTerminal: true),
        .init(name: "hooks", description: "Inspect active hooks", source: .builtIn, opensInTerminal: true),
        .init(name: "learn", description: "Capture corrections as persistent rules or skills", argumentHint: "[instruction]", source: .builtIn),
        .init(name: "mcp", description: "Manage MCP servers", source: .builtIn, opensInTerminal: true),
        .init(name: "model", description: "Switch the model", argumentHint: "<model>", source: .builtIn),
        .init(name: "permissions", description: "Manage tool permission rules", source: .builtIn, opensInTerminal: true),
        .init(name: "plan", description: "Explore the codebase and draft an implementation plan", argumentHint: "[task]", source: .builtIn),
        .init(name: "plugin", description: "Manage plugins", source: .builtIn, opensInTerminal: true),
        .init(name: "rename", description: "Name this conversation", argumentHint: "<name>", source: .builtIn),
        .init(name: "resume", description: "Pick up a past conversation", source: .builtIn, opensInTerminal: true),
        .init(name: "rewind", description: "Roll back to an earlier message", source: .builtIn, opensInTerminal: true),
        .init(name: "schedule", description: "Set a timer or recurring schedule", argumentHint: "<when> <task>", source: .builtIn),
        .init(name: "skills", description: "Browse loaded skills", source: .builtIn, opensInTerminal: true),
        .init(name: "status", description: "See your account, model, and setup", source: .builtIn, opensInTerminal: true),
        .init(name: "swarm", description: "Coordinate parallel workers on a shared board", argumentHint: "<task>", source: .builtIn),
        .init(name: "tasks", description: "Monitor background shell tasks", source: .builtIn, opensInTerminal: true),
        .init(name: "teamwork", description: "Launch collaborative multi-agent teams", argumentHint: "<task>", source: .builtIn),
        .init(name: "usage", description: "See your plan's limits and what you've used", source: .builtIn, opensInTerminal: true),
    ]

    func commands(forProject path: String) -> [SlashCommand] {
        guard !path.isEmpty else { return Self.builtIn }
        refresh(path: path)
        return commands[path] ?? Self.builtIn
    }

    private func refresh(path: String) {
        guard !loading.contains(path), Date().timeIntervalSince(loaded[path] ?? .distantPast) > 30 else { return }
        loading.insert(path)
        Task {
            let found = await Task.detached(priority: .utility) { Self.find(projectPath: path) }.value
            loading.remove(path)
            loaded[path] = .now
            if commands[path] != found { commands[path] = found }
        }
    }

    nonisolated static func find(projectPath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SlashCommand] {
        var byName: [String: SlashCommand] = [:]
        for command in builtIn { byName[command.name] = command }
        for folder in [home.appendingPathComponent(".agents/skills"), home.appendingPathComponent(".gemini/config/skills")] {
            for skill in skills(in: folder, source: .user) { byName[skill.name] = skill }
        }
        let projectSkills = URL(fileURLWithPath: projectPath).appendingPathComponent(".agents/skills")
        for skill in skills(in: projectSkills, source: .project) { byName[skill.name] = skill }
        return byName.values.sorted { $0.name < $1.name }
    }

    nonisolated private static func skills(in folder: URL, source: SlashCommand.Source) -> [SlashCommand] {
        let resolved = folder.resolvingSymlinksInPath()
        let entries = (try? FileManager.default.contentsOfDirectory(at: resolved, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { dir in
            let file = dir.resolvingSymlinksInPath().appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let meta = frontmatter(text)
            guard meta["user-invocable"]?.lowercased() != "false" else { return nil }
            let name = meta["name"].flatMap { $0.isEmpty ? nil : $0 } ?? dir.lastPathComponent
            return SlashCommand(name: name, description: meta["description"] ?? "", argumentHint: meta["argument-hint"], source: source)
        }
    }

    nonisolated private static func frontmatter(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return [:] }
        var fields: [String: String] = [:]
        for line in lines[1..<end] {
            guard !line.hasPrefix(" "), let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
        }
        return fields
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
