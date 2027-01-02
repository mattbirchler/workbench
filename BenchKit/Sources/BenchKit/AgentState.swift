import Foundation

/// What Claude reports through Bench's hooks.
public enum AgentState: String, Sendable {
    case working, waiting, done
}

/// What a Claude tab is up to, from Bench's hooks. Feeds the Overview.
public struct AgentDetails: Equatable, Sendable {
    public init(state: AgentState? = nil,
                prompt: String? = nil,
                promptAt: Date? = nil,
                action: String? = nil,
                plainAction: String? = nil,
                command: String? = nil,
                toolName: String? = nil,
                question: String? = nil,
                questionAt: Date? = nil,
                questionKind: String? = nil,
                askedTool: AskedTool? = nil,
                summary: String? = nil,
                closing: String? = nil,
                stoppedAt: Date? = nil,
                transcriptPath: String? = nil,
                askedQuestions: [CompanionQuestion]? = nil,
                pendingQuestions: [CompanionQuestion]? = nil,
                toolAt: Date? = nil,
                compactAt: Date? = nil,
                compactedAt: Date? = nil,
                startModel: String? = nil,
                startedAt: Date? = nil,
                switchedModel: String? = nil,
                switchedEffort: String? = nil,
                switchedAt: Date? = nil) {
        self.state = state
        self.prompt = prompt
        self.promptAt = promptAt
        self.action = action
        self.plainAction = plainAction
        self.command = command
        self.toolName = toolName
        self.question = question
        self.questionAt = questionAt
        self.questionKind = questionKind
        self.askedTool = askedTool
        self.summary = summary
        self.closing = closing
        self.stoppedAt = stoppedAt
        self.transcriptPath = transcriptPath
        self.askedQuestions = askedQuestions
        self.pendingQuestions = pendingQuestions
        self.toolAt = toolAt
        self.compactAt = compactAt
        self.compactedAt = compactedAt
        self.startModel = startModel
        self.startedAt = startedAt
        self.switchedModel = switchedModel
        self.switchedEffort = switchedEffort
        self.switchedAt = switchedAt
    }

    public var state: AgentState?
    /// Your latest prompt, and when you sent it.
    public var prompt: String?
    public var promptAt: Date?
    /// The tool it's running or about to run, in words ("Editing Theme.swift"),
    /// and its raw name ("Edit").
    /// Shell commands read as the command itself here, so you can see what
    /// you're allowing; `plainAction` says the same in plain words.
    public var action: String?
    public var plainAction: String?
    /// The whole shell command, for the card that asks whether to run it.
    public var command: String?
    public var toolName: String?
    /// What kind of tool that is, if it's one of the known kinds.
    public var tool: ToolKind? { ToolKind(name: toolName) }
    /// Its permission question, while it waits ("Claude needs your permission to use Bash").
    public var question: String?
    public var questionAt: Date?
    /// "permission_prompt" for an allow-or-deny question.
    public var questionKind: String?
    /// The tool a permission event asked about, when the event says.
    public var askedTool: AskedTool?

    public struct AskedTool: Equatable, Sendable {
        public var name: String
        public var action: String
        public var plainAction: String?
        public var command: String?

        public init(name: String, action: String, plainAction: String? = nil, command: String? = nil) {
            self.name = name
            self.action = action
            self.plainAction = plainAction
            self.command = command
        }
    }
    /// What an MCP server asked you in the middle of a tool call, and when.
    /// Its hook's file goes away once it's answered.
    public var inputRequest: InputRequest?
    public var inputRequestAt: Date?

    public struct InputRequest: Equatable, Sendable {
        /// The server, as Claude Code names it: "claude.ai Railway".
        public var server: String
        /// The server's own words: "Permanently delete volume…?"
        public var message: String
        /// True when there's nothing to fill in, only Accept or Decline.
        public var isYesOrNo: Bool

        public init(server: String, message: String, isYesOrNo: Bool) {
            self.server = server
            self.message = message
            self.isYesOrNo = isYesOrNo
        }

        /// From an Elicitation hook event, or nil if it isn't one.
        public init?(event json: [String: Any]) {
            guard let message = json["message"] as? String, !message.isEmpty else { return nil }
            let fields = (json["requested_schema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
            self.init(server: json["mcp_server_name"] as? String ?? "", message: message,
                      isYesOrNo: (json["mode"] as? String ?? "form") == "form" && fields.isEmpty)
        }

        /// The question as the chat and a notification put it.
        public var question: String { server.isEmpty ? message : "\(server) asks: \(message)" }
    }

    /// That request, while it's the thing on screen. One left over from
    /// before your latest prompt, a stop or a restart doesn't count, and
    /// neither does one that a permission question came after.
    public var pendingInputRequest: InputRequest? {
        guard state == .waiting, let inputRequest, let at = inputRequestAt else { return nil }
        guard ![promptAt, stoppedAt, startedAt].compactMap({ $0 }).contains(where: { $0 > at }) else { return nil }
        if questionKind == "permission_prompt", let questionAt, questionAt > at { return nil }
        return inputRequest
    }

    /// The start of its final message in plain words, once it stops.
    public var summary: String?
    /// More of that message as it was written, Markdown and line breaks
    /// kept, for places that draw it. nil when `summary` is a recap.
    public var closing: String?
    public var stoppedAt: Date?
    /// The session's transcript, from whichever hook reported last.
    public var transcriptPath: String?
    /// The questions of its last AskUserQuestion call, and when it was made.
    public var askedQuestions: [CompanionQuestion]?
    /// The oldest AskUserQuestion call not answered yet, when Claude made
    /// several at once. That's the one on screen; `askedQuestions` holds
    /// the newest.
    public var pendingQuestions: [CompanionQuestion]?
    public var toolAt: Date?
    /// When Claude Code last started and finished compacting.
    public var compactAt: Date?
    public var compactedAt: Date?
    /// Why it compacted: "auto" when Claude Code decided to by itself,
    /// "manual" for a /compact.
    public var compactTrigger: String?
    /// The model the session started with, like "claude-opus-5-5". Missing
    /// when it resumed an older conversation.
    public var startModel: String?
    /// When Claude Code last started or resumed in the tab.
    public var startedAt: Date?
    /// The model Claude last switched to, like "claude-fable-5-1", from
    /// the PostModelSwitch hook. Newer than anything in the transcript.
    public var switchedModel: String?
    /// The effort level reported alongside a model switch, and when.
    public var switchedEffort: String?
    public var switchedAt: Date?

    /// The multiple-choice questions on screen, while it waits on them.
    public var questions: [CompanionQuestion]? {
        guard state == .waiting, tool == .question, let asked = pendingQuestions ?? askedQuestions, !asked.isEmpty else { return nil }
        return asked
    }

    /// True between compacting starting and finishing. Anything Claude
    /// does afterward also means it's over, in case the finish was missed.
    public var isCompacting: Bool {
        guard let compactAt else { return false }
        let later = [compactedAt, toolAt, stoppedAt, questionAt].compactMap { $0 }
        return !later.contains { $0 >= compactAt } && Date().timeIntervalSince(compactAt) < 15 * 60
    }

    /// True when all that has happened since `start` is Claude Code
    /// compacting by itself, which it does to a session that has been open
    /// a while with nobody using it. The terminal looks as busy as it does
    /// during a turn, but nothing got done. A compaction in the middle of a
    /// turn doesn't count, and neither does a /compact you asked for.
    public func onlyCompacted(since start: Date) -> Bool {
        guard state != .working, state != .waiting, compactTrigger == "auto",
              let compacted = [compactAt, compactedAt].compactMap({ $0 }).max(),
              // The hook can run a moment before the terminal looks busy.
              compacted >= start.addingTimeInterval(-5) else { return false }
        let turn = [promptAt, toolAt, questionAt, stoppedAt].compactMap { $0 }.max() ?? .distantPast
        return turn < start && turn < compacted
    }

    /// True while that's what it's doing. Something that's still going a few
    /// seconds after compacting ended is work.
    public func isOnlyCompacting(since start: Date, now: Date = Date()) -> Bool {
        guard onlyCompacted(since: start) else { return false }
        guard let compactedAt, compactedAt >= compactAt ?? .distantPast else { return true }
        return now.timeIntervalSince(compactedAt) < 3
    }

    /// True for a moment after the terminal starts looking busy with no
    /// prompt sent. A turn says so right away, and a compaction takes a
    /// little longer to say what it is, so this holds off calling it work.
    public func mayBeCompacting(since start: Date, now: Date = Date()) -> Bool {
        guard state == .done, now.timeIntervalSince(start) < 1.5 else { return false }
        return ([promptAt, toolAt, questionAt, stoppedAt].compactMap { $0 }.max() ?? .distantPast) < start
    }

    /// True when Claude is asking to run a tool, where Return means "Yes"
    /// and Escape means "No". Its multiple-choice questions and plan
    /// approvals use the same keys for other things, so they're left out.
    public var isAllowOrDeny: Bool {
        guard state == .waiting else { return false }
        // An MCP server's Accept or Decline is answered the same way.
        if let request = pendingInputRequest { return request.isYesOrNo }
        if let questionKind, questionKind != "permission_prompt" { return false }
        return tool != .question && tool != .planApproval
    }
}

/// Reads what the agents' hooks left in a state folder (see `AgentHookCommands`):
/// one word per tab for its state, and the JSON of the latest prompt, tool,
/// question and stop beside it.
public struct AgentStateFiles {
    /// Final-message summaries by transcript path and stop time, so a
    /// transcript is only read once per finish.
    private var summaryCache: [String: (start: String, closing: String)] = [:]

    /// What a hook file said, kept until the file changes. Every hook
    /// event used to read and parse every tab's files again; now only the
    /// files that changed are.
    private struct CachedFile {
        var modified: Date?
        var size: Int?
        var text: String?
        var json: [String: Any]?
        /// A tool file's wording, worked out once.
        var tool: ToolWords?
    }
    private struct ToolWords {
        var action: String
        var plainAction: String
        var command: String?
        var questions: [CompanionQuestion]?
    }
    private var cache: [String: CachedFile] = [:]
    /// Tabs to count as changed on the next read, though no file did.
    private var rereads: Set<UUID> = []

    public init() {}

    /// Counts a tab as changed on the next read, though none of its files did.
    public mutating func reread(_ id: UUID) { rereads.insert(id) }

    /// What a read found.
    public struct Reading {
        /// Every tab's details.
        public var details: [UUID: AgentDetails]
        /// The tabs whose files changed since the last read (all of them,
        /// the first time).
        public var changed: Set<UUID>
        /// The tabs that just finished compacting. Their transcripts are
        /// worth reading once more a moment later (see `reread`).
        public var compacted: Set<UUID>
    }

    /// The PreToolUse hook saves everything Claude passes to a tool,
    /// including whole file contents for edits and writes. Bench only needs
    /// a short description, so it rewrites the file keeping short strings.
    /// Only rewrites when that changes something, so it can't loop.
    /// How much of a shell command is kept. Long enough for any command
    /// someone would read before allowing it.
    private static let commandLimit = 8000

    private static func trimToolFile(_ file: URL, json: [String: Any]) {
        let limit = 500
        let input = json["tool_input"] as? [String: Any] ?? [:]
        var kept: [String: String] = [:]
        let bulky: Set<String> = ["content", "old_string", "new_string", "new_source"]
        for (key, value) in input where !bulky.contains(key) {
            // A command is shown whole before you allow it, so it keeps
            // far more than a description needs.
            if let text = value as? String { kept[key] = String(text.prefix(key == "command" ? commandLimit : limit)) }
        }
        // Questions are small and the phone needs all of them to answer.
        let questions = ToolKind(name: json["tool_name"] as? String) == .question ? input["questions"] : nil
        var trimmedInput: [String: Any] = kept
        if let questions { trimmedInput["questions"] = questions }
        var trimmed: [String: Any] = ["tool_input": trimmedInput]
        for key in ["tool_name", "transcript_path", "session_id", "hook_event_name"] {
            if let value = json[key] { trimmed[key] = value }
        }
        guard kept.count + (questions == nil ? 0 : 1) != input.count || input.keys.contains(where: bulky.contains) || trimmed.count != json.count
            || kept.contains(where: { (input[$0.key] as? String)?.count != $0.value.count }),
              let data = try? JSONSerialization.data(withJSONObject: trimmed) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Every tab's state and details, from the files in a state folder,
    /// reading only the files that changed since the last call.
    ///
    /// `event` puts another agent's hook events into the shape Claude
    /// Code's have. `message` gives an agent's final message from its
    /// transcript; it's asked once per stop. `fresh` gives a recap of the
    /// whole turn when there is one, which is used instead.
    public mutating func read(folder: URL, event normalize: ([String: Any]) -> [String: Any] = { $0 },
                              fresh: (_ transcript: String, _ stoppedAt: Date?) -> String? = { _, _ in nil },
                              message: (_ transcript: String) -> String?) -> Reading {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        var all: [UUID: AgentDetails] = [:]
        var changed = rereads
        rereads = []
        var compacted: Set<UUID> = []
        var seen: Set<String> = []
        // After /clear the transcript changes, so use the newest file's path.
        var transcriptDates: [UUID: Date] = [:]
        // Unanswered AskUserQuestion calls, and when each was made.
        var asks: [UUID: [(at: Date, questions: [CompanionQuestion])]] = [:]
        for file in files {
            let name = file.lastPathComponent
            guard let id = UUID(uuidString: String(name.prefix(36))) else { continue }
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modified = values?.contentModificationDate
            seen.insert(name)
            var cached = cache[name]
            let fileChanged = cached == nil || cached?.modified != modified || cached?.size != values?.fileSize
            if fileChanged {
                cached = CachedFile(modified: modified, size: values?.fileSize)
                if name.count == 36 {
                    cached?.text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                } else if name.hasSuffix(".json") {
                    cached?.json = Self.json(file).map(normalize)
                }
                changed.insert(id)
            }
            var details = all[id] ?? AgentDetails()
            if name.count == 36 {
                details.state = AgentState(rawValue: (cached?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            } else if name.hasSuffix(".json"), let json = cached?.json {
                if let path = json["transcript_path"] as? String {
                    let newest = transcriptDates[id].map { (modified ?? .distantPast) >= $0 } ?? true
                    if newest {
                        details.transcriptPath = path
                        transcriptDates[id] = modified ?? .distantPast
                    }
                }
                let event = name.dropFirst(37).dropLast(5)
                if event.hasPrefix("ask-") {
                    if let questions = Self.questions(in: json) {
                        asks[id, default: []].append((modified ?? .distantPast, questions))
                    }
                }
                switch event {
                case "prompt":
                    details.prompt = (json["prompt"] as? String).map(Self.oneLine)
                    details.promptAt = modified
                case "tool":
                    if cached?.tool == nil {
                        // Only a changed file is trimmed; a trimmed one reads back once.
                        Self.trimToolFile(file, json: json)
                        let tool = json["tool_name"] as? String ?? "", input = json["tool_input"] as? [String: Any] ?? [:]
                        cached?.tool = ToolWords(
                            action: ToolWording.literal(tool: tool, input: input),
                            plainAction: ToolWording.describe(tool: tool, input: input),
                            command: ToolKind(name: tool) == .shell ? (input["command"] as? String).map { String($0.prefix(Self.commandLimit)) } : nil,
                            questions: Self.questions(in: json))
                    }
                    details.toolName = json["tool_name"] as? String
                    details.toolAt = modified
                    details.askedQuestions = cached?.tool?.questions
                    details.action = cached?.tool?.action
                    details.command = cached?.tool?.command
                    details.plainAction = cached?.tool?.plainAction
                case "question":
                    // An agent that asks through a permission event of its
                    // own says what it wants in the tool's description.
                    details.question = json["message"] as? String
                        ?? (json["tool_input"] as? [String: Any])?["description"] as? String
                    details.questionAt = modified
                    details.questionKind = json["notification_type"] as? String
                    // Such an event names the tool itself. The last tool
                    // started may be another one, run alongside it.
                    if let tool = json["tool_name"] as? String, let input = json["tool_input"] as? [String: Any] {
                        details.askedTool = AgentDetails.AskedTool(
                            name: tool, action: ToolWording.literal(tool: tool, input: input), plainAction: ToolWording.describe(tool: tool, input: input),
                            command: ToolKind(name: tool) == .shell ? (input["command"] as? String).map { String($0.prefix(Self.commandLimit)) } : nil)
                    }
                case "input":
                    details.inputRequest = AgentDetails.InputRequest(event: json)
                    details.inputRequestAt = modified
                case "compact":
                    details.compactAt = modified
                    details.compactTrigger = json["trigger"] as? String
                case "compacted":
                    details.compactedAt = modified
                    if fileChanged { compacted.insert(id) }
                case "start":
                    details.startModel = json["model"] as? String
                    details.startedAt = modified
                case "model":
                    details.switchedModel = json["to_model"] as? String
                    details.switchedEffort = json["effort"] as? String
                    details.switchedAt = modified
                case "stop":
                    details.stoppedAt = modified
                    if let path = json["transcript_path"] as? String {
                        let key = "\(path)@\(modified?.timeIntervalSince1970 ?? 0)"
                        if summaryCache[key] == nil {
                            // Claude Code says what the final message was
                            // when it stops. Its transcript may not have
                            // that line yet, and reading it then gave the
                            // turn before's reply, which was then kept.
                            let said = (json["last_assistant_message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                            let message = said ?? message(path) ?? ""
                            summaryCache[key] = (MarkdownPlain.line(message, limit: 220), Self.closing(of: message))
                        }
                        // A recap of the whole turn when there is one, or
                        // else how Claude's final message starts.
                        if let recap = fresh(path, modified) {
                            details.summary = recap
                        } else if let said = summaryCache[key], !said.start.isEmpty {
                            details.summary = said.start
                            details.closing = said.closing
                        }
                    }
                default:
                    break
                }
            }
            all[id] = details
            cache[name] = cached
        }
        // Tabs whose files went away changed too.
        for name in cache.keys where !seen.contains(name) {
            cache[name] = nil
            if let id = UUID(uuidString: String(name.prefix(36))) { changed.insert(id) }
        }
        // The terminal shows Claude's questions in the order it asked them.
        // One saved before your latest prompt is left over from a turn
        // that ended without answering it.
        for (id, list) in asks {
            let promptAt = all[id]?.promptAt ?? .distantPast
            all[id]?.pendingQuestions = list.filter { $0.at >= promptAt }.min { $0.at < $1.at }?.questions
        }
        // Pickers don't send a Notification with words of their own (a
        // generic "needs your permission" can follow a few seconds later).
        for (id, details) in all where details.state == .waiting {
            if let asked = details.askedTool {
                all[id]?.toolName = asked.name
                all[id]?.action = asked.action
                all[id]?.command = asked.command
                all[id]?.plainAction = asked.plainAction
            }
            if let request = details.pendingInputRequest {
                all[id]?.question = request.question
            } else if let questions = details.questions {
                all[id]?.question = questions.count == 1 ? questions[0].question : "There are \(questions.count) questions for you."
            } else if details.tool == .planApproval {
                all[id]?.question = CompanionQuestion.planApprovalText
            }
        }
        return Reading(details: all, changed: changed, compacted: compacted)
    }

    private static func json(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// AskUserQuestion's questions, from its PreToolUse event.
    private static func questions(in json: [String: Any]) -> [CompanionQuestion]? {
        guard ToolKind(name: json["tool_name"] as? String) == .question,
              let input = json["tool_input"] as? [String: Any],
              let list = input["questions"] as? [[String: Any]] else { return nil }
        return list.compactMap { item in
            guard let question = item["question"] as? String else { return nil }
            let options = (item["options"] as? [[String: Any]] ?? []).compactMap { option -> CompanionQuestion.Option? in
                guard let label = option["label"] as? String else { return nil }
                return CompanionQuestion.Option(label: label, description: option["description"] as? String,
                                               preview: option["preview"] as? String)
            }
            return CompanionQuestion(question: question, header: item["header"] as? String, options: options,
                                     multiSelect: item["multiSelect"] as? Bool ?? false)
        }
    }

    public static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// The opening of a message with its Markdown whole: more than the few
    /// lines anything shows, so what's drawn is cut by the view instead.
    public static func closing(of message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 1200 ? String(trimmed.prefix(1199)) + "…" : trimmed
    }
}
