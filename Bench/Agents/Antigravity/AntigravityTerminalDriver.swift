import BenchKit
import Foundation

/// Antigravity's terminal. Only what's known for certain so far, from
/// `agy` 1.5.27: the rest (its message box, its approval prompt as a
/// card, the folder-trust question) comes with the screens recorded for
/// it, and until then the app leaves those controls to its terminal.
nonisolated struct AntigravityTerminalDriver: AgentTerminalDriver {
    /// "1. Yes, run once" in its numbered approval prompt.
    var allowKey: Key { .digit(1) }
    /// Escape cancels the request, and `agy` asks what to do instead.
    var denyKey: Key { .escape }
    var interruptKey: Key { .escape }
    var sendQueueNowKey: Key? { nil }
    var nextModeKey: Key? { nil }
    var takesBackQueue: Bool { false }

    func isWorkingMark(_ scalar: Unicode.Scalar) -> Bool { false }
    func titleIsAgents(_ title: String?) -> Bool { true }
    func titleIsStarting(_ title: String?) -> Bool { title?.hasPrefix("agy") == true }

    func messageBox(in screen: String?) -> String? { nil }
    func isHint(_ box: String) -> Bool { false }
    func isQueueHint(_ box: String) -> Bool { false }
    func permissionMode(in screen: String?) -> PermissionMode? { nil }
    func startupPrompt(in screen: String) -> StartupPrompt? { nil }
    func showsMessageBox(in screen: String?) -> Bool { false }
    func planApproval(in screen: String?) -> CompanionQuestion? { nil }

    func answerSteps(questions: [CompanionQuestion], answers: [CompanionAnswer]) -> Result<[AnswerStep], AnswerProblem> {
        .failure(AnswerProblem(message: "Answer that in Antigravity's terminal."))
    }
}
