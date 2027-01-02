import Foundation

/// How Workbench works an agent's terminal: which keys do what, and how to
/// read its screen and its window title. Each agent's command-line tool
/// draws its own interface, so everything that depends on what one looks
/// like is here. `TerminalManager` decides when to act (is the tab waiting,
/// is it on this Mac) and does the timing; the driver says which keys and
/// what the screen means.
///
/// A nil key, or a false capability, means the agent has no such thing,
/// and the app leaves that control out.
public protocol AgentTerminalDriver: Sendable {
    typealias Key = AgentKey

    // MARK: Keys

    /// Says yes to an allow-or-deny question.
    var allowKey: Key { get }
    /// Says no to one.
    var denyKey: Key { get }
    /// Stops what the agent is doing.
    var interruptKey: Key { get }
    /// Sends queued messages now instead of after the current step.
    var sendQueueNowKey: Key? { get }
    /// Moves to the next permission mode.
    var nextModeKey: Key? { get }
    /// True when queued messages can be taken back out by pressing Up in
    /// an empty message box.
    var takesBackQueue: Bool { get }

    // MARK: The window title

    /// True when a title starts with the mark the agent shows while it works.
    func isWorkingMark(_ scalar: Unicode.Scalar) -> Bool
    /// True while the title is the agent's own, so it's in front in the
    /// terminal. `title` has any working mark taken off.
    func titleIsAgents(_ title: String?) -> Bool
    /// True when the title is what the shell shows while the agent's
    /// program is starting up.
    func titleIsStarting(_ title: String?) -> Bool
    /// False for an agent that leaves the window's title alone. Its hooks
    /// are then what say it's working.
    var marksWorkInTitle: Bool { get }

    // MARK: What its hooks don't say

    /// True for an agent whose hooks don't say when it asks permission or
    /// when it quits. Its screen is looked at now and then to find out
    /// (`approval(in:)`, `isOnScreen(_:)`).
    var needsWatching: Bool { get }
    /// The allow-or-deny question on screen, with the keys that answer it.
    func approval(in screen: String?) -> ScreenApproval?
    /// Which choice is picked in an MCP server's Accept or Decline on
    /// screen: true for Accept, false for Decline, nil when it can't be
    /// read. The keys that answer it depend on this.
    func inputRequestPicksAccept(in screen: String?) -> Bool?
    /// True while the agent's own interface is at the bottom of the
    /// screen. False once the shell's prompt is back there.
    func isOnScreen(_ screen: String?) -> Bool
    /// True when the screen shows the agent with nothing to do: its
    /// message box is up and it isn't working or asking. For an agent
    /// that's watched, this is how a turn that ended without a hook
    /// (one you interrupted, say) is noticed.
    func isIdle(in screen: String?) -> Bool

    // MARK: The screen

    /// What's in the message box. Nil when it isn't on screen.
    func messageBox(in screen: String?) -> String?
    /// The name of a panel the agent has open where its message box goes,
    /// like Claude Code's settings. Not a question it's asking: Escape
    /// closes a panel and nothing else.
    func openPanel(in screen: String?) -> String?
    /// True when the message box holds the agent's own hint, not words
    /// someone typed.
    func isHint(_ box: String) -> Bool
    /// True when the hint says queued messages can be taken back.
    func isQueueHint(_ box: String) -> Bool
    /// The permission mode on screen.
    func permissionMode(in screen: String?) -> PermissionMode?
    /// True when the launch command or running process bypasses permission
    /// prompts without showing a mode of its own on screen.
    func bypassesPermissions(arguments: [String]) -> Bool
    /// The permission mode in effect when launch arguments override what
    /// the screen shows. Defaults to the screen's mode unchanged.
    func effectivePermissionMode(screenMode: PermissionMode, bypassing: Bool) -> PermissionMode
    /// A command that opens the agent's permission profiles in a picker.
    var permissionPickerCommand: String? { get }
    func permissionPicker(in screen: String?) -> TerminalPermissionPicker?
    /// A question the agent asks in its terminal before a session starts,
    /// like whether to trust the folder. It comes before any hook runs,
    /// so the screen is the only place to find it.
    func startupPrompt(in screen: String) -> StartupPrompt?
    /// True when the agent has updated itself and quit, back at the shell,
    /// so it has to be started again.
    func finishedUpdate(in screen: String) -> Bool
    /// True when the agent's message box is at the bottom of the screen,
    /// for an agent whose hooks say nothing until the first message.
    func showsMessageBox(in screen: String?) -> Bool
    /// The model and effort the agent's own screen names, for an agent
    /// whose hooks say nothing until the first message. The chat shows
    /// them, and switches from them, before there's a conversation.
    func modelStatus(in screen: String?) -> ScreenModel?
    /// A message as this agent takes it, for a command the chat words
    /// Claude's way, like `/effort high`.
    func typed(_ message: String) -> String
    /// How long to wait after typing a message before pressing Return,
    /// in milliseconds.
    var returnDelay: Int { get }
    /// The choices in the agent's plan approval picker.
    func planApproval(in screen: String?) -> CompanionQuestion?
    /// True while the agent's own multiple-choice picker is on screen,
    /// for an agent that's watched: its hooks say what it asked, but not
    /// that it's waiting for the answer.
    func asksQuestion(in screen: String?) -> Bool
    /// The keys that answer the agent's multiple-choice picker.
    func answerSteps(questions: [CompanionQuestion], answers: [CompanionAnswer]) -> Result<[AnswerStep], AnswerProblem>
}

/// The model an agent's screen names, and the effort beside it.
public struct ScreenModel: Equatable, Sendable {
    /// As the chat names it, like "GPT-6.2 Sol".
    public var model: String
    /// Like "medium". Nil when the screen doesn't say.
    public var effort: String?

    public init(model: String, effort: String? = nil) {
        self.model = model
        self.effort = effort
    }
}

/// An agent's list of permission profiles, open in its terminal, or the
/// confirmation it asks before a riskier one takes effect.
public struct TerminalPermissionPicker: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let label: String
        public var detail: String?
        /// What picks it in the terminal.
        public let key: AgentKey

        public init(label: String, detail: String? = nil, key: AgentKey) {
            self.label = label
            self.detail = detail
            self.key = key
        }
    }
    public let title: String
    /// What a confirmation warns about.
    public let note: String?
    public let options: [Option]
    /// The profile the session has now, when the list marks one.
    public let current: Int?
    /// A confirmation's first option goes ahead and its last backs out.
    public let isConfirmation: Bool

    public init(title: String, note: String?, options: [Option], current: Int?, isConfirmation: Bool) {
        self.title = title
        self.note = note
        self.options = options
        self.current = current
        self.isConfirmation = isConfirmation
    }
}

/// One thing to do in an agent's picker: press a key, or type text.
public enum AnswerStep: Equatable, Sendable {
    case key(AgentKey)
    case text(String)
}

public struct AnswerProblem: Error, Equatable, Sendable {
    public let message: String

    public init(message: String) { self.message = message }
}

/// An allow-or-deny question read off an agent's screen. The keys come
/// with it, since an agent can use different ones for different questions.
public struct ScreenApproval: Equatable, Sendable {
    /// The agent's own words: "Run this command?"
    public var question: String
    public var allow: AgentKey
    public var deny: AgentKey

    public init(question: String, allow: AgentKey, deny: AgentKey) {
        self.question = question
        self.allow = allow
        self.deny = deny
    }
}

/// A question an agent asks in its terminal before a session starts, as
/// a card you can answer from the chat or another device.
public struct StartupPrompt: Sendable {
    /// How to pick one of the question's options.
    public struct Answer: Sendable {
        /// Keys that move to the option, when the cursor doesn't start on it.
        public var moves: [AgentKey]
        /// Words on the option's line, checked to be on the cursor's line
        /// after the moves and before confirming.
        public var picked: String?
        public var confirm: AgentKey

        public init(moves: [AgentKey] = [], picked: String? = nil, confirm: AgentKey = .returnKey) {
            self.moves = moves
            self.picked = picked
            self.confirm = confirm
        }
    }

    public var question: CompanionQuestion
    /// Why a message can't be sent yet, after the agent's name: "is
    /// asking whether to trust this folder".
    public var blocker: String
    /// One per option of the question, in order.
    public var answers: [Answer]
    /// The option that has the agent update itself and quit. Workbench
    /// starts it again once the update finishes.
    public var updates: Int?

    public init(question: CompanionQuestion, blocker: String, answers: [Answer], updates: Int? = nil) {
        self.question = question
        self.blocker = blocker
        self.answers = answers
        self.updates = updates
    }

    /// True when a screen shows the cursor on the line with these words.
    public static func cursorIsOn(_ words: String, in screen: String?) -> Bool {
        screen?.components(separatedBy: "\n").contains { line in
            (line.contains("❯") || line.contains("›") || line.hasPrefix("> ")) && line.contains(words)
        } ?? false
    }
}

public extension AgentTerminalDriver {
    func typed(_ message: String) -> String { message }
    func openPanel(in screen: String?) -> String? { nil }
    var returnDelay: Int { 200 }
    var marksWorkInTitle: Bool { true }
    var needsWatching: Bool { false }
    func approval(in screen: String?) -> ScreenApproval? { nil }
    func inputRequestPicksAccept(in screen: String?) -> Bool? { nil }
    func isOnScreen(_ screen: String?) -> Bool { true }
    func isIdle(in screen: String?) -> Bool { false }
    func asksQuestion(in screen: String?) -> Bool { false }
    func finishedUpdate(in screen: String) -> Bool { false }
    func modelStatus(in screen: String?) -> ScreenModel? { nil }
    var permissionPickerCommand: String? { nil }
    func permissionPicker(in screen: String?) -> TerminalPermissionPicker? { nil }
    func bypassesPermissions(arguments: [String]) -> Bool { false }
    func effectivePermissionMode(screenMode: PermissionMode, bypassing: Bool) -> PermissionMode { screenMode }
}
