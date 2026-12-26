import BenchKit
import Foundation

/// Codex's terminal: its keys, its window title and what its screen looks
/// like. The screens this reads were captured from Codex 0.172.
nonisolated struct CodexTerminalDriver: AgentTerminalDriver {
    // MARK: Keys

    /// "Yes, proceed" is the option the cursor starts on.
    var allowKey: Key { .returnKey }
    /// Escape cancels the request and stops the turn, so Codex waits to
    /// hear what to do instead.
    var denyKey: Key { .escape }
    var interruptKey: Key { .escape }
    /// Codex takes a queued message when the turn ends, with no key to
    /// send it early or take it back.
    var sendQueueNowKey: Key? { nil }
    var nextModeKey: Key? { nil }
    var takesBackQueue: Bool { false }

    // MARK: The window title

    /// Codex spins a braille mark at the start of its title while it works.
    func isWorkingMark(_ scalar: Unicode.Scalar) -> Bool { (0x2800...0x28FF).contains(scalar.value) }

    /// Codex's title is the conversation's name and the folder's, which
    /// can't be told from a shell's. Its hooks say when it leaves.
    func titleIsAgents(_ title: String?) -> Bool { true }

    func titleIsStarting(_ title: String?) -> Bool { title?.hasPrefix("codex") == true }

    // MARK: The screen

    private static let placeholder = "Ask Codex to do anything"

    /// The message box and the line under it. The box is the last line
    /// starting with "›" that isn't a picker's choice, and under it is
    /// the status line ("GPT-6.2-Sol medium · ~/Apps/Recipes"). Nil when
    /// it isn't at the bottom of the screen, as after Codex quits.
    private func box(in screen: String?) -> (text: String, status: String)? {
        guard let screen else { return nil }
        var lines = screen.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard let top = lines.lastIndex(where: { $0.hasPrefix("›") && $0.wholeMatch(of: #/›\s*\d+\.\s.*/#) == nil }) else { return nil }
        let below = Array(lines[(top + 1)...])
        guard let offset = below.firstIndex(where: { $0.hasPrefix("  ") && $0.contains(" · ") && !$0.hasPrefix("   ") }) else { return nil }
        // Only the hints line may follow the status line.
        guard below.count - offset <= 3 else { return nil }
        var inside = [String(lines[top].dropFirst())] + below[..<offset]
        inside = inside.map { $0.trimmingCharacters(in: .whitespaces) }
        let text = inside.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, below[offset].trimmingCharacters(in: .whitespaces))
    }

    func messageBox(in screen: String?) -> String? {
        guard let text = box(in: screen)?.text else { return nil }
        return text == Self.placeholder ? "" : text
    }

    func showsMessageBox(in screen: String?) -> Bool { box(in: screen) != nil }

    /// The start of the status line: "GPT-6.2-Sol medium". The model is
    /// named the way its id is, so it reads as it does everywhere else.
    func modelStatus(in screen: String?) -> ScreenModel? {
        guard let status = box(in: screen)?.status, let first = status.components(separatedBy: " · ").first else { return nil }
        let words = first.split(separator: " ").map(String.init)
        guard let model = words.first, words.count <= 2 else { return nil }
        let effort = words.count == 2 ? EffortLevel(rawValue: words[1].lowercased()) : nil
        guard words.count == 1 || effort != nil else { return nil }
        return ScreenModel(model: CodexModels.name(model.lowercased()), effort: effort?.rawValue)
    }

    /// Codex has no `/effort`: effort is set through `/model`, for the
    /// session only.
    func typed(_ message: String) -> String {
        EffortLevel(command: message).map { "/model --reasoning=\($0.rawValue)" } ?? message
    }

    /// Codex takes Return that comes right behind fast typing for a line
    /// break in pasted text, so it has to come a little later.
    var returnDelay: Int { 600 }

    func isHint(_ box: String) -> Bool { box == Self.placeholder }
    func isQueueHint(_ box: String) -> Bool { false }
    func permissionMode(in screen: String?) -> PermissionMode? { nil }
    func planApproval(in screen: String?) -> CompanionQuestion? { nil }

    var permissionPickerCommand: String? { "/permissions" }

    func permissionPicker(in screen: String?) -> TerminalPermissionPicker? {
        guard let screen, screen.contains("enter select · esc back") else { return nil }
        let lines = screen.components(separatedBy: "\n")
        let listTitle = "Update Model Permissions"
        let confirmationTitle = "Enable full access?"
        // The list takes the bottom of the screen, but the full access
        // confirmation is a dialog over the middle, with the message box
        // still showing under it. Either way the key hints end it.
        // Anything after them is Codex's message box, not a shell prompt
        // left under a picker Codex drew before it quit.
        guard let end = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "enter select · esc back" }),
              lines[(end + 1)...].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) || showsMessageBox(in: screen),
              let heading = lines[..<end].lastIndex(where: { [listTitle, confirmationTitle].contains($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }

        let isConfirmation = lines[heading].trimmingCharacters(in: .whitespaces) == confirmationTitle
        let headingIndent = lines[heading].prefix(while: \.isWhitespace).count
        var options: [TerminalPermissionPicker.Option] = []
        var current: Int?
        /// Where the last row's description starts, so a line indented to
        /// it continues that description and anything less doesn't.
        var detailColumn: Int?
        var warning: [String] = []
        for line in lines[(heading + 1)..<end] {
            let text = line.trimmingCharacters(in: .whitespaces)
            // Codex only numbers enabled rows. Use the printed number because
            // the order and availability of profiles are session-specific.
            if let row = text.wholeMatch(of: #/›?\s*([1-9])\.\s+(.+?)(?:\s{2,}(.+))?/#), let number = Int(row.1) {
                var label = String(row.2)
                if label.hasSuffix(" (current)") {
                    label.removeLast(" (current)".count)
                    current = options.count
                }
                options.append(.init(label: label, detail: row.3.map(String.init), key: .digit(number)))
                detailColumn = row.3.flatMap { detail in line.range(of: detail).map { line.distance(from: line.startIndex, to: $0.lowerBound) } }
            } else if !text.isEmpty {
                if isConfirmation && options.isEmpty {
                    // The centered dialog can leave parts of the underlying
                    // composer visible on either side of the warning.
                    let content = line.dropFirst(headingIndent).trimmingCharacters(in: .whitespaces)
                    warning.append(content.components(separatedBy: "  ")[0])
                } else if let last = options.indices.last, let detailColumn,
                          line.prefix(while: \.isWhitespace).count >= detailColumn {
                    options[last].detail = [options[last].detail, text].compactMap { $0 }.joined(separator: " ")
                } else {
                    // A row Codex greys out, like a profile this server
                    // doesn't allow. It has no number to press.
                    detailColumn = nil
                }
            }
        }
        if isConfirmation {
            guard options.map(\.label) == ["Yes, continue anyway", "Cancel"] else { return nil }
            return TerminalPermissionPicker(title: confirmationTitle, note: warning.isEmpty ? nil : warning.joined(separator: " "),
                                            options: options, current: nil, isConfirmation: true)
        }
        guard !options.isEmpty else { return nil }
        return TerminalPermissionPicker(title: "Permissions", note: nil, options: options, current: current, isConfirmation: false)
    }

    func startupPrompt(in screen: String) -> StartupPrompt? {
        let lines = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if let update = updatePrompt(in: lines) { return update }
        // Still asking, not left on screen: the key hints are the last line.
        guard let last = lines.last(where: { !$0.isEmpty }), last.hasPrefix("enter ") else { return nil }
        if let heading = lines.lastIndex(of: "Folder access"), lines.contains(where: { $0.hasPrefix("Trust this folder?") }) {
            // The path is under the heading, wrapped if it's long.
            let folder = lines[(heading + 1)...].drop { $0.isEmpty }.prefix { !$0.isEmpty && !$0.hasPrefix("Trust this folder?") }.joined()
            let name = folder.isEmpty ? "this folder" : (folder as NSString).abbreviatingWithTildeInPath
            let question = CompanionQuestion(
                question: "Do you trust the files in \(name)?",
                options: [.init(label: "Trust and continue", description: "Codex can read, edit and run files here. Only say yes for your own code or a project you know."),
                          .init(label: "Go back", description: "Codex leaves the folder and shows its list of sessions.")],
                allowsOther: false)
            return StartupPrompt(question: question, blocker: "is asking whether to trust this folder",
                                 answers: [.init(), .init(moves: [.downArrow], picked: "Back to")])
        }
        if lines.contains("Hooks need review"), lines.contains(where: { $0.contains("Trust all and continue") }) {
            let question = CompanionQuestion(
                question: "Let Codex run Workbench's hooks?",
                options: [.init(label: "Trust all and continue", description: "Hooks are how Workbench knows what Codex is doing: working, waiting for you, or done. Codex asks once and remembers. This trusts every hook it lists, including any from this project."),
                          .init(label: "Continue without trusting", description: "Codex runs, but Workbench can't follow it. The chat stays empty, so use the terminal.")],
                allowsOther: false)
            // The cursor starts on "Review hooks", the first of three.
            return StartupPrompt(question: question, blocker: "is asking you to review its hooks",
                                 answers: [.init(moves: [.downArrow], picked: "Trust all and continue"),
                                           .init(moves: [.downArrow, .downArrow], picked: "Continue without trusting")])
        }
        return nil
    }

    private func updatePrompt(in lines: [String]) -> StartupPrompt? {
        // The version heading and key hints can wrap. The installer command
        // varies by install method and doesn't determine the available choices.
        guard let heading = lines.lastIndex(where: { $0.hasPrefix("Update available") }) else { return nil }
        let text = lines[heading...].joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.hasSuffix(" enter continue · esc skip"),
              let versions = text.firstMatch(of: #/^Update available · (\d+\.\d+\.\d+\S*) → (\d+\.\d+\.\d+\S*) Release notes:/#) else { return nil }
        let question = CompanionQuestion(
            question: "Update Codex from \(versions.1) to \(versions.2)?",
            options: [.init(label: "Update now", description: "Installs the update, then starts Codex again."),
                      .init(label: "Skip", description: "Start Codex and ask again next time."),
                      .init(label: "Skip until next version", description: "Start Codex and dismiss this update reminder.")],
            allowsOther: false)
        // A digit submits directly, regardless of the highlighted option.
        return StartupPrompt(question: question, blocker: "is asking whether to update",
                             answers: [.init(confirm: .digit(1)), .init(confirm: .digit(2)), .init(confirm: .digit(3))],
                             updates: 0)
    }

    /// Codex's installer ends with "🎉 Update ran successfully! Please
    /// restart Codex." and Codex quits back to the shell. Only the last
    /// few lines count, so a message left higher up doesn't start it twice.
    func finishedUpdate(in screen: String) -> Bool {
        let lines = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.suffix(6).contains { $0.contains("Update ran successfully!") && $0.contains("restart Codex") }
    }

    /// Codex's own multiple-choice questions aren't reported through its
    /// hooks, so there are no cards to answer.
    func answerSteps(questions: [CompanionQuestion], answers: [CompanionAnswer]) -> Result<[AnswerStep], AnswerProblem> {
        .failure(AnswerProblem(message: "Answer that in Codex's terminal."))
    }
}
