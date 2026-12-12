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
            if text.trimmingCharacters(in: .whitespacesAndNewlines) == "/compact" { return [] }
            let images = Self.mediaImages(in: step, id: Self.id(index))
            guard !text.isEmpty || !images.isEmpty else { return [] }
            return [TranscriptMessage(id: Self.id(index), role: .user, text: text, at: at, images: images)]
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
            var messages: [TranscriptMessage] = []
            if options.keepsResults {
                messages.append(Self.result(content, status: step["status"] as? String ?? "", of: Self.callID(resultStep: index), at: at))
            }
            let images = Self.mediaImages(in: step, id: "\(Self.id(index))/media")
            if !images.isEmpty {
                messages.append(TranscriptMessage(id: "\(Self.id(index))/image", role: .image,
                                                  text: images.count == 1 ? "Antigravity looked at this" : "Antigravity looked at these",
                                                  at: at, images: images))
            }
            return messages
        case "CHECKPOINT":
            return [TranscriptMessage(id: Self.id(index), role: .system, text: "Conversation compacted",
                                      detail: "Antigravity summarized the earlier messages to make room. It still knows what you were working on.",
                                      at: at)]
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
        case "edit_file":
            if let edits = arguments["Edits"] as? [[String: Any]], !edits.isEmpty {
                let mapped: [[String: Any]] = edits.map { item in
                    ["old_string": item["Target"] as? String ?? "", "new_string": item["Replacement"] as? String ?? ""]
                }
                return ("MultiEdit", ["file_path": text("Path"), "edits": mapped])
            }
            return (ToolKind.edit.name, ["file_path": text("Path"), "old_string": text("Target"), "new_string": text("Replacement")])
        case "write_file":
            var input: [String: Any] = ["file_path": text("Path"), "content": text("Content")]
            if arguments["Append"] as? Bool == true { input["append"] = true }
            return (ToolKind.write.name, input)
        case "search_web": return (ToolKind.webSearch.name, ["query": arguments["Query"] as? String ?? text("query")])
        case "invoke_subagent":
            var input: [String: Any] = [:]
            let role = text("Role").trimmingCharacters(in: .whitespacesAndNewlines)
            let typeName = text("TypeName").trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = text("Prompt").trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = text("toolSummary").trimmingCharacters(in: .whitespacesAndNewlines)
            let description: String
            if !role.isEmpty {
                description = role
            } else if !summary.isEmpty {
                description = summary
            } else if !prompt.isEmpty {
                description = String(ToolWording.oneLine(prompt).prefix(80))
            } else {
                description = typeName
            }
            input["description"] = description
            if !typeName.isEmpty { input["subagent_type"] = typeName }
            if !prompt.isEmpty { input["prompt"] = prompt }
            return (ToolKind.agent.name, input)
        case "update_steps": return (ToolKind.checklist.name, ["todos": todos(from: arguments["steps"])])
        case "ask_question": return (ToolKind.question.name, ["questions": questions(from: arguments["questions"])])
        default: return (tool, arguments)
        }
    }

    /// True for a file inside Antigravity's own conversation brain directory
    /// (artifacts, scratch files), rather than the user's project workspace.
    public static func isArtifactPath(_ path: String?) -> Bool {
        guard let path else { return false }
        return path.contains("/.gemini/antigravity-cli/brain/") || path.contains("/.gemini/antigravity/brain/")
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
            let (label, detail) = nativeTool(name, arguments: arguments)
            return TranscriptMessage(id: id, role: .tool, text: label, detail: detail, toolName: name, at: at, toolUseID: id)
        }
        let asked = (input["questions"] as? [[String: Any]])?.compactMap { $0["question"] as? String }.joined(separator: "\n")
        let detail = input["command"] as? String ?? input["file_path"] as? String ?? input["query"] as? String
            ?? input["prompt"] as? String ?? asked
        var step = TranscriptMessage(id: id, role: .tool, text: ToolWording.describe(tool: tool, input: input),
                                     detail: detail.flatMap { $0.isEmpty ? nil : $0 }, toolName: kind.name, at: at, toolUseID: id)
        step.edit = ToolEdit.from(tool: tool, input: input)
        if input["append"] as? Bool == true { step.edit?.isNewFile = false }
        if kind == .agent {
            let desc = (input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Subagent"
            step.agent = AgentCall(description: desc, type: input["subagent_type"] as? String, background: true)
        }
        if kind == .write,
           let meta = arguments["ArtifactMetadata"] as? [String: Any], meta["UserFacing"] as? Bool == true,
           let path = input["file_path"] as? String, path.hasSuffix(".md"),
           let content = input["content"] as? String {
            step.plan = PlanText.clipped(content)
        }
        return step
    }

    /// Plain wording for Antigravity tools that have no Claude Code equivalent.
    private static func nativeTool(_ name: String, arguments: [String: Any]) -> (label: String, detail: String?) {
        func str(_ key: String) -> String { (arguments[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func nonEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }
        let summary = (arguments["toolSummary"] as? String).map(ToolWording.oneLine) ?? ""
        switch name {
        case "manage_task":
            let action = str("Action").lowercased()
            let label = switch action {
            case "list": "Listing background tasks"
            case "kill": "Stopping a background task"
            case "send_input": "Sending input to a background task"
            default: "Checking a background task"
            }
            return (label, nonEmpty(str("TaskId")))
        case "send_message":
            return ("Messaging another agent", nonEmpty(str("Message")))
        case "define_subagent":
            let agentName = str("Name").isEmpty ? str("name") : str("Name")
            let desc = str("Description").isEmpty ? str("description") : str("Description")
            return (agentName.isEmpty ? "Defining a subagent" : "Defining subagent \(agentName)", nonEmpty(desc))
        case "manage_subagents":
            let action = str("Action").lowercased()
            return (action.hasPrefix("kill") ? "Stopping subagents" : "Listing subagents", nil)
        case "schedule":
            let label = str("CronExpression").isEmpty ? "Scheduling a timer" : "Scheduling a recurring task"
            return (label, nonEmpty(str("Prompt")))
        case "call_mcp_tool":
            let tool = str("ToolName")
            let server = str("ServerName")
            return (tool.isEmpty ? "Using an MCP tool" : "Using \(tool)", nonEmpty(server))
        case "list_resources":
            let server = str("ServerName")
            return (server.isEmpty ? "Listing resources" : "Listing resources from \(server)", nil)
        case "read_resource":
            return ("Reading a resource", nonEmpty(str("Uri")))
        case "generate_image":
            return ("Generating an image", nonEmpty(str("Prompt")))
        case "run_workflow":
            let desc = str("Description")
            return (desc.isEmpty ? "Running a workflow" : desc, nonEmpty(str("ScriptPath")))
        case "swarm":
            let action = str("action")
            let label = switch action {
            case "add": "Adding a swarm worker"
            case "kill": "Stopping a swarm worker"
            case "title": "Naming the swarm"
            case "status": "Checking swarm status"
            default: "Managing the swarm"
            }
            return (label, nonEmpty(str("brief")) ?? nonEmpty(str("name")) ?? nonEmpty(str("title")))
        default:
            if !summary.isEmpty { return (summary, nil) }
            if name.hasPrefix("mcp_") { return ("Using \(name.dropFirst(4))", nil) }
            return (ToolWording.literal(tool: name, input: [:]), nil)
        }
    }

    /// Loads local image attachments saved in a step's `media` array.
    private static func mediaImages(in step: [String: Any], id: String) -> [TranscriptImage] {
        guard let media = step["media"] as? [[String: Any]], !media.isEmpty else { return [] }
        let maxBytes = 10 * 1024 * 1024
        var result: [TranscriptImage] = []
        for (offset, item) in media.enumerated() {
            guard let mime = item["mime_type"] as? String, mime.hasPrefix("image/"),
                  let uri = item["uri"] as? String, let url = URL(string: uri), url.isFileURL else { continue }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attrs[.size] as? NSNumber)?.intValue, size > 0, size <= maxBytes,
                  let data = try? Data(contentsOf: url) else { continue }
            result.append(TranscriptImage(id: "\(id)/\(offset)", mediaType: mime, data: data))
        }
        return result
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
        } else if text.hasPrefix("Created the following subagent:") {
            text = "Started subagent"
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
