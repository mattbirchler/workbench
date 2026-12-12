import BenchKit
import Foundation

/// One coding agent Workbench can run in a tab, and everything about it
/// that differs from another: how it's started, how it's asked to report
/// what it's doing, where it keeps its conversations.
///
/// The rest of the app works with tabs, sessions and transcripts and asks
/// a provider for the parts only that agent's own command-line tool
/// knows. Code outside `Bench/Agents` shouldn't check which agent a tab
/// runs: it calls the tab's provider, so a feature written once works for
/// every agent.
protocol AgentProvider: Sendable {
    var id: AgentID { get }
    /// What the agent is called in the app: "Claude".
    var name: String { get }
    /// The command-line tool people install: "Claude Code".
    var productName: String { get }
    /// The SF Symbol for its tabs.
    var symbol: String { get }
    /// The program a tab runs when you haven't set your own command: "claude".
    var program: String { get }
    /// The saved setting that holds your own command, when you have one.
    var commandKey: String { get }
    /// Flags or subcommands Workbench manages itself (or that stop a tab
    /// from staying interactive), paired with the warning shown in Settings.
    nonisolated var managedCommandOptions: [String: String] { get }
    /// Printed in the tab when `program` isn't installed.
    var missingProgramNote: String { get }
    /// What to type before the program to start it signed in to a tab's
    /// account: each account is a folder of its own, named by a variable.
    /// `claude` is the tab's Claude account, and `agentAccount` its account
    /// for any other agent. Empty for the main account.
    func accountPrefix(claude: ClaudeProfile, agentAccount: UUID?) -> String

    /// True while support for the agent is still being built. It isn't
    /// offered until its switch is turned on by hand (it has no row in
    /// Settings), setup doesn't mention it, and Workbench's own
    /// background work never goes to it.
    nonisolated var isHidden: Bool { get }

    /// Puts Workbench's hooks where the agent reads them, for an agent
    /// that can't be handed hooks for a single launch. Nil for one that can.
    nonisolated var hookInstaller: (any AgentHookInstaller)? { get }
    /// A hook event as the rest of the app reads one. Every reader of
    /// hook events expects the names Claude Code uses (`session_id`,
    /// `transcript_path`, `tool_name`, `tool_input`), so an agent that
    /// names things its own way puts them into that shape here. Events
    /// that aren't this agent's come back unchanged.
    nonisolated func hookEvent(_ event: [String: Any]) -> [String: Any]

    /// Works the agent's terminal: its keys, title and screen.
    nonisolated var driver: any AgentTerminalDriver { get }
    /// Its models, effort levels and commands, and which of the chat's
    /// features it has.
    var catalog: AgentCatalog { get }
    /// The effort level the agent has saved for a model, which a session
    /// uses until you change it. Nil when it has none.
    nonisolated func savedEffort(forModel model: String?) -> String?
    /// How a model id from a hook reads in the app, and any effort level
    /// baked into it.
    nonisolated func displayModel(for raw: String) -> (name: String, effort: String?)
    /// The slash commands offered in a project's chat composer.
    func slashCommands(forProject path: String) -> [SlashCommand]
    /// The installed CLI's version, for `/status`. Nil when unknown.
    func version() -> String?
    /// Who's signed in for `/status`, when known.
    func accountSummary(claudeAccountID: UUID?) -> String?
    /// Runs the agent out of sight, and knows its account and prices.
    nonisolated var background: any AgentBackground { get }
    /// Reads the agent's session files.
    nonisolated var transcripts: any AgentTranscripts { get }

    /// What follows the command in a new tab: the flags that make the
    /// agent report to Workbench, take in the note about `bench`, and
    /// start, continue or pick up a conversation. Called once per launch,
    /// and free to write whatever files those flags point at. May add to
    /// `environment`, which the tab's shell starts with.
    func launchArguments(for launch: AgentLaunch, environment: inout [String: String]) -> String
}

/// What to call an agent in a sentence.
struct AgentWording {
    /// "Claude": who you're talking to.
    var name: String
    /// "Claude Code": the program that runs in the terminal.
    var product: String
}

extension AgentProvider {
    nonisolated var isHidden: Bool { false }
    nonisolated var managedCommandOptions: [String: String] { [:] }
    nonisolated var hookInstaller: (any AgentHookInstaller)? { nil }
    nonisolated func hookEvent(_ event: [String: Any]) -> [String: Any] { event }
    nonisolated func displayModel(for raw: String) -> (name: String, effort: String?) {
        (ContextUsage.modelName(raw), nil)
    }
    func slashCommands(forProject path: String) -> [SlashCommand] {
        SlashCommandLibrary.shared.commands(forProject: path)
    }
    func version() -> String? { nil }
    func accountSummary(claudeAccountID: UUID?) -> String? { nil }

    var wording: AgentWording { AgentWording(name: name, product: productName) }

    /// The start of the command a tab types: yours, or the plain program.
    /// The provider's own flags go after it, so a wrapper has to pass its
    /// arguments on. Line breaks become spaces, since a newline would run
    /// the command early.
    func command(_ defaults: UserDefaults = .standard) -> String {
        let typed = (defaults.string(forKey: commandKey) ?? "")
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? program : typed
    }
}

/// What a provider is told about the tab it's starting in.
struct AgentLaunch {
    /// How the conversation begins.
    enum Start: Equatable {
        case fresh
        /// With a first message, which is in the tab's environment under
        /// this name. It isn't typed out: the command is typed before the
        /// shell is ready, and macOS drops typed-ahead input past 1,024
        /// bytes, which cut long prompts off before the Return.
        case prompt(variable: String)
        /// Picking a past conversation back up, by the agent's own id for it.
        case resume(session: String)
    }

    var tabID: UUID
    /// The project folder the tab opens in.
    var folder: String
    var start: Start
    var account: ClaudeProfile
    /// The environment variable holding what the agent is told about
    /// `bench` (`BenchCommand.note`), for the same reason as the prompt.
    var noteVariable: String
}

/// The agents this copy of Workbench can run.
enum Agents {
    nonisolated static let claude = ClaudeProvider()
    nonisolated static let codex = CodexProvider()
    nonisolated static let antigravity = AntigravityProvider()
    /// Every agent this version knows how to run, the standard one first.
    /// A saved tab keeps working whether or not its agent is still
    /// offered. This is the one list of agents: the lists of their
    /// background sides and session readers are made from it, and a new
    /// agent is added here and to `AgentSetup.all`.
    nonisolated static let all: [any AgentProvider] = [claude, codex, antigravity]

    /// The agents you can start a new tab with.
    static var offered: [any AgentProvider] { all.filter { isOffered($0.id) } }

    /// Where your choice of agent for new tabs is kept.
    nonisolated static let defaultAgentKey = "defaultAgent"

    /// The agent you chose for new tabs, while it's still offered.
    nonisolated static func standardID(defaults: UserDefaults = .standard,
                                       installed: (String) -> Bool = AgentPrograms.isInstalled) -> AgentID {
        let programs = allBackgrounds.map { (id: $0.agent, program: $0.program) }
        guard let saved = defaults.string(forKey: defaultAgentKey) else {
            // Nothing chosen: the standard agent, unless it's missing and
            // another one on offer is here.
            if let standard = programs.first(where: { $0.id == .standard }), installed(standard.program) { return .standard }
            return programs.first { $0.id != .standard && installed($0.program) && isOffered($0.id, defaults: defaults, installed: installed) }?.id ?? .standard
        }
        let id = AgentID(rawValue: saved)
        let known = programs.contains { $0.id == id }
        return known && isOffered(id, defaults: defaults, installed: installed) ? id : .standard
    }

    /// The agent a new tab runs when nothing says otherwise.
    static var standard: any AgentProvider { provider(standardID()) ?? all[0] }

    /// The agent a name means, as typed: "codex", "Claude", "claude code".
    static func offered(named name: String) -> (any AgentProvider)? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        return offered.first { $0.id.rawValue == wanted || $0.name.lowercased() == wanted || $0.wording.product.lowercased() == wanted }
    }

    /// Where the switch for an agent you can turn off is kept:
    /// "codexEnabled". It turns the agent on or off by hand. Left alone,
    /// the agent is offered on a Mac that has it installed.
    nonisolated static func switchKey(for id: AgentID) -> String { "\(id.rawValue)Enabled" }

    /// The agents with a switch in Settings: every one but the standard
    /// agent and those still hidden.
    static var optional: [any AgentProvider] { all.filter { $0.id != AgentID.standard && !$0.isHidden } }

    /// The standard agent is always offered. Any other is offered when
    /// its switch says so, or, with the switch left alone, when it's
    /// installed. A hidden agent is only offered with its switch on.
    nonisolated static func isOffered(_ id: AgentID, defaults: UserDefaults = .standard,
                                      installed: (String) -> Bool = AgentPrograms.isInstalled) -> Bool {
        guard id != .standard, let agent = all.first(where: { $0.background.agent == id }) else { return true }
        let key = switchKey(for: id)
        if defaults.object(forKey: key) != nil { return defaults.bool(forKey: key) }
        return !agent.isHidden && installed(agent.background.program)
    }

    /// True for an agent whose support is still being built.
    nonisolated static func isHidden(_ id: AgentID) -> Bool {
        all.first { $0.background.agent == id }?.isHidden ?? false
    }

    /// A hook event in the shape the app reads, whichever agent wrote it.
    nonisolated static func hookEvent(_ event: [String: Any]) -> [String: Any] {
        all.reduce(event) { $1.hookEvent($0) }
    }

    /// Nil for an agent this version doesn't have.
    static func provider(_ id: AgentID) -> (any AgentProvider)? {
        all.first { $0.id == id }
    }
}

/// The shell commands Workbench's hooks are made of. Every agent that
/// supports hooks runs them the same way (a command, with the event's
/// JSON on its input), so a provider only decides which of its events
/// run which of these.
nonisolated enum AgentHookCommands {
    static func command(_ script: String) -> [String: Any] { ["type": "command", "command": script] }

    /// Records the tab's state. Written via a temp file and a rename so
    /// Workbench never reads a half-written file. The temp file is named
    /// for the hook's process (`$$`): an agent that runs tools in parallel
    /// fires these hooks at the same moment, and with one shared temp name
    /// one hook's rename takes the file out from under another's.
    static func writeState(_ state: AgentState) -> [String: Any] {
        command(#"if [ -n "$BENCH_STATE_FILE" ]; then printf '\#(state.rawValue)' > "$BENCH_STATE_FILE.$$.tmp" && mv -f "$BENCH_STATE_FILE.$$.tmp" "$BENCH_STATE_FILE"; fi"#)
    }

    /// Back to working once a tool finishes, unless the tab is waiting on
    /// permission for a different command. An agent that runs several
    /// commands at once finishes the ones that need no permission while
    /// one is still asking, and that one has to stay on screen. The
    /// command being asked about is in the saved permission event; a
    /// finished tool whose event has the same command is the one allowed.
    static var workingAfterTool: [String: Any] { command(#"if [ -n "$BENCH_STATE_FILE" ]; then e=$(cat); q="$BENCH_STATE_FILE.question.json"; if [ "$(cat "$BENCH_STATE_FILE" 2>/dev/null)" = waiting ] && [ -f "$q" ]; then c=$(sed -nE 's/.*"tool_input":\{"command":("([^"\\]|\\.)*").*/\1/p' "$q" | head -n 1); case "$e" in *"\"command\":$c"*) ;; *) exit 0 ;; esac; fi; printf 'working' > "$BENCH_STATE_FILE.$$.tmp" && mv -f "$BENCH_STATE_FILE.$$.tmp" "$BENCH_STATE_FILE"; fi"#) }

    /// Saves the event's JSON as `<tab id>.<event>.json`, via a temp file
    /// and a rename like `writeState`, named for the process the same way.
    static func saveEvent(_ event: String) -> [String: Any] {
        command(#"if [ -n "$BENCH_STATE_FILE" ]; then cat > "$BENCH_STATE_FILE.\#(event).$$.tmp" && mv -f "$BENCH_STATE_FILE.\#(event).$$.tmp" "$BENCH_STATE_FILE.\#(event).json"; fi"#)
    }

    /// Records the session that just started as the tab's own.
    static var recordSession: [String: Any] { command(#"if [ -n "$BENCH_SESSION_FILE" ]; then cat > "$BENCH_SESSION_FILE"; fi"#) }
    /// Forgets the tab's session, once you've ended it yourself.
    static var forgetSession: [String: Any] { command(#"if [ -n "$BENCH_SESSION_FILE" ]; then rm -f "$BENCH_SESSION_FILE"; fi"#) }
    /// Clears the tab's state when the agent exits.
    static var clearState: [String: Any] { command(#"if [ -n "$BENCH_STATE_FILE" ]; then rm -f "$BENCH_STATE_FILE"; fi"#) }

    /// What the agent is told when macOS has stopped a tool from reading
    /// another app's data. It's inside single quotes in a shell command
    /// and inside a JSON string, so it has no quotes or backslashes.
    static let diskAccessAdvice = "Note from Workbench: macOS most likely blocked this because Workbench does not have Full Disk Access, so the tools in its tabs cannot read data that belongs to other apps. The 1Password CLI, for one, cannot find the 1Password app without it and acts as if no accounts are set up. Retrying will not help. If that fits what just happened, tell the user they can fix it in Workbench: open Settings, then Setup, then Full Disk Access, turn it on in System Settings, and quit and reopen Workbench."

    /// After a tool, for `event`: if its result looks like macOS refusing
    /// it another app's data (see `FullDiskAccess`), tells the agent why
    /// and how the user can fix it. What it prints reaches the agent as
    /// context beside the tool's result.
    ///
    /// Two things give it away: "Operation not permitted" on a path in
    /// another app's container, or 1Password's `op` saying there are no
    /// accounts, which is all it says when it can't read the app's
    /// settings. It speaks up only if the tab really can't open a file
    /// that Full Disk Access guards (the hook runs with the tab's own
    /// access), and at most once an hour per tab.
    static func diskAccessHint(after event: String) -> [String: Any] {
        command(#"if [ -n "$BENCH_STATE_FILE" ]; then input=$(cat); hit=; case "$input" in *'peration not permitted'*) case "$input" in *'/Library/Group Containers/'*|*'/Library/Containers/'*) hit=1 ;; esac ;; esac; case "$input" in *'o accounts configured'*|*'no account found for filter'*) hit=1 ;; esac; m="$BENCH_STATE_FILE.diskaccess"; if [ -n "$hit" ] && [ -z "$(find "$m" -mmin -60 2>/dev/null)" ] && ! head -c 1 "${BENCH_DISK_ACCESS_PROBE:-$HOME/Library/Application Support/com.apple.TCC/TCC.db}" >/dev/null 2>&1; then : > "$m"; printf '%s' '{"hookSpecificOutput":{"hookEventName":"\#(event)","additionalContext":"\#(diskAccessAdvice)"}}'; fi; fi"#)
    }

    /// Tells the agent, once, that `bench` has changed since its session
    /// started. What it prints is added to the prompt being sent. The
    /// file is found from the state file's folder so it also works in a
    /// session started before this hook existed, if the agent picks the
    /// hook up there.
    static var commandsChanged: [String: Any] { command(#"if [ -n "$BENCH_STATE_FILE" ]; then f="$(dirname "$(dirname "$BENCH_STATE_FILE")")/bench-commands"; m="$BENCH_STATE_FILE.commands"; now=$(head -n 1 "$f" 2>/dev/null); if [ -n "$now" ] && [ "$now" != "${BENCH_COMMANDS:-}" ] && [ "$now" != "$(cat "$m" 2>/dev/null)" ]; then printf '%s' "$now" > "$m"; tail -n +2 "$f"; fi; fi"#) }
}

/// Single quotes keep the shell from touching anything inside.
nonisolated func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// A string as TOML writes one: in double quotes, with what would end it
/// or break the line escaped.
nonisolated func tomlQuote(_ s: String) -> String {
    var out = "\""
    for scalar in s.unicodeScalars {
        switch scalar {
        case "\\": out += "\\\\"
        case "\"": out += "\\\""
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 || scalar.value == 0x7F {
                out += String(format: "\\u%04X", scalar.value)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out + "\""
}

/// Whether an agent's program is on this Mac. Asked on every menu and
/// list, so the answer is kept for a little while.
nonisolated enum AgentPrograms {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: (found: Bool, at: Date)] = [:]

    /// Looks again next time, after something was installed.
    static func forget() {
        lock.lock()
        known = [:]
        lock.unlock()
    }

    static func isInstalled(_ program: String) -> Bool {
        lock.lock()
        if let hit = known[program], Date().timeIntervalSince(hit.at) < 30 { lock.unlock(); return hit.found }
        lock.unlock()
        let found = Tools.path(program) != nil
        lock.lock()
        known[program] = (found, Date())
        lock.unlock()
        return found
    }
}
