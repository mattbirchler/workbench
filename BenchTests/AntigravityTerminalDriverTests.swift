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
        "question-first", "question-multi", "question-multi-picked", "question-back", "question-write-in",
        "question-lone", "question-skipped", "question-answered",
    ]
    nonisolated private static let asking = [
        "question-first", "question-multi", "question-multi-picked", "question-back", "question-write-in", "question-lone",
    ]

    private func screen(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Screens/antigravity")
        return try String(contentsOf: folder.appendingPathComponent("\(name).txt"), encoding: .utf8)
    }

    // MARK: The model

    @Test func readsTheModelAndEffortBeforeTheFirstMessage() throws {
        let hydrogen = ScreenModel(model: "Gemini 4 Hydrogen", effort: "low")
        #expect(driver.modelStatus(in: try screen("composer-empty")) == hydrogen)
        // Asking first shows no mode, and the first frame wraps.
        #expect(driver.modelStatus(in: try screen("composer-manual")) == hydrogen)
        #expect(driver.modelStatus(in: try screen("starting")) == hydrogen)
        #expect(driver.modelStatus(in: try screen("working")) == hydrogen)
        #expect(driver.modelStatus(in: try screen("quit")) == nil)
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

    // MARK: Its own questions

    @Test(arguments: all)
    func itsQuestionPickerIsToldFromEverythingElse(name: String) throws {
        #expect(driver.asksQuestion(in: try screen(name)) == Self.asking.contains(name), "\(name)")
    }

    /// `ask_question` can offer a "Yes" and a "No" of its own, which
    /// aren't a permission to answer with Allow or Deny.
    @Test func aQuestionWithYesAndNoIsntAnApproval() throws {
        let yesNo = try screen("question-lone")
            .replacingOccurrences(of: "1. Cat", with: "1. Yes").replacingOccurrences(of: "2. Dog", with: "2. No")
        #expect(driver.asksQuestion(in: yesNo))
        #expect(driver.approval(in: yesNo) == nil)
    }

    @Test func aQuestionIsntIdle() throws {
        for name in Self.asking { #expect(!driver.isIdle(in: try screen(name)), "\(name)") }
        #expect(driver.isIdle(in: try screen("question-answered")))
    }

    private func question(_ text: String, _ options: [String], multi: Bool = false) -> CompanionQuestion {
        CompanionQuestion(question: text, options: options.map { .init(label: $0) }, multiSelect: multi)
    }

    /// Recorded: "2" on the first question picked Green and moved on,
    /// "1" and "3" checked Apple and Cherry, and Return sent both.
    @Test func answersAChoiceThenCheckedOptions() throws {
        let questions = [question("Which color?", ["Red", "Green", "Blue"]), question("Which fruits?", ["Apple", "Banana", "Cherry"], multi: true)]
        let steps = try driver.answerSteps(questions: questions, answers: [.init(selected: [1]), .init(selected: [2, 0])]).get()
        #expect(steps == [.key(.digit(2)), .key(.digit(1)), .key(.digit(3)), .key(.returnKey)])
    }

    /// Recorded: a lone question's number sends it straight away.
    @Test func aLoneChoiceIsJustItsNumber() throws {
        let steps = try driver.answerSteps(questions: [question("Which pet?", ["Cat", "Dog"])], answers: [.init(selected: [1])]).get()
        #expect(steps == [.key(.digit(2))])
    }

    /// Recorded: "4" opened Write-in, the words went in, and Return moved
    /// on. Checked options stay checked beside a write-in.
    @Test func yourOwnWordsGoInAfterWriteIn() throws {
        let questions = [question("Which drinks?", ["Tea", "Coffee", "Water"], multi: true), question("Which color?", ["Red", "Blue"])]
        let steps = try driver.answerSteps(questions: questions, answers: [.init(selected: [0], other: "Juice"), .init(selected: [], other: "Teal")]).get()
        #expect(steps == [.key(.digit(1)), .key(.digit(4)), .text("Juice"), .key(.returnKey),
                          .key(.digit(3)), .text("Teal"), .key(.returnKey)])
    }

    /// Right moves past a multiple-choice question that isn't the last.
    @Test func checkedOptionsMoveOnWithRight() throws {
        let questions = [question("Which drinks?", ["Tea", "Coffee"], multi: true), question("Which size?", ["Small", "Large"])]
        let steps = try driver.answerSteps(questions: questions, answers: [.init(selected: [1]), .init(selected: [0])]).get()
        #expect(steps == [.key(.digit(2)), .key(.rightArrow), .key(.digit(1))])
    }

    @Test func unansweredOrMismatchedAnswersAreTurnedDown() {
        let one = [question("Which pet?", ["Cat", "Dog"])]
        #expect(throws: AnswerProblem.self) { try driver.answerSteps(questions: one, answers: [.init(selected: [])]).get() }
        #expect(throws: AnswerProblem.self) { try driver.answerSteps(questions: one, answers: []).get() }
        #expect(throws: AnswerProblem.self) { try driver.answerSteps(questions: one, answers: [.init(selected: [0, 1])]).get() }
        #expect(throws: AnswerProblem.self) { try driver.answerSteps(questions: one, answers: [.init(selected: [5])]).get() }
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

    @Test func handlesUsageIndicatorsInDividerAndFooter() {
        let withIndicators = """
            ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
            > Accept-edits mode: file edits auto-approved (shift+tab to cycle)
            ──────────────────────────────────────────────────────────────────────────────────────────────────── ctx 42% ──
            ? for shortcuts                                         accept-edits · Gemini 4 Neon · high · ▆ 67%(4d)
            """
        #expect(driver.isOnScreen(withIndicators))
        #expect(driver.showsMessageBox(in: withIndicators))
        #expect(driver.messageBox(in: withIndicators) == "")
        #expect(driver.isIdle(in: withIndicators))
        #expect(driver.permissionMode(in: withIndicators) == .acceptEdits)
        #expect(driver.modelStatus(in: withIndicators) == ScreenModel(model: "Gemini 4 Neon", effort: "high"))

        let typedWithReset = """
            ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
            > Fix the bug
            ────────────────────────────────────────────────────────────────────────────────────────── ctx 25.4k/1M ──
                                                                        Claude Opus 5.5 · medium · resets 4d
            """
        #expect(driver.isOnScreen(typedWithReset))
        #expect(driver.messageBox(in: typedWithReset) == "Fix the bug")
        #expect(driver.permissionMode(in: typedWithReset) == .manual)
        #expect(driver.modelStatus(in: typedWithReset) == ScreenModel(model: "Claude Opus 5.5", effort: "medium"))
    }

    @Test func readsFileCreationApproval() throws {
        let createScreen = """
            Create file
            ──────────────────────────────────────────────────────────────────────────────────────────────────────────────

            /tmp/app/hello.txt  +1
              1  +  hi

            Allow creation of this file?
            > 1. Yes, allow creation
              2. No, deny creation

              ↑/↓ Navigate · f full diff
            esc to cancel                                                                       Gemini 4 Hydrogen · low
            """
        let approval = try #require(driver.approval(in: createScreen))
        #expect(approval.question == "Allow creation of this file?")
        #expect(approval.allow == .digit(1))
        #expect(approval.deny == .digit(2))
        #expect(!driver.isIdle(in: createScreen))
    }
}
