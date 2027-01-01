import Foundation
import Testing
@testable import BenchKit

/// Claude Code's panels, from screens of a real session (v2.1.358), and
/// getting a session out of one for a device that can't see it.
@MainActor @Suite struct TerminalPanelsTests {
    private static let wide = String(repeating: "▔", count: 80), rule = String(repeating: "─", count: 80)
    private static let box = "\(rule)\n❯ \n\(rule)\n  ⏵⏵ bypass permissions on"
    private static let settings = "❯ hello\n\(wide)\n\n  Settings  Status   Config   Usage   Stats\n\n  Current week  4% used\n  esc to close"
    private static let permission = "\(rule)\n Bash command\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n esc to cancel"
    private let driver = ClaudeTerminalDriver()

    @Test func aPanelIsNamedByTheLineUnderItsRule() {
        #expect(driver.openPanel(in: Self.settings) == "Settings")
        #expect(driver.openPanel(in: "\(Self.wide)\n  Memory\n  ❯ Auto-memory  on") == "Memory")
    }

    @Test func theMessageBoxAndQuestionsAreNotPanels() {
        #expect(driver.openPanel(in: Self.box) == nil)
        #expect(driver.openPanel(in: Self.permission) == nil)
        #expect(driver.openPanel(in: nil) == nil)
        // A rule printed earlier, with the box back under it.
        #expect(driver.openPanel(in: Self.settings + "\n" + Self.box) == nil)
        // A session with a name has it in the box's rule.
        #expect(driver.openPanel(in: Self.settings + "\n\(Self.rule) fix-login ──\n❯ \n\(Self.rule)") == nil)
    }

    /// A terminal that shows `screens` in turn, moving on at each Escape.
    @MainActor private final class Terminal {
        var screens: [String], pressed: [AgentKey] = [], isAsking = false
        init(_ screens: String...) { self.screens = screens }
        func panels() -> TerminalPanels {
            TerminalPanels(driver: ClaudeTerminalDriver(), screen: { self.screens[0] }, isAsking: { self.isAsking }) {
                self.pressed.append($0)
                if self.screens.count > 1 { self.screens.removeFirst() }
            }
        }
    }

    @Test func aPanelInTheWayIsClosedWithAsManyEscapesAsItTakes() async {
        let terminal = Terminal(Self.settings, Self.settings, Self.box)
        #expect(await terminal.panels().makeWay(agent: "Claude") == nil)
        #expect(terminal.pressed == [.escape, .escape])
    }

    @Test func nothingIsPressedWithNoPanelOpenOrAQuestionUp() async {
        let idle = Terminal(Self.box)
        #expect(await idle.panels().makeWay(agent: "Claude") == nil)
        let asking = Terminal(Self.settings)
        asking.isAsking = true
        #expect(await asking.panels().problem(after: "usage", looks: 3) == nil)
        #expect(idle.pressed.isEmpty && asking.pressed.isEmpty)
    }

    @Test func aPanelThatWontCloseIsNamed() async {
        let problem = await Terminal(Self.settings).panels().makeWay(agent: "Claude")
        #expect(problem?.contains("Settings") == true)
    }

    @Test func aCommandThatOpensAPanelIsClosedAndExplained() async {
        let terminal = Terminal(Self.settings, Self.box)
        let problem = await terminal.panels().problem(after: "mcp")
        #expect(problem?.hasPrefix("/mcp opens a panel") == true)
        #expect(terminal.pressed == [.escape])
        #expect(await Terminal(Self.box).panels().problem(after: "context", looks: 3) == nil)
    }

    @Test func aPathIsNotACommand() {
        #expect(SlashCommand.name(inMessage: " /usage \n") == "usage")
        #expect(SlashCommand.name(inMessage: "/config theme=dark") == "config")
        #expect(SlashCommand.name(inMessage: "/Users/me/file.txt is broken") == nil)
        #expect(SlashCommand.name(inMessage: "/") == nil)
        #expect(SlashCommand.name(inMessage: "run /usage") == nil)
    }

    @Test func aCommandClaudeCodeDoesntHaveSaysSo() {
        let line = Data(#"{"type":"system","subtype":"informational","uuid":"u","content":"Unknown command: /logout-x. Did you mean /logout?"}"#.utf8)
        let read = TranscriptParser.messages(in: line, options: .init(keepsCommands: true))
        #expect(read.first?.command?.name == "logout-x")
        #expect(TranscriptTurn.group(read).count == 1)
        #expect(TranscriptParser.messages(in: line).isEmpty)
    }

    @Test func aRemoteChatOffersOnlyWhatItCanDo() {
        let offered = SlashCommand.builtIn.map { $0.inChat { $0 == .usage || $0 == .prints } }.filter { !$0.opensInTerminal }.map(\.name)
        #expect(offered.contains("usage") && offered.contains("context"))
        #expect(!offered.contains("status") && !offered.contains("mcp"))
    }
}
