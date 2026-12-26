import BenchKit
import Foundation

/// Antigravity's terminal: its keys and what its screen looks like. The
/// screens this reads were captured from `agy` 1.5.27
/// (`BenchTests/Screens/antigravity`).
///
/// `agy` has no hook for asking permission or for quitting, and it
/// leaves the window's title alone, so more is read off its screen than
/// for the other agents. Every screen of its own ends with its footer: a
/// hint on the left ("? for shortcuts", "esc to cancel") and the mode,
/// model and effort on the right.
nonisolated struct AntigravityTerminalDriver: AgentTerminalDriver {
    // MARK: Keys

    /// "1. Yes" in its numbered questions. `approval(in:)` reads the keys
    /// off the question itself; these are for when it can't be read.
    var allowKey: Key { .digit(1) }
    /// Escape cancels a command, and `agy` asks what to do instead.
    var denyKey: Key { .escape }
    var interruptKey: Key { .escape }
    /// `agy` queues what's sent while it works and can send it early or
    /// take it back, but nothing it writes says what's queued, so the
    /// chat has no queue to show those controls on.
    var sendQueueNowKey: Key? { nil }
    var takesBackQueue: Bool { false }
    /// Shift+Tab: accept edits, auto, plan, then asking first.
    var nextModeKey: Key? { .backTab }

    // MARK: The window title

    func isWorkingMark(_ scalar: Unicode.Scalar) -> Bool { false }
    /// The title stays the shell's, which says nothing about `agy`.
    func titleIsAgents(_ title: String?) -> Bool { true }
    func titleIsStarting(_ title: String?) -> Bool { title?.hasPrefix("agy") == true }
    var marksWorkInTitle: Bool { false }
    var needsWatching: Bool { true }

    // MARK: The screen

    /// A screen's lines down to `agy`'s footer, and what the footer says
    /// on each side. Nil when the last line isn't its footer.
    private struct Layout {
        /// Everything above the footer.
        var lines: [String]
        /// "? for shortcuts", "esc to cancel", or nothing while you type.
        var hint: String
        /// "accept-edits · Gemini 4 Hydrogen · low".
        var status: [String]
    }

    private static let hints = ["? for shortcuts", "esc to cancel", "Press up to edit queued messages", "press ctrl+d again to exit"]

    private static func isRule(_ line: String) -> Bool {
        guard line.count >= 20, line.hasPrefix("──"), line.hasSuffix("──") else { return false }
        if line.allSatisfy({ $0 == "─" }) { return true }
        // Bottom prompt divider with the opt-in context indicator ("───...─── ctx 42% ──").
        return line.count { $0 == "─" } * 2 >= line.count && line.contains(" ctx ")
    }

    private static func isUsageSegment(_ segment: String) -> Bool {
        if segment.hasPrefix("resets ") { return true }
        if let first = segment.unicodeScalars.first, (0x2580...0x259F).contains(first.value) { return true }
        return segment.wholeMatch(of: #/\d+%(?:\([^)]+\))?/#) != nil
    }

    private func layout(_ screen: String?) -> Layout? {
        guard let screen else { return nil }
        var lines = screen.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard var footer = lines.popLast() else { return nil }
        // The first frame can be drawn a little too wide, so its footer wraps.
        if let above = lines.last, !footer.hasPrefix(" "), Self.hints.contains(where: above.hasPrefix) {
            footer = above + footer
            lines.removeLast()
        }
        let matched: (hint: String, prefixCount: Int)? = Self.hints.first { footer.hasPrefix($0) }.map { ($0, $0.count) }
            ?? Self.hints.first { footer.hasPrefix("  " + $0) }.map { ($0, $0.count + 2) }
        // The right side is pushed to the edge, well clear of any hint.
        let right = footer.dropFirst(matched?.prefixCount ?? 0)
        guard matched != nil || footer.hasPrefix("          "),
              let above = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        // With no hint, the footer is only told from a shell's line by
        // what's above it: the message box's rule or a panel's keys.
        guard matched != nil || Self.isRule(above) || above.contains("↑/↓ Navigate") else { return nil }
        let status = right.trimmingCharacters(in: .whitespaces).components(separatedBy: " · ").filter { !$0.isEmpty }
        return Layout(lines: lines, hint: matched?.hint ?? "", status: status)
    }

    func isOnScreen(_ screen: String?) -> Bool { layout(screen) != nil }

    /// The message box is up and the footer doesn't say it's busy: "esc
    /// to cancel" while it works or asks, and "Press up to edit queued
    /// messages" while it works with a message waiting.
    func isIdle(in screen: String?) -> Bool {
        guard let box = box(in: screen) else { return false }
        return box.hint.isEmpty || box.hint == "? for shortcuts"
    }

    /// The message box: a line starting with ">" between two rules, right
    /// above the footer. A question or one of `agy`'s panels takes its
    /// place.
    private func box(in screen: String?) -> (text: String, hint: String)? {
        guard let layout = layout(screen), let bottom = layout.lines.indices.last, Self.isRule(layout.lines[bottom]),
              let top = layout.lines[..<bottom].lastIndex(where: Self.isRule), bottom - top >= 2 else { return nil }
        let inside = layout.lines[(top + 1)..<bottom]
        guard let first = inside.first, first.hasPrefix(">") else { return nil }
        let text = ([String(first.dropFirst())] + inside.dropFirst()).map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, layout.hint)
    }

    /// What's typed in the message box. `agy` shows a tip in an empty one
    /// ("Accept-edits mode: file edits auto-approved"), and its footer
    /// says "? for shortcuts" only while nothing is typed.
    func messageBox(in screen: String?) -> String? {
        guard let box = box(in: screen) else { return nil }
        return box.hint == "? for shortcuts" || isHint(box.text) ? "" : box.text
    }

    func showsMessageBox(in screen: String?) -> Bool { box(in: screen) != nil }

    /// The end of the footer: the model, then its effort when it takes
    /// one ("accept-edits · Gemini 4 Hydrogen · low"), ignoring any trailing
    /// quota or reset usage indicators ("▆ 67%(4d)", "resets 4d").
    func modelStatus(in screen: String?) -> ScreenModel? {
        guard var status = layout(screen)?.status else { return nil }
        while let last = status.last, Self.isUsageSegment(last) { status.removeLast() }
        let effort = status.last.flatMap { EffortLevel(rawValue: $0.lowercased()) }
        if effort != nil { status.removeLast() }
        guard let model = status.last, !model.isEmpty,
              !["accept-edits", "auto", "plan"].contains(model) else { return nil }
        return ScreenModel(model: model, effort: effort?.rawValue)
    }

    func isHint(_ box: String) -> Bool { box.hasSuffix("(shift+tab to cycle)") }
    func isQueueHint(_ box: String) -> Bool { false }

    /// The mode at the start of the footer's right side. Asking first
    /// shows none, only the model.
    func permissionMode(in screen: String?) -> PermissionMode? {
        guard let status = layout(screen)?.status, let first = status.first else { return nil }
        switch first {
        case "accept-edits": return .acceptEdits
        case "auto": return .auto
        case "plan": return .plan
        default: return .manual
        }
    }

    private static let valueOptions: Set<String> = [
        "-r", "-i", "-p",
        "--add-dir", "--agent", "--conversation", "--effort", "--input-format",
        "--json-schema", "--log-file", "--mode", "--model", "--output-format",
        "--print", "--print-timeout", "--project", "--prompt", "--prompt-interactive",
        "--resume", "--settings",
    ]

    /// `agy --dangerously-skip-permissions` auto-approves tool requests
    /// without showing a bypass mode in its footer.
    func bypassesPermissions(arguments: [String]) -> Bool {
        var skipNext = false
        for arg in arguments {
            if skipNext { skipNext = false; continue }
            if arg == "--" { return false }
            let normalized = arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.count > 2 ? "-" + arg : arg
            if normalized == "--dangerously-skip-permissions" || normalized == "--dangerously-skip-permissions=true" {
                return true
            }
            if Self.valueOptions.contains(normalized) { skipNext = true }
        }
        return false
    }

    /// `--dangerously-skip-permissions` applies across `default`,
    /// `accept-edits` and `auto`; only `plan` changes what the agent does.
    func effectivePermissionMode(screenMode: PermissionMode, bypassing: Bool) -> PermissionMode {
        guard bypassing else { return screenMode }
        return screenMode == .plan ? .plan : .bypass
    }

    /// One of `agy`'s numbered yes-or-no questions, under the last rule:
    /// what it wants to do, the question, the choices, then the keys.
    ///
    ///     Run this command?
    ///     > 1. Yes, run command
    ///       2. Yes, and always allow in this conversation for …
    ///       4. No, cancel
    ///       ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
    ///
    /// The number of the first "No" denies it. Escape does too for a
    /// command, but `agy` ignores Escape on a file edit.
    func approval(in screen: String?) -> ScreenApproval? {
        guard let layout = layout(screen), layout.hint == "esc to cancel",
              let rule = layout.lines.lastIndex(where: Self.isRule) else { return nil }
        let below = Array(layout.lines[(rule + 1)...])
        // Its own questions can have a "Yes" and a "No" too.
        guard below.contains(where: { $0.contains("↑/↓ Navigate") }), !below.contains(where: Self.isQuestionTitle) else { return nil }
        var choices: [(number: Int, label: String)] = []
        var question: String?
        for (index, line) in below.enumerated() {
            guard let match = line.wholeMatch(of: #/[> ] (\d)\. (.+)/#), let number = Int(match.1) else { continue }
            if choices.isEmpty, index > 0 { question = below[index - 1].trimmingCharacters(in: .whitespaces) }
            choices.append((number, String(match.2)))
        }
        guard let question, !question.isEmpty, let yes = choices.first, yes.label.hasPrefix("Yes"),
              let no = choices.first(where: { $0.label.hasPrefix("No") }) else { return nil }
        return ScreenApproval(question: question, allow: .digit(yes.number), deny: .digit(no.number))
    }

    func planApproval(in screen: String?) -> CompanionQuestion? { nil }

    /// "Question 1/2: Which color do you prefer?", over each of the
    /// questions `ask_question` asks.
    private static func isQuestionTitle(_ line: String) -> Bool {
        line.wholeMatch(of: #/Question \d+/\d+: .+/#) != nil
    }

    /// `ask_question`'s picker, under the last rule, one question at a
    /// time. Its hooks say what it asks, but not that it's waiting.
    ///
    ///     Question 1/2: Which color do you prefer?
    ///     > 1. Red
    ///       2. Green
    ///       3. Write-in...
    ///       ↑/↓ Navigate · → Next · enter Select · esc Skip
    func asksQuestion(in screen: String?) -> Bool {
        guard let layout = layout(screen), layout.hint == "esc to cancel",
              let rule = layout.lines.lastIndex(where: Self.isRule) else { return false }
        return layout.lines[(rule + 1)...].contains(where: Self.isQuestionTitle)
    }

    /// "Do you trust the contents of this project?", which `agy` asks
    /// the first time it's run in a folder. Still asking, not left on
    /// screen above a shell: its footer is the last line.
    func startupPrompt(in screen: String) -> StartupPrompt? {
        guard let layout = layout(screen) else { return nil }
        let lines = layout.lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.last == "↑/↓ Navigate · enter Confirm", lines.contains("Do you trust the contents of this project?"),
              lines.contains(where: { $0.hasSuffix("Yes, I trust this folder") }) else { return nil }
        // The path is under the heading, wrapped if it's long.
        let folder = lines.lastIndex(of: "Accessing workspace:").map { heading in
            lines[(heading + 1)...].drop { $0.isEmpty }.prefix { !$0.isEmpty }.joined()
        } ?? ""
        let name = folder.isEmpty ? "this folder" : (folder as NSString).abbreviatingWithTildeInPath
        let question = CompanionQuestion(
            question: "Do you trust the files in \(name)?",
            options: [.init(label: "Trust this folder", description: "Antigravity can read, edit and run files here. Only say yes for your own code or a project you know."),
                      .init(label: "Exit", description: "Antigravity closes and the tab goes back to its shell.")],
            allowsOther: false)
        return StartupPrompt(question: question, blocker: "is asking whether to trust this folder",
                             answers: [.init(), .init(moves: [.downArrow], picked: "No, exit")])
    }

    /// The keys that answer `ask_question`'s picker, a question at a time.
    /// An option's number picks it on a single-choice question and moves
    /// on, or sends the answers from the last one. On a multiple-choice
    /// question the numbers check options, then Right moves on, or Return
    /// sends from the last. The number after the options is "Write-in...":
    /// your words, then Return, which moves on or sends the same way.
    func answerSteps(questions: [CompanionQuestion], answers: [CompanionAnswer]) -> Result<[AnswerStep], AnswerProblem> {
        guard answers.count == questions.count else { return .failure(.init(message: "Those answers don't match Antigravity's questions.")) }
        var steps: [AnswerStep] = []
        for (index, (question, answer)) in zip(questions, answers).enumerated() {
            let isLast = index == questions.count - 1
            let other = answer.other?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            let writeIn = other.flatMap { $0.isEmpty ? nil : $0 }
            guard question.options.count < 9, answer.selected.allSatisfy(question.options.indices.contains) else {
                return .failure(.init(message: "Answer that in Antigravity's terminal."))
            }
            guard writeIn != nil || !answer.selected.isEmpty else { return .failure(.init(message: "Answer every question first.")) }
            if question.multiSelect {
                steps += answer.selected.sorted().map { .key(.digit($0 + 1)) }
                if let writeIn {
                    steps += [.key(.digit(question.options.count + 1)), .text(writeIn), .key(.returnKey)]
                } else {
                    steps.append(.key(isLast ? .returnKey : .rightArrow))
                }
            } else if let writeIn {
                guard answer.selected.isEmpty else { return .failure(.init(message: "Pick one option or write your own answer, not both.")) }
                steps += [.key(.digit(question.options.count + 1)), .text(writeIn), .key(.returnKey)]
            } else {
                guard answer.selected.count == 1 else { return .failure(.init(message: "Pick one option for that question.")) }
                steps.append(.key(.digit(answer.selected[0] + 1)))
            }
        }
        return .success(steps)
    }
}
