import BenchKit
import Foundation
import Testing
@testable import Bench

/// Antigravity as an agent: offered where it's installed, unless switched
/// off by hand, and what a tab types to start it.
@MainActor
struct AntigravityProviderTests {
    /// The tab the goldens are written for: its own, since picking a
    /// conversation back up records it, and other suites launch tabs at
    /// the same time.
    private static let goldenTab = UUID(uuidString: "11111111-2222-3333-4444-666666666666")!

    private func launch(prompt: String? = nil, resuming: String? = nil, tab: UUID = goldenTab) -> String {
        let saved = UserDefaults.standard.string(forKey: Agents.antigravity.commandKey)
        UserDefaults.standard.removeObject(forKey: Agents.antigravity.commandKey)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: Agents.antigravity.commandKey) } }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-launch-\(UUID().uuidString)")
        let started = AgentSessions.launch(tabID: tab, folder: folder.path, prompt: prompt, resuming: resuming, provider: Agents.antigravity)
        if tab == Self.goldenTab { AgentSessions.forget(tabID: tab) }
        func plain(_ text: String) -> String { text.replacingOccurrences(of: BenchPaths.support.path, with: "<support>") }
        var input = plain(started.input)
        // Added only when agy isn't installed.
        if let range = input.range(of: " || printf ") { input = String(input[..<range.lowerBound]) + "\n" }
        var environment = started.environment
        // Host machine's own title command varies by user settings.
        environment["BENCH_USER_TITLE_COMMAND"] = nil
        environment["BENCH_NOTE"] = environment["BENCH_NOTE"] == BenchCommand.note(localArtifacts: true) ? "<the bench note>" : "?"
        environment["BENCH_COMMANDS"] = environment["BENCH_COMMANDS"] == BenchCommand.version ? "<the commands version>" : "?"
        environment["BENCH_ANTIGRAVITY_START"] = environment["BENCH_ANTIGRAVITY_START"] == AntigravityPlugin.startOutput(note: BenchCommand.note(localArtifacts: true))
            ? "<the bench note, as a system message>" : "?"
        let lines = environment.keys.sorted().map { "\($0)=\(plain(environment[$0]!))" }
        return "types: \(input)" + lines.joined(separator: "\n") + "\n"
    }

    @Test func theCommandAnAntigravityTabTypes() throws {
        let text = """
            # A new tab
            \(launch())
            # A new tab with a prompt
            \(launch(prompt: "Fix the login crash"))
            # Picking a past conversation back up
            \(launch(resuming: "b04a8cd4-393b-4467-b5af-76ed40153a11"))
            """
        try Golden.check(text, "antigravity/launch.txt")
    }

    /// In beta: offered on a Mac that has `agy`, with a switch in
    /// Settings, like Codex.
    @Test func itsOfferedWhereItsInstalled() {
        let defaults = UserDefaults(suiteName: "antigravity-switch-\(UUID().uuidString)")!
        #expect(Agents.isOffered(.antigravity, defaults: defaults, installed: { _ in true }))
        #expect(!Agents.isOffered(.antigravity, defaults: defaults, installed: { $0 != "agy" }))
        #expect(Agents.optional.contains { $0.id == .antigravity })
        #expect(AgentSetup.all.map(\.id) == [.claude, .codex, .antigravity])
        #expect(AgentSetup.antigravity.isBeta)
        // Claude stays the agent for new tabs until you choose another.
        #expect(Agents.standardID(defaults: defaults, installed: { _ in true }) == .claude)
        // A Mac with only agy starts it.
        #expect(Agents.standardID(defaults: defaults, installed: { $0 == "agy" }) == .antigravity)
        defaults.set("antigravity", forKey: Agents.defaultAgentKey)
        #expect(Agents.standardID(defaults: defaults, installed: { _ in true }) == .antigravity)
        // Switched off by hand.
        defaults.set(false, forKey: Agents.switchKey(for: .antigravity))
        #expect(!Agents.isOffered(.antigravity, defaults: defaults, installed: { _ in true }))
        #expect(Agents.standardID(defaults: defaults, installed: { _ in true }) == .claude)
        // A saved tab has its provider either way.
        #expect(Agents.provider(.antigravity)?.program == "agy")
        #expect(!Agents.isHidden(.antigravity))
    }

    /// `agy` won't list its models until someone is signed in.
    @Test func whetherYoureSignedInComesFromItsModelList() {
        #expect(AntigravityBackground.status(from: "Fetching available models...\nError: Please sign in to view available models. Launch the CLI without arguments to sign in.")?.loggedIn == false)
        #expect(AntigravityBackground.status(from: "Fetching available models...\ngemini-4-neon-high\tGemini 4 Neon (High)")?.loggedIn == true)
        #expect(AntigravityBackground.status(from: "Error: network unreachable") == nil)
    }

    @Test func eachModelIsListedOnceWithEffortOnItsOwn() {
        let output = """
            Fetching available models...
            gemini-4-neon-high\tGemini 4 Neon (High)
            gemini-4-neon-xhigh\tGemini 4 Neon (XHigh)
            gemini-4-neon-low\tGemini 4 Neon (Low)
            gemini-4-carbon-medium\tGemini 4 Carbon (Medium)
            gemini-pro-orchestrator-neon\tOrchestrator (Neon)
            gemini-pro-orchestrator\tOrchestrator (Carbon)
            claude-opus-5-5-low\tClaude Opus 5.5 (Low)
            """
        let listed = AntigravityModelList.parse(output)
        #expect(listed.models.map(\.alias) == ["gemini-4-neon", "gemini-4-carbon", "gemini-pro-orchestrator-neon", "gemini-pro-orchestrator", "claude-opus-5-5"])
        #expect(listed.models.map(\.name) == ["Gemini 4 Neon", "Gemini 4 Carbon", "Orchestrator (Neon)", "Orchestrator (Carbon)", "Claude Opus 5.5"])
        #expect(listed.efforts == [.low, .medium, .high, .xhigh])
        #expect(AntigravityModelList.parse("error: not signed in") == AntigravityModelList.Listed())
    }

    /// `agy` runs no session-start hook when it picks a conversation
    /// back up, so the launch writes what that hook would have.
    @Test func pickingAConversationBackUpRecordsItForTheTab() throws {
        let tab = UUID()
        defer { AgentSessions.forget(tabID: tab) }
        _ = launch(resuming: "b04a8cd4-393b-4467-b5af-76ed40153a11", tab: tab)
        #expect(AgentSessions.isRunning(tabID: tab))
        #expect(AgentSessions.transcriptPath(tabID: tab) == AntigravityTranscripts.file(ofConversation: "b04a8cd4-393b-4467-b5af-76ed40153a11").path)
        #expect(AgentSessions.openSessions()["b04a8cd4-393b-4467-b5af-76ed40153a11"] == tab)
        // A new tab records nothing until agy's own hook does.
        AgentSessions.forget(tabID: tab)
        _ = launch(tab: tab)
        #expect(!AgentSessions.isRunning(tabID: tab))
    }

    @Test func itsConversationsAreItsOwnFiles() {
        let file = AntigravityTranscripts.file(ofConversation: "b04a")
        #expect(Agents.transcripts(for: file.path).agent == .antigravity)
        #expect(AntigravityTranscripts.conversationID(of: file) == "b04a")
        #expect(Agents.antigravity.transcripts.sessionID(of: file.path) == "b04a")
        #expect(Agents.backgroundAgent != .antigravity)
    }

    @Test func catalogExposesSupportedCommandsAndFeatures() {
        let catalog = AntigravityCatalog.catalog
        #expect(catalog.quickCommands == [.compact, .clear])
        #expect(catalog.has(.questionCards))
        #expect(catalog.has(.permissionModes))
        #expect(catalog.has(.subagents))
        #expect(catalog.has(.pictures))
        #expect(!catalog.has(.sideQuestions))
    }

    @Test func parsesSpaceAlignedModelsAndFormatsModelNames() {
        let terminalOutput = "\r⠋ Fetching available models...\rgemini-4-neon-high             Gemini 4 Neon (High)\nclaude-opus-5-5-medium         Claude Opus 5.5 (Medium)\n"
        let listed = AntigravityModelList.parse(terminalOutput)
        #expect(listed.models.map(\.alias) == ["gemini-4-neon", "claude-opus-5-5"])
        #expect(listed.models.map(\.name) == ["Gemini 4 Neon", "Claude Opus 5.5"])
        #expect(listed.efforts == [.medium, .high])

        let provider = Agents.antigravity
        #expect(provider.displayModel(for: "gemini-4-neon-high") == ("Gemini 4 Neon", "high"))
        #expect(provider.displayModel(for: "claude-opus-5-5-medium") == ("Claude Opus 5.5", "medium"))
        #expect(provider.displayModel(for: "gemini-pro-orchestrator-neon") == ("Orchestrator (Neon)", nil))
        #expect(provider.displayModel(for: "Gemini 4 Neon (High)") == ("Gemini 4 Neon", "high"))
    }

    @Test func titleCommandTracksConversationModelAndAccount() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-title-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = folder.appendingPathComponent("tab")
        let session = folder.appendingPathComponent("tab.json")
        let account = folder.appendingPathComponent("account.txt")
        let env = [
            "HOME": folder.path,
            "BENCH_STATE_FILE": state.path,
            "BENCH_SESSION_FILE": session.path,
            "BENCH_ANTIGRAVITY_ACCOUNT_FILE": account.path,
        ]
        func run(_ payload: String, extra: [String: String] = [:]) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", AntigravityProvider.titleCommand]
            process.environment = env.merging(extra) { _, new in new }
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            stdin.fileHandleForWriting.write(Data(payload.utf8))
            try stdin.fileHandleForWriting.close()
            let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return output
        }

        let first = #"{"conversation_id":"11111111-2222-3333-4444-555555555555","conversation_title":"Fix Sidebar Layout","model":{"id":"Gemini 4 Neon (High)","display_name":"Gemini 4 Neon (High)","effort":"high"},"plan_tier":"Google AI Pro","email":"me@example.com"}"#
        #expect(try run(first) == "✳ Fix Sidebar Layout")
        let sessionObj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        #expect(Agents.hookEvent(sessionObj)["session_id"] as? String == "11111111-2222-3333-4444-555555555555")
        let modelObj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: state.path + ".model.json"))) as? [String: Any])
        #expect(modelObj["to_model"] as? String == "Gemini 4 Neon (High)")
        #expect(modelObj["effort"] as? String == "high")
        #expect(AntigravityAccountInfo.current(at: account) == "Google AI Pro · me@example.com")

        // After /clear, a new conversation id updates the session file immediately.
        let cleared = #"{"conversation_id":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee","model":{"id":"Claude Opus 5.5 (Medium)","display_name":"Claude Opus 5.5 (Medium)","effort":"medium"}}"#
        #expect(try run(cleared) == "✳ Antigravity")
        let newSession = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        #expect(Agents.hookEvent(newSession)["session_id"] as? String == "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        let newModel = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: state.path + ".model.json"))) as? [String: Any])
        #expect(newModel["to_model"] as? String == "Claude Opus 5.5 (Medium)")
        #expect(newModel["effort"] as? String == "medium")

        // A user's own title command is preserved when configured.
        #expect(try run(first, extra: ["BENCH_USER_TITLE_COMMAND": "printf 'Custom Title'"]) == "Custom Title")
    }

    @Test func slashCommandsIncludeBuiltInsAndProjectSkills() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("agy-skills-\(UUID().uuidString)")
        let skillDir = project.appendingPathComponent(".agents/skills/deploy-check")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        try Data("---\nname: deploy-check\ndescription: Verify deploy readiness\n---\nBody\n".utf8)
            .write(to: skillDir.appendingPathComponent("SKILL.md"))

        let commands = AntigravitySlashCommands.find(projectPath: project.path, home: project)
        #expect(commands.contains { $0.name == "plan" && $0.source == .builtIn })
        #expect(commands.contains { $0.name == "compact" && $0.source == .builtIn })
        #expect(commands.contains { $0.name == "deploy-check" && $0.source == .project && $0.description == "Verify deploy readiness" })
    }
}
