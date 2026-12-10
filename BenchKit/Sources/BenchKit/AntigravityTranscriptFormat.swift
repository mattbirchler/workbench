import Foundation

/// The Antigravity CLI's conversations.
///
/// `agy` writes a conversation as lines of JSON, one per step, each with
/// a `step_index` and a `type`: `USER_INPUT` for a message of yours,
/// `PLANNER_RESPONSE` for what the model said and the tools it called,
/// and `GENERIC` for a tool's result. They're turned into the same
/// messages Claude's sessions are, with Claude's names for the tools
/// (`ToolKind`), so nothing after this point knows which agent wrote the
/// file.
///
/// A result doesn't name the call it answers. Results follow their calls
/// in order, one step each, so a call's id is made from the step its
/// result will be: the calls of step 5 are answered by steps 6, 7 and so
/// on. That keeps each line readable on its own, with nothing remembered
/// from the line before.
///
/// Read from `agy` 1.5.27. It keeps two copies of a conversation, and
/// both are read: `transcript_full.jsonl` has a call's arguments as they
/// are, and `transcript.jsonl` has each one as JSON inside a string.
public struct AntigravityTranscriptFormat: TranscriptFormat {
    public init() {}

    public func messages(in line: Data, options: TranscriptParser.Options) -> [TranscriptMessage] {
        guard line.range(of: Data(#""step_index""#.utf8)) != nil,
              let step = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let index = (step["step_index"] as? NSNumber)?.intValue else { return [] }
        let at = (step["created_at"] as? String).flatMap(Self.date)
        let content = step["content"] as? String ?? ""
        switch step["type"] as? String {
        case "USER_INPUT":
            let text = Self.request(in: content)
            return text.isEmpty ? [] : [TranscriptMessage(id: Self.id(index), role: .user, text: text, at: at)]
        case "PLANNER_RESPONSE":
            var messages: [TranscriptMessage] = []
            let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { messages.append(TranscriptMessage(id: Self.id(index), role: .assistant, text: text, at: at)) }
            let calls = step["tool_calls"] as? [[String: Any]] ?? []
            for (offset, call) in calls.enumerated() {
                guard let name = call["name"] as? String else { continue }
                messages.append(Self.call(name, arguments: Self.arguments(call["args"]), id: Self.callID(resultStep: index + 1 + offset), at: at))
            }
            return messages
        case "GENERIC":
            guard options.keepsResults else { return [] }
            return [Self.result(content, status: step["status"] as? String ?? "", of: Self.callID(resultStep: index), at: at)]
        case "ERROR_MESSAGE":
            let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [TranscriptMessage(id: Self.id(index), role: .system, text: ToolWording.oneLine(text), at: at)]
        default:
            // Notes from the system to the model, and anything a later agy adds.
            return []
        }
    }

    static func id(_ step: Int) -> String { "step-\(step)" }
    static func callID(resultStep: Int) -> String { "step-\(resultStep)/call" }

    /// Your words in a `USER_INPUT` step. `agy` wraps them in
    /// `<USER_REQUEST>` and adds notes for the model after them (the
    /// time, a changed setting).
    public static func request(in content: String) -> String {
        guard let open = content.range(of: "<USER_REQUEST>") else {
            return content.contains("<ADDITIONAL_METADATA>") ? "" : content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let rest = content[open.upperBound...]
        let end = rest.range(of: "</USER_REQUEST>", options: .backwards)?.lowerBound ?? rest.endIndex
        return rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Tool calls

    /// A call's arguments, with any that were written as JSON inside a
    /// string read back out.
    public static func arguments(_ raw: Any?) -> [String: Any] {
        guard let raw = raw as? [String: Any] else { return [:] }
        return raw.mapValues { value in
            guard let text = value as? String, let first = text.first, "\"[{-0123456789tfn".contains(first),
                  let inner = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed),
                  !(inner is NSNull) else { return value }
            return inner
        }
    }

    /// One of `agy`'s tool calls under Claude's name for that kind of
    /// tool, with its arguments under Claude's names. A tool with no
    /// counterpart keeps its own name and arguments. Hook events are put
    /// through this too, so a tab's status and the chat agree.
    public static func claudeShaped(tool: String, arguments: [String: Any]) -> (name: String, input: [String: Any]) {
        func text(_ key: String) -> String { arguments[key] as? String ?? "" }
        switch tool {
        case "run_command":
            var input: [String: Any] = ["command": text("CommandLine")]
            if !text("toolSummary").isEmpty { input["description"] = text("toolSummary") }
            return (ToolKind.shell.name, input)
        case "read_file": return (ToolKind.read.name, ["file_path": text("Path")])
        case "edit_file": return (ToolKind.edit.name, ["file_path": text("Path"), "old_string": text("Target"), "new_string": text("Replacement")])
        case "write_file": return (ToolKind.write.name, ["file_path": text("Path"), "content": text("Content")])
        case "search_web": return (ToolKind.webSearch.name, ["query": arguments["Query"] as? String ?? text("query")])
        case "invoke_subagent": return (ToolKind.agent.name, ["description": text("toolSummary")])
        case "update_steps": return (ToolKind.checklist.name, ["todos": todos(from: arguments["steps"])])
        case "ask_question": return (ToolKind.question.name, ["questions": questions(from: arguments["questions"])])
        default: return (tool, arguments)
        }
    }

    /// `update_steps` sends the whole list each time, as Claude's
    /// TodoWrite does: `{"steps": [{"title", "status"}]}`, with a status
    /// of pending, in_progress, done, skipped or failed. Skipped and failed
    /// steps are finished, so they count as done.
    private static func todos(from steps: Any?) -> [[String: Any]] {
        (steps as? [[String: Any]] ?? []).compactMap { step in
            guard let title = step["title"] as? String, !title.isEmpty else { return nil }
            let status = switch step["status"] as? String {
            case "in_progress": "in_progress"
            case "done", "skipped", "failed": "completed"
            default: "pending"
            }
            return ["content": title, "status": status]
        }
    }

    /// `ask_question` asks one or more questions at once:
    /// `{"questions": [{"question", "options": [String], "is_multi_select"}]}`.
    /// Its picker always ends with a "Write-in..." choice of its own.
    private static func questions(from list: Any?) -> [[String: Any]] {
        (list as? [[String: Any]] ?? []).compactMap { item in
            guard let question = item["question"] as? String, !question.isEmpty else { return nil }
            let options = (item["options"] as? [Any] ?? []).compactMap { $0 as? String }.map { ["label": $0] }
            return ["question": question, "options": options, "multiSelect": item["is_multi_select"] as? Bool ?? false]
        }
    }

    private static func call(_ name: String, arguments: [String: Any], id: String, at: Date?) -> TranscriptMessage {
        let (tool, input) = claudeShaped(tool: name, arguments: arguments)
        guard let kind = ToolKind(name: tool) else {
            // A tool of agy's own: its one-line summary of the call, or its name.
            let summary = (arguments["toolSummary"] as? String).map(ToolWording.oneLine) ?? ""
            return TranscriptMessage(id: id, role: .tool, text: summary.isEmpty ? ToolWording.literal(tool: name, input: [:]) : summary,
                                     toolName: name, at: at, toolUseID: id)
        }
        let asked = (input["questions"] as? [[String: Any]])?.compactMap { $0["question"] as? String }.joined(separator: "\n")
        let detail = input["command"] as? String ?? input["file_path"] as? String ?? input["query"] as? String ?? asked
        var step = TranscriptMessage(id: id, role: .tool, text: ToolWording.describe(tool: kind.name, input: input),
                                     detail: detail.flatMap { $0.isEmpty ? nil : $0 }, toolName: kind.name, at: at, toolUseID: id)
        step.edit = ToolEdit.from(tool: kind.name, input: input)
        return step
    }

    // MARK: Results

    /// True for a step that didn't run because you said no: canceled with
    /// Escape, or turned down with the question's "No". Either way `agy`
    /// stops there and waits to hear what to do instead.
    public static func wasDenied(_ step: [String: Any]) -> Bool {
        switch step["status"] as? String {
        case "CANCELED": return true
        case "ERROR": return (step["error"] as? String ?? step["content"] as? String ?? "").contains("user denied permission")
        default: return false
        }
    }

    /// A result as the chat keeps one: its last lines, each cut to a
    /// width. `agy` starts every result with when it ran, and a command's
    /// with how it exited. A step's status is `DONE`, `ERROR`, `CANCELED`,
    /// or `RUNNING` for a command left going in the background.
    private static func result(_ content: String, status: String, of call: String, at: Date?) -> TranscriptMessage {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        lines.removeAll { $0.hasPrefix("Created At: ") || $0.hasPrefix("Completed At: ") }
        var failed = status == "CANCELED" || status == "ERROR"
        if let first = lines.first, let match = first.wholeMatch(of: #/Command exited with code (-?\d+)\./#) {
            failed = failed || match.1 != "0"
            lines.removeFirst()
            lines = Array(lines.drop { $0.isEmpty })
            if lines.first == "Command output:" { lines.removeFirst() }
        }
        var text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // The rest of these is written for the model, not for you.
        if status == "CANCELED", text == "Step was canceled" {
            text = "Canceled"
        } else if status == "ERROR", text.contains("user denied permission") {
            text = "Denied"
        } else if status == "RUNNING", text.hasPrefix("Tool is running as a background task") {
            text = "Running in the background"
        } else if let answers = answers(in: text) {
            text = answers
        } else if status == "ERROR", let range = text.range(of: "Encountered error in step execution: "), range.lowerBound == text.startIndex {
            text.removeSubrange(range)
        }
        var kept = text.components(separatedBy: "\n")
        if kept.count > 12 { kept = Array(kept.suffix(12)) }
        let shown = kept.map { $0.count > 240 ? String($0.prefix(239)) + "…" : $0 }.joined(separator: "\n")
        return TranscriptMessage(id: "\(call)/result0", role: .tool, text: shown, at: at, resultOf: call, isError: failed)
    }

    /// The result of `ask_question`: a line per question, "A1: Teal",
    /// "A2: Apple, Cherry", or "A2: User Skipped" for one you skipped.
    /// Nil for anything else.
    static func answers(in text: String) -> String? {
        // A question that waited on you says how long, too.
        let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("Duration: ") }
        let found = lines.compactMap { $0.wholeMatch(of: #/A(\d+): (.*)/#) }
        guard !found.isEmpty, found.count == lines.count else { return nil }
        return found.map { match in
            let answer = match.2 == "User Skipped" ? "Skipped" : String(match.2)
            return found.count == 1 ? answer : "\(match.1). \(answer)"
        }.joined(separator: "\n")
    }

    /// When a step was written: "2026-12-10T01:08:40Z".
    public static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
