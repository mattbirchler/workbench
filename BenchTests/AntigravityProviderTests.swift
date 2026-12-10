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
        environment["BENCH_NOTE"] = environment["BENCH_NOTE"] == BenchCommand.note ? "<the bench note>" : "?"
        environment["BENCH_COMMANDS"] = environment["BENCH_COMMANDS"] == BenchCommand.version ? "<the commands version>" : "?"
        environment["BENCH_ANTIGRAVITY_START"] = environment["BENCH_ANTIGRAVITY_START"] == AntigravityPlugin.startOutput(note: BenchCommand.note)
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
        #expect(Agents.backgroundAgent != .antigravity)
    }
}
