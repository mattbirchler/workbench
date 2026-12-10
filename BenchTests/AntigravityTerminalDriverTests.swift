import BenchKit
import Foundation
import Testing
@testable import Bench

/// How Antigravity's screens are read. The screens are real ones,
/// captured from `agy` 1.5.27 in a terminal 110 columns wide
/// (`Screens/antigravity`), with the account and paths replaced.
@MainActor
struct AntigravityTerminalDriverTests {
    private let driver = AntigravityTerminalDriver()
    nonisolated private static let all = [
        "trust", "trust-second", "trust-declined", "starting", "composer-empty", "composer-typed", "composer-cleared",
        "composer-manual", "composer-auto", "composer-plan", "shortcuts", "thinking", "approval", "approval-edit",
        "working", "working-typed", "working-queued", "done", "denied", "interrupted", "quit",
    ]

    private func screen(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Screens/antigravity")
        return try String(contentsOf: folder.appendingPathComponent("\(name).txt"), encoding: .utf8)
    }

    // MARK: Whether it's there at all

    @Test(arguments: all)
    func itsOnScreenUntilTheShellIsBack(name: String) throws {
        let left = ["trust-declined", "quit"].contains(name)
        #expect(driver.isOnScreen(try screen(name)) == !left)
    }

    @Test func aShellIsntAntigravity() {
        #expect(!driver.isOnScreen("me@mac App % ls\nREADME.md  hello.py\nme@mac App %"))
        // A right-hand prompt alone isn't its footer.
        #expect(!driver.isOnScreen("me@mac App % ls\n                                   main · 14:02"))
        #expect(!driver.isOnScreen(""))
        #expect(!driver.isOnScreen(nil))
        #expect(driver.needsWatching)
        #expect(!driver.marksWorkInTitle)
    }

    // MARK: The message box

    @Test func anEmptyMessageBoxReadsAsEmptyNotAsItsTip() throws {
        for name in ["composer-empty", "composer-cleared", "composer-manual", "composer-auto", "composer-plan", "done", "denied", "interrupted"] {
            #expect(driver.messageBox(in: try screen(name)) == "", "\(name)")
            #expect(driver.showsMessageBox(in: try screen(name)), "\(name)")
        }
        #expect(driver.isHint("Accept-edits mode: file edits auto-approved (shift+tab to cycle)"))
        #expect(!driver.isHint("hello there"))
    }

    @Test func readsWhatsTypedInTheMessageBox() throws {
        #expect(driver.messageBox(in: try screen("composer-typed")) == "hello there")
        #expect(driver.messageBox(in: try screen("working-typed")) == "and then say hi")
    }

    @Test func theMessageBoxIsStillThereWhileItWorks() throws {
        // Your earlier messages start with the same mark; the box is the last.
        #expect(driver.messageBox(in: try screen("thinking")) == "")
        #expect(driver.messageBox(in: try screen("working")) == "")
        #expect(driver.messageBox(in: try screen("working-queued")) == "")
    }

    @Test func noMessageBoxWhileItAsksOrAfterItQuits() throws {
        for name in ["approval", "approval-edit", "trust", "shortcuts", "quit", "trust-declined"] {
            #expect(!driver.showsMessageBox(in: try screen(name)), "\(name)")
            #expect(driver.messageBox(in: try screen(name)) == nil, "\(name)")
        }
        #expect(!driver.showsMessageBox(in: nil))
    }

    // MARK: Modes

    @Test func readsTheModeFromTheFooter() throws {
        #expect(driver.permissionMode(in: try screen("composer-empty")) == .acceptEdits)
        #expect(driver.permissionMode(in: try screen("composer-auto")) == .auto)
        #expect(driver.permissionMode(in: try screen("composer-plan")) == .plan)
        // Asking first shows no mode, only the model.
        #expect(driver.permissionMode(in: try screen("composer-manual")) == .manual)
        #expect(driver.permissionMode(in: try screen("working")) == .acceptEdits)
        #expect(driver.permissionMode(in: try screen("quit")) == nil)
        #expect(driver.nextModeKey == .backTab)
    }

    @Test func detectsBypassFromLaunchArgumentsAndKeepsPlanMode() throws {
        #expect(driver.bypassesPermissions(arguments: ClaudeCommandCheck.words(of: "agy --dangerously-skip-permissions")))
        #expect(driver.bypassesPermissions(arguments: ["/Users/me/.local/bin/agy", "--model", "gemini-4-neon", "--dangerously-skip-permissions"]))
        #expect(driver.bypassesPermissions(arguments: ["agy", "-dangerously-skip-permissions"]))
        #expect(driver.bypassesPermissions(arguments: ["agy", "--dangerously-skip-permissions=true"]))
        #expect(!driver.bypassesPermissions(arguments: ["agy", "--dangerously-skip-permissions=false"]))
        #expect(!driver.bypassesPermissions(arguments: ["agy", "--model", "gemini-4-neon"]))
        #expect(!driver.bypassesPermissions(arguments: ["agy", "-i", "--dangerously-skip-permissions"]))
        #expect(!driver.bypassesPermissions(arguments: ["agy", "--", "--dangerously-skip-permissions"]))

        #expect(driver.effectivePermissionMode(screenMode: .acceptEdits, bypassing: true) == .bypass)
        #expect(driver.effectivePermissionMode(screenMode: .auto, bypassing: true) == .bypass)
        #expect(driver.effectivePermissionMode(screenMode: .manual, bypassing: true) == .bypass)
        #expect(driver.effectivePermissionMode(screenMode: .plan, bypassing: true) == .plan)
        #expect(driver.effectivePermissionMode(screenMode: .acceptEdits, bypassing: false) == .acceptEdits)
    }

    // MARK: Questions

    @Test func readsACommandsApprovalAndItsKeys() throws {
        let approval = try #require(driver.approval(in: try screen("approval")))
        #expect(approval.question == "Run this command?")
        #expect(approval.allow == .digit(1))
        // "4. No, cancel", after two kinds of "Yes, and always".
        #expect(approval.deny == .digit(4))
    }

    @Test func readsAFileEditsApprovalWhichEscapeCantDeny() throws {
        let approval = try #require(driver.approval(in: try screen("approval-edit")))
        #expect(approval.question == "Accept this file edit?")
        #expect(approval.allow == .digit(1))
        #expect(approval.deny == .digit(2))
    }

    @Test(arguments: all)
    func nothingElseReadsAsAnApproval(name: String) throws {
        guard !name.hasPrefix("approval") else { return }
        #expect(driver.approval(in: try screen(name)) == nil)
    }

    @Test func readsTheFolderTrustPrompt() throws {
        let prompt = try #require(driver.startupPrompt(in: try screen("trust")))
        #expect(prompt.question.question == "Do you trust the files in /Users/me/untrusted-app?")
        #expect(prompt.question.options.map(\.label) == ["Trust this folder", "Exit"])
        #expect(prompt.blocker == "is asking whether to trust this folder")
        // The cursor starts on "Yes, I trust this folder".
        #expect(prompt.answers[0].moves.isEmpty)
        #expect(prompt.answers[1].moves == [.downArrow])
        #expect(!StartupPrompt.cursorIsOn("No, exit", in: try screen("trust")))
        #expect(StartupPrompt.cursorIsOn("No, exit", in: try screen("trust-second")))
    }

    @Test(arguments: all)
    func noStartupPromptOnceItsAnsweredOrUp(name: String) throws {
        guard !["trust", "trust-second"].contains(name) else { return }
        #expect(driver.startupPrompt(in: try screen(name)) == nil)
    }

    @Test func noUserFacingTextHasAnEmDash() throws {
        let prompt = try #require(driver.startupPrompt(in: try screen("trust")))
        let words = [prompt.question.question, prompt.blocker] + prompt.question.options.flatMap { [$0.label, $0.description ?? ""] }
        #expect(!words.contains { $0.contains("—") })
    }

    /// A turn you interrupt ends with no hook, so the app looks for
    /// `agy` sitting with nothing to do.
    @Test func idleIsTheMessageBoxWithNothingRunning() throws {
        for name in ["starting", "composer-empty", "composer-typed", "composer-cleared", "done", "denied", "interrupted"] {
            #expect(driver.isIdle(in: try screen(name)), "\(name)")
        }
        for name in ["thinking", "working", "working-typed", "working-queued", "approval", "approval-edit", "trust", "quit"] {
            #expect(!driver.isIdle(in: try screen(name)), "\(name)")
        }
        #expect(!driver.isIdle(in: nil))
    }
}
