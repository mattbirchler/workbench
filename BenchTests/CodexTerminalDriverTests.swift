import BenchKit
import Foundation
import Testing
@testable import Bench

/// How Codex's screens are read. The screens are real ones, captured from
/// Codex 0.172 in a terminal 110 columns wide (`Screens/codex`).
@MainActor
struct CodexTerminalDriverTests {
    private let driver = CodexTerminalDriver()

    private func screen(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Screens/codex")
        return try String(contentsOf: folder.appendingPathComponent("\(name).txt"), encoding: .utf8)
    }

    @Test func anEmptyMessageBoxReadsAsEmptyNotAsItsHint() throws {
        #expect(driver.messageBox(in: try screen("composer-empty")) == "")
        #expect(driver.showsMessageBox(in: try screen("composer-empty")))
        #expect(driver.isHint("Ask Codex to do anything"))
    }

    @Test func readsWhatsTypedInTheMessageBox() throws {
        #expect(driver.messageBox(in: try screen("composer-typed")) == "hello there")
    }

    @Test func theMessageBoxIsStillThereWhileCodexWorks() throws {
        // Your earlier messages start with the same mark; the box is the last.
        #expect(driver.messageBox(in: try screen("working-queued")) == "")
        #expect(driver.messageBox(in: try screen("interrupted")) == "")
    }

    @Test func noMessageBoxWhileItAsksOrAfterItQuits() throws {
        #expect(!driver.showsMessageBox(in: try screen("approval")))
        #expect(!driver.showsMessageBox(in: try screen("trust")))
        #expect(!driver.showsMessageBox(in: try screen("hooks-review")))
        let quit = """
            › Ask Codex to do anything
              GPT-6.2-Sol medium · ~/Apps/Recipes
            Token usage: total=9,157 input=9,061 (+ 35,840 cached) output=96
            To continue this session, run:
            codex resume 01a20e9e-7a2b-7452-b323-747be760c50d
            me@mac Recipes %
            """
        #expect(!driver.showsMessageBox(in: quit))
        #expect(!driver.showsMessageBox(in: nil))
    }

    @Test func readsTheFolderTrustPrompt() throws {
        let prompt = try #require(driver.startupPrompt(in: try screen("trust")))
        #expect(prompt.question.question == "Do you trust the files in ~/Apps/Bench/build/codex-fixtures/untrusted?"
            || prompt.question.question == "Do you trust the files in /Users/matt/Apps/Bench/build/codex-fixtures/untrusted?")
        #expect(prompt.question.options.map(\.label) == ["Trust and continue", "Go back"])
        // The cursor starts on "Trust and continue".
        #expect(prompt.answers[0].moves.isEmpty)
        #expect(prompt.answers[1].moves == [.downArrow])
        #expect(prompt.blocker == "is asking whether to trust this folder")
    }

    @Test func readsTheHookReviewPrompt() throws {
        let prompt = try #require(driver.startupPrompt(in: try screen("hooks-review")))
        #expect(prompt.question.options.map(\.label) == ["Trust all and continue", "Continue without trusting"])
        #expect(prompt.answers[0].moves == [.downArrow])
        #expect(prompt.answers[0].picked == "Trust all and continue")
        #expect(prompt.answers[1].moves == [.downArrow, .downArrow])
        #expect(!StartupPrompt.cursorIsOn("Trust all and continue", in: try screen("hooks-review")))
        #expect(StartupPrompt.cursorIsOn("Review hooks", in: try screen("hooks-review")))
    }

    @Test func readsTheUpdatePromptAndSelectsEachOptionDirectly() throws {
        let screen = """
            me@mac Bench % codex

              Update available · 0.172.0 →
              0.175.0
              Release notes: https://github.com/openai/codex/releases/latest

              1. Update now (runs `brew upgrade --cask
                 codex`)
              2. Skip
            › 3. Skip until next version

              enter continue ·
              esc skip
            """
        let prompt = try #require(driver.startupPrompt(in: screen))
        #expect(prompt.question.question == "Update Codex from 0.172.0 to 0.175.0?")
        #expect(prompt.question.options.map(\.label) == ["Update now", "Skip", "Skip until next version"])
        #expect(prompt.question.allowsOther == false)
        #expect(prompt.answers.allSatisfy { $0.moves.isEmpty })
        #expect(prompt.answers.map(\.confirm) == [.digit(1), .digit(2), .digit(3)])
        #expect(!driver.showsMessageBox(in: screen))
        #expect(driver.startupPrompt(in: screen + "\nme@mac Bench %") == nil)
    }

    @Test func noStartupPromptOnceCodexIsUp() throws {
        for name in ["composer-empty", "composer-typed", "approval", "working-queued"] {
            #expect(driver.startupPrompt(in: try screen(name)) == nil, "\(name)")
        }
    }

    @Test func readsSessionPermissionProfilesAndUsesTheirPrintedNumbers() throws {
        let screen = """
            Update Model Permissions

            › 2. Ask for approval (current)  Read and edit workspace files and run commands,
                                             with approval required for internet access.
                 Full Access                 Unavailable on this server
              3. project-review              Configured permission profile

              enter select · esc back
            """
        let picker = try #require(driver.permissionPicker(in: screen))
        #expect(picker.question.options.map(\.label) == ["Ask for approval (current)", "project-review", "Close permissions"])
        #expect(picker.question.options[0].description == "Read and edit workspace files and run commands, with approval required for internet access.")
        #expect(picker.keys == [.digit(2), .digit(3), .escape])
        #expect(driver.permissionPicker(in: screen + "\nme@mac Bench %") == nil)
        #expect(driver.permissionPicker(in: try self.screen("composer-empty")) == nil)
    }

    @Test func keepsTheSeparateFullAccessConfirmation() throws {
        let screen = """
                Enable full access?
            ›   When Codex runs with full access, it can edit any file on your   h…
                computer and run commands with network, without your approval.

            › 1. Yes, continue anyway  Apply full access for this session
              2. Cancel                Go back without enabling full access

              enter select · esc back
            """
        let picker = try #require(driver.permissionPicker(in: screen))
        #expect(picker.question.question == "Enable full access?")
        #expect(picker.question.options.map(\.label) == ["Yes, continue anyway", "Cancel"])
        #expect(picker.question.options[0].description == "When Codex runs with full access, it can edit any file on your computer and run commands with network, without your approval.")
        #expect(picker.keys == [.digit(1), .digit(2)])
        #expect(driver.permissionPicker(in: screen.replacingOccurrences(of: "2. Cancel", with: "   Cancel")) == nil)
    }

    @Test func knowsItsTitlesAndKeys() {
        #expect(driver.isWorkingMark("⠋".unicodeScalars.first!))
        #expect(!driver.isWorkingMark("[".unicodeScalars.first!))
        #expect(driver.titleIsStarting("codex -c x"))
        #expect(driver.allowKey == .returnKey && driver.denyKey == .escape && driver.interruptKey == .escape)
        #expect(driver.sendQueueNowKey == nil && driver.nextModeKey == nil && !driver.takesBackQueue)
    }
}
