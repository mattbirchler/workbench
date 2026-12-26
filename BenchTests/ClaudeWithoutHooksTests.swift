import BenchKit
import Foundation
import Testing
@testable import Bench

/// Claude restarted by hand in a tab has none of Bench's hooks. The chat
/// can still follow its transcript, so it should still be able to reply.
struct ClaudeWithoutHooksTests {
    private let rule = String(repeating: "─", count: 40)

    private func screen(_ box: String) -> String {
        "Some output\n\(rule)\n\(box)\n\(rule)\n  ? for shortcuts"
    }

    @Test func findsClaudeInFrontOfItsTab() throws {
        let tab = UUID()
        let snapshot = TerminalSnapshot.parse("""
            100 ttys001 Ss   login -flp me /bin/zsh # bench-tab=\(tab.uuidString)
            101 ttys001 S    -zsh
            102 ttys001 S+   claude --continue
            """)
        #expect(snapshot.tabsWithClaudeInFront == [tab])
    }

    @Test func ignoresClaudeInTheBackgroundOrOneShot() {
        let tab = UUID()
        let snapshot = TerminalSnapshot.parse("""
            100 ttys001 Ss   login -flp me /bin/zsh # bench-tab=\(tab.uuidString)
            101 ttys001 S    claude
            102 ttys001 S+   claude -p hello
            """)
        #expect(snapshot.tabsWithClaudeInFront.isEmpty)
    }

    @Test func findsAProgramRunningInATabInFrontOrNot() {
        let tab = UUID(), other = UUID()
        let snapshot = TerminalSnapshot.parse("""
            100 ttys001 Ss   login -flp me /bin/zsh # bench-tab=\(tab.uuidString)
            101 ttys001 S    -zsh
            102 ttys001 T    /Users/me/.local/bin/agy --model gemini-4-neon
            200 ttys002 Ss   login -flp me /bin/zsh # bench-tab=\(other.uuidString)
            201 ttys002 S+   vim agy
            300 ttys009 S+   agy
            """)
        #expect(snapshot.tabs(running: "agy") == [tab])
        #expect(snapshot.tabs(running: "codex").isEmpty)
    }

    @Test func detectsBypassPermissionsFromRunningProcesses() {
        let bypassing = UUID(), normal = UUID(), oneShot = UUID(), promptWithFlag = UUID(), claudeBypass = UUID()
        let snapshot = TerminalSnapshot.parse("""
            100 ttys001 Ss   login -flp me /bin/zsh # bench-tab=\(bypassing.uuidString)
            101 ttys001 S+   /Users/me/.local/bin/agy --dangerously-skip-permissions
            200 ttys002 Ss   login -flp me /bin/zsh # bench-tab=\(normal.uuidString)
            201 ttys002 S+   agy --model gemini-4-neon
            300 ttys003 Ss   login -flp me /bin/zsh # bench-tab=\(oneShot.uuidString)
            301 ttys003 S+   agy -p hi --dangerously-skip-permissions
            400 ttys004 Ss   login -flp me /bin/zsh # bench-tab=\(promptWithFlag.uuidString)
            401 ttys004 S+   agy -i why does --dangerously-skip-permissions not show
            500 ttys005 Ss   login -flp me /bin/zsh # bench-tab=\(claudeBypass.uuidString)
            501 ttys005 S+   claude --dangerously-skip-permissions
            """)
        let states = RemoteSessionScanner.bypassStates(in: snapshot) { pid in
            pid == 401 ? ["agy", "-i", "why does --dangerously-skip-permissions not show"] : nil
        }
        #expect(states[bypassing] == true)
        #expect(states[normal] == false)
        #expect(states[oneShot] == nil)
        #expect(states[promptWithFlag] == false)
        #expect(states[claudeBypass] == false)
    }

    @Test func recognizesClaudeRunByNode() {
        #expect(TerminalSnapshot.isInteractiveClaude(["node", "/usr/local/bin/claude", "--continue"]))
        #expect(!TerminalSnapshot.isInteractiveClaude(["node", "/usr/local/bin/server"]))
    }

    @Test func canTypeAtTheMessageBox() {
        #expect(TerminalManager.canTypeWithoutHooks(claudeInFront: true, screen: screen("❯ "), driver: ClaudeTerminalDriver()))
    }

    @Test func wontTypeIntoAChoiceOrWithoutClaude() {
        #expect(!TerminalManager.canTypeWithoutHooks(claudeInFront: true, screen: screen("❯ 1. Yes\n  2. No"), driver: ClaudeTerminalDriver()))
        #expect(!TerminalManager.canTypeWithoutHooks(claudeInFront: true, screen: "Do you want to proceed?", driver: ClaudeTerminalDriver()))
        #expect(!TerminalManager.canTypeWithoutHooks(claudeInFront: false, screen: screen("❯ "), driver: ClaudeTerminalDriver()))
    }
}
