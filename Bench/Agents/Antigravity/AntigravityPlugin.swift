import BenchKit
import Foundation

/// Workbench's plugin for the Antigravity CLI.
///
/// `agy` reads hooks from its own folders only (a project's
/// `.agents/hooks.json`, `~/.gemini/config/hooks.json`, or a plugin), and
/// `--settings` refuses them. So Workbench's hooks are a plugin named
/// `workbench`, installed with `agy plugin install` after you agree to it
/// in Settings, and removed with `agy plugin uninstall`.
///
/// The plugin is there for every `agy` session, in Workbench or not, so
/// each hook does nothing unless it's in a Workbench tab
/// (`$BENCH_STATE_FILE` is set). The note about `bench` is not a rules
/// file for the same reason: it's handed over by the session-start hook,
/// from the tab's environment.
///
/// What `agy` 1.5.27 does with a hook's output: nothing printed lets
/// things carry on. Before a tool, printing `{}` denies it, so these
/// print nothing there.
nonisolated enum AntigravityPlugin {
    static let name = "workbench"
    /// The variable a tab sets to what the session-start hook prints.
    static let startVariable = "BENCH_ANTIGRAVITY_START"

    private typealias Hook = AgentHookCommands

    /// Records the tab's session on the first model call of each turn as
    /// well as at the start: `agy` runs no session-start hook when it
    /// picks a conversation back up.
    private static let firstCallOfTurn = #"if [ -n "$BENCH_STATE_FILE" ]; then e=$(cat); printf 'working' > "$BENCH_STATE_FILE.$$.tmp" && mv -f "$BENCH_STATE_FILE.$$.tmp" "$BENCH_STATE_FILE"; case "$e" in *'"invocationNum":0,'*) printf '%s' "$e" > "$BENCH_STATE_FILE.prompt.$$.tmp" && mv -f "$BENCH_STATE_FILE.prompt.$$.tmp" "$BENCH_STATE_FILE.prompt.json"; if [ -n "$BENCH_SESSION_FILE" ]; then printf '%s' "$e" > "$BENCH_SESSION_FILE"; fi ;; esac; fi"#

    /// Hands `agy` the note about `bench`, as a message from the system.
    private static let handOverNote = #"if [ -n "$BENCH_STATE_FILE" ] && [ -n "$\#(startVariable)" ]; then printf '%s' "$\#(startVariable)"; fi"#

    /// Which of Workbench's commands run on which of `agy`'s events.
    /// It has no event for asking permission or for a session ending:
    /// waiting comes from its screen, and the tab closing ends a session.
    static let hooks: [(event: String, takesMatchers: Bool, commands: [String])] = [
        ("SessionStart", false, [script(Hook.recordSession), script(Hook.saveEvent("start")), handOverNote]),
        ("PreInvocation", false, [firstCallOfTurn]),
        ("PreToolUse", true, [script(Hook.saveEvent("tool"))]),
        ("PostToolUse", true, [script(Hook.workingAfterTool)]),
        ("Stop", false, [script(Hook.writeState(.done)), script(Hook.saveEvent("stop"))]),
    ]

    private static func script(_ hook: [String: Any]) -> String { hook["command"] as? String ?? "" }

    /// The plugin's `hooks.json`.
    static var hooksFile: String {
        var events: [String: Any] = [:]
        for (event, takesMatchers, commands) in hooks {
            let handlers = commands.map { ["type": "command", "command": $0] }
            events[event] = takesMatchers ? [["matcher": "*", "hooks": handlers]] : handlers
        }
        return json([name: events])
    }

    /// The plugin's `plugin.json`. `agy` shows the description in its
    /// list of plugins.
    static var manifest: String {
        json(["name": name, "displayName": "Workbench", "version": "1.0.0",
              "description": "Lets the Workbench Mac app follow Antigravity sessions that run in its tabs. Does nothing anywhere else.",
              "author": "Workbench", "homepage": "https://github.com/mattbirchler/workbench"])
    }

    private static func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// What the session-start hook prints: the note, as a system message.
    static func startOutput(note: String) -> String {
        let object: [String: Any] = ["injectSteps": [["systemMessage": ["systemMessage": note]]]]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// An `agy` hook event with Claude Code's names beside its own:
    /// `conversationId` as `session_id`, `toolCall` as `tool_name` and
    /// `tool_input`, and so on. A shell command is named and filled in
    /// the way Claude's is, so it reads the same in a tab's status.
    static func normalized(_ event: [String: Any]) -> [String: Any] {
        guard event["hookEventName"] is String, let id = event["conversationId"] as? String else { return event }
        var event = event
        event["session_id"] = id
        event["hook_event_name"] = event["hookEventName"]
        if let path = event["transcriptPath"] { event["transcript_path"] = path }
        if let model = event["modelName"] { event["model"] = model }
        if let prompt = event["lastUserInput"] { event["prompt"] = prompt }
        if let call = event["toolCall"] as? [String: Any], let tool = call["name"] as? String {
            var input = call["args"] as? [String: Any] ?? [:]
            if tool == "run_command" {
                if let command = input["CommandLine"] { input["command"] = command }
                if let summary = input["toolSummary"] { input["description"] = summary }
            }
            event["tool_name"] = tool == "run_command" ? ToolKind.shell.names[0] : tool
            event["tool_input"] = input
        }
        return event
    }
}

/// Installs and removes the plugin with `agy plugin`.
nonisolated struct AntigravityPluginInstaller: AgentHookInstaller {
    /// Where `agy` keeps installed plugins.
    var plugins = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/plugins")
    /// Where Workbench writes the plugin before handing it to `agy`.
    var staging = BenchPaths.support.appendingPathComponent("antigravity-plugin")

    var location: String { "~/.gemini/config/plugins/\(AntigravityPlugin.name)" }

    /// Installed when `agy`'s copy has the hooks this version writes.
    func state() -> AgentHookInstall {
        let folder = plugins.appendingPathComponent(AntigravityPlugin.name)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("plugin.json").path) else { return .notInstalled }
        let hooks = try? String(contentsOf: folder.appendingPathComponent("hooks.json"), encoding: .utf8)
        return hooks == AntigravityPlugin.hooksFile ? .installed : .outdated
    }

    /// Writes the plugin's two files to a folder named for it.
    func write() throws -> URL {
        let folder = staging.appendingPathComponent(AntigravityPlugin.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(AntigravityPlugin.manifest.utf8).write(to: folder.appendingPathComponent("plugin.json"), options: .atomic)
        try Data(AntigravityPlugin.hooksFile.utf8).write(to: folder.appendingPathComponent("hooks.json"), options: .atomic)
        return folder
    }

    func install() -> String? {
        guard let agy = Tools.path("agy") else { return "The Antigravity CLI isn't installed." }
        guard let folder = try? write() else { return "Workbench couldn't write the plugin's files." }
        _ = Tools.run(agy, ["plugin", "install", folder.path], timeout: 60, environment: Tools.environment, requireSuccess: false)
        return state() == .installed ? nil : "The Antigravity CLI didn't install the plugin. Try `agy plugin install` in a terminal to see why."
    }

    func uninstall() -> String? {
        guard state() != .notInstalled else { return nil }
        guard let agy = Tools.path("agy") else { return "The Antigravity CLI isn't installed." }
        _ = Tools.run(agy, ["plugin", "uninstall", AntigravityPlugin.name], timeout: 60, environment: Tools.environment, requireSuccess: false)
        return state() == .notInstalled ? nil : "The Antigravity CLI didn't remove the plugin. Try `agy plugin uninstall \(AntigravityPlugin.name)` in a terminal to see why."
    }
}
