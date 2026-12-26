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

    @Test func readsTheModelAndEffortBeforeTheFirstMessage() throws {
        #expect(driver.modelStatus(in: try screen("composer-empty")) == ScreenModel(model: "GPT-6.2 Sol", effort: "medium"))
        #expect(driver.modelStatus(in: try screen("working-queued")) == ScreenModel(model: "GPT-6.2 Sol", effort: "medium"))
        #expect(driver.modelStatus(in: try screen("trust")) == nil)
        // A status line set up to start with something else isn't a model.
        let words = """
            › Ask Codex to do anything

              3 files changed · ~/Apps/Recipes
              ← for agents · ? for shortcuts
            """
        #expect(driver.modelStatus(in: words) == nil)
        // One word could be anything, so it has to be a model Codex lists.
        let branch = ScreenModel(model: "Main", effort: nil), sol = ScreenModel(model: "GPT-6.2 Sol", effort: "medium")
        let listed = [ModelChoice(alias: "gpt-6.2-sol", name: "GPT-6.2 Sol")]
        #expect(TerminalManager.listed(branch, in: listed) == nil)
        #expect(TerminalManager.listed(sol, in: listed) == sol)
        // Before Codex has said what it offers, its screen is taken at its word.
        #expect(TerminalManager.listed(sol, in: []) == sol)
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
        #expect(prompt.updates == 0)
        #expect(!driver.finishedUpdate(in: screen))
    }

    @Test func seesTheUpdateFinishBackAtTheShell() {
        let screen = """
            Updating Codex via `sh -c 's=$(curl -fsSL https://chatgpt.com/codex/install.sh) && CODEX_N
            ON_INTERACTIVE=1 eval "$s"'`...
            ==> Updating Codex CLI from 0.177.4 to 0.178.0
            ==> Future terminals: open a new terminal and run: codex
            Codex CLI 0.178.0 installed successfully.

            🎉 Update ran successfully! Please restart Codex.

             matt  …/Quick Reads iOS  main  17:46
            →
            """
        #expect(driver.finishedUpdate(in: screen))
        #expect(!driver.finishedUpdate(in: "Codex CLI 0.178.0 installed successfully."))
        // Left behind by an earlier update, with a lot run since.
        let later = screen + "\n" + (1...8).map { "line \($0)" }.joined(separator: "\n")
        #expect(!driver.finishedUpdate(in: later))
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
        #expect(picker.title == "Permissions")
        #expect(!picker.isConfirmation)
        #expect(picker.options.map(\.label) == ["Ask for approval", "project-review"])
        #expect(picker.current == 0)
        #expect(picker.options[0].detail == "Read and edit workspace files and run commands, with approval required for internet access.")
        #expect(picker.options[1].detail == "Configured permission profile")
        #expect(picker.options.map(\.key) == [.digit(2), .digit(3)])
        #expect(driver.permissionPicker(in: screen + "\nme@mac Bench %") == nil)
        #expect(driver.permissionPicker(in: try self.screen("composer-empty")) == nil)
    }

    @Test func aGreyedOutRowIndentedLikeADescriptionStaysOut() throws {
        // A disabled row indented further than usual still starts before
        // the description column, so it isn't read as more description.
        let screen = """
            Update Model Permissions

            › 1. Read Only (current)  Read files only.
                   Full Access        Unavailable on this server
              2. Default              Edit files and run commands.

              enter select · esc back
            """
        let picker = try #require(driver.permissionPicker(in: screen))
        #expect(picker.options.map(\.label) == ["Read Only", "Default"])
        #expect(picker.options[0].detail == "Read files only.")
        #expect(picker.current == 0)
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
        #expect(picker.title == "Enable full access?")
        #expect(picker.isConfirmation)
        #expect(picker.current == nil)
        #expect(picker.options.map(\.label) == ["Yes, continue anyway", "Cancel"])
        #expect(picker.note == "When Codex runs with full access, it can edit any file on your computer and run commands with network, without your approval.")
        #expect(picker.options[0].detail == "Apply full access for this session")
        #expect(picker.options.map(\.key) == [.digit(1), .digit(2)])
        #expect(driver.permissionPicker(in: screen.replacingOccurrences(of: "2. Cancel", with: "   Cancel")) == nil)
    }

    @Test func readsTheFullAccessDialogOverTheMessageBox() throws {
        // As Codex 0.175 draws it: a dialog in the middle of the screen,
        // with the message box and status line still under it.
        let screen = """
            >_ OpenAI Codex (v0.175.0)
               ~/Apps/Bench/build/codex-fixtures/cproj


                      Enable full access?
                      When Codex runs with full access, it can edit any file on your
                      computer and run commands with network, without your approval.
                      Exercise caution when enabling full access. This significantly
                      increases the risk of data loss, leaks, or unexpected behavior.


                    › 1. Yes, continue anyway  Apply full access for this session
                      2. Cancel                Go back without enabling full access

                      enter select · esc back



            › Ask Codex to do anything

              GPT-6.2-Sol medium · ~/Apps/Bench/build/codex-fixtures/cproj
            """
        let picker = try #require(driver.permissionPicker(in: screen))
        #expect(picker.isConfirmation)
        #expect(picker.options.map(\.label) == ["Yes, continue anyway", "Cancel"])
        #expect(picker.note?.hasSuffix("leaks, or unexpected behavior.") == true)
        #expect(picker.options.map(\.key) == [.digit(1), .digit(2)])
    }

    @Test func knowsItsTitlesAndKeys() {
        #expect(driver.isWorkingMark("⠋".unicodeScalars.first!))
        #expect(!driver.isWorkingMark("[".unicodeScalars.first!))
        #expect(driver.titleIsStarting("codex -c x"))
        #expect(driver.allowKey == .returnKey && driver.denyKey == .escape && driver.interruptKey == .escape)
        #expect(driver.sendQueueNowKey == nil && driver.nextModeKey == nil && !driver.takesBackQueue)
    }
}
