import BenchKit
import Foundation

/// Antigravity run out of sight: `agy -p`, and `agy usage`.
///
/// `agy` has no way to ask about a copy of a conversation (`-p -r` adds
/// to the real one, and `/btw` only works in its terminal), so its
/// catalog has no side questions.
nonisolated struct AntigravityBackground: AgentBackground {
    var agent: AgentID { .antigravity }
    var program: String { "agy" }

    /// A question answered from what it's given. `agy -p` takes its
    /// prompt as an argument, which is too small for a long turn, so the
    /// question goes in on standard input as one line of its stream
    /// format, with the instructions ahead of it. Nothing can ask for
    /// permission here, so `agy` turns down any command or edit itself.
    ///
    /// `agy` saves every conversation: `forgetOneShot` removes this one.
    func oneShot(instructions: String, model: BackgroundModel, profile: ClaudeProfile) -> BackgroundCommand {
        var arguments = ["-p=", "--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands"]
        switch model {
        case .small: if let small = AntigravityModelList.small { arguments += ["--model", small, "--effort", "low"] }
        case .named(let alias): arguments += ["--model", alias]
        }
        return BackgroundCommand(arguments: arguments, input: { question in Self.streamInput(instructions + "\n\n" + question) })
    }

    /// `{"event":"user","message":{"content":…}}` and a newline.
    static func streamInput(_ text: String) -> String {
        let message: [String: Any] = ["event": "user", "message": ["content": text]]
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// `agy` prints a line of JSON per event. `init` names the model, and
    /// `result` is the reply:
    /// `{"conversation_id": …, "status": "SUCCESS", "response": …, "usage": {…}}`.
    /// `--output-format json` prints that last object alone.
    func oneShotReply(in output: String) -> BackgroundReply? {
        var model: String?
        var result: [String: Any]?
        for event in Self.events(in: output) {
            switch event["event"] as? String {
            case "init": model = (event["init"] as? [String: Any])?["model"] as? String
            case "result": result = event["result"] as? [String: Any]
            case nil where event["status"] != nil: result = event
            default: break
            }
        }
        guard let result, let status = result["status"] as? String else { return nil }
        let text = (result["response"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return BackgroundReply(text: text, isError: status != "SUCCESS", model: model ?? AntigravityModelList.small ?? "gemini",
                               usage: result["usage"] as? [String: Any])
    }

    private static func events(in output: String) -> [[String: Any]] {
        output.split(separator: "\n").compactMap { line in
            guard let start = line.firstIndex(of: "{") else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(line[start...].utf8)) as? [String: Any]
        }
    }

    /// The conversations a run started, from what it printed.
    static func conversations(in output: String) -> [String] {
        var found: [String] = []
        for event in events(in: output) {
            let inner = event.values.compactMap { $0 as? [String: Any] }
            for id in ([event] + inner).compactMap({ $0["conversation_id"] as? String })
            where UUID(uuidString: id) != nil && !found.contains(id) {
                found.append(id)
            }
        }
        return found
    }

    /// `agy` has no flag for a conversation that isn't saved, so the one
    /// a question made is taken back out: `agy conversations clean`
    /// removes it from its list, and its folder of notes goes after it.
    func forgetOneShot(_ output: String, program path: String) {
        let ids = Self.conversations(in: output)
        guard !ids.isEmpty else { return }
        var environment = Tools.environment
        for key in environment.keys where key.hasPrefix("BENCH_") { environment[key] = nil }
        for id in ids {
            // One at a time: an id it doesn't know stops the whole command.
            _ = Tools.run(path, ["conversations", "clean", "--yes", id], timeout: 20, environment: environment, requireSuccess: false)
            try? FileManager.default.removeItem(at: AntigravityTranscripts.brain.appendingPathComponent(id))
            try? FileManager.default.removeItem(at: AntigravityTranscripts.home.appendingPathComponent("presence/\(id).lock"))
        }
    }

    func sideQuestion(_ prompt: String, sessionID: String, model: String?, profile: ClaudeProfile) -> BackgroundCommand {
        BackgroundCommand(arguments: ["-p", prompt, "--output-format", "stream-json"])
    }

    func sideQuestionEvent(in line: String) -> SideQuestionStream.Event? { nil }
    func startsToolCall(_ line: String) -> Bool { false }

    /// `agy` has no command that says who's signed in, but it won't list
    /// its models until someone is: "Error: Please sign in to view
    /// available models."
    func signInStatus(program path: String, folder: String?) -> ClaudeAccount.Status? {
        guard let output = Tools.runInShell("\(shellQuote(path)) models 2>&1", timeout: 20, requireSuccess: false) else { return nil }
        return Self.status(from: output)
    }

    /// Nil when it says neither, as when it can't reach its servers.
    static func status(from output: String) -> ClaudeAccount.Status? {
        if output.localizedCaseInsensitiveContains("please sign in") { return ClaudeAccount.Status(loggedIn: false, authMethod: "none") }
        guard !AntigravityModelList.parse(output).models.isEmpty else { return nil }
        return ClaudeAccount.Status(loggedIn: true, authMethod: "oauth_token")
    }

    var planLimits: (any AgentPlanLimits)? { AntigravityPlanLimits() }

    /// `{"input_tokens", "output_tokens", "thinking_tokens", "cache_read_tokens"}`.
    /// Input leaves out what was read from the cache, and output already
    /// has the thinking in it. No cost: most people use `agy` on a plan.
    func tally(usage: [String: Any], model: String) -> UsageTally {
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        return UsageTally(requests: 1, input: int("input_tokens"), cacheWrite: 0, cacheRead: int("cache_read_tokens"),
                          output: int("output_tokens"))
    }
}

/// Antigravity's plan limits, asked of `agy usage`. Models share limits
/// in groups (Gemini's own, and the Claude and GPT models), each with a
/// 5-hour and a weekly one.
nonisolated struct AntigravityPlanLimits: AgentPlanLimits {
    /// `agy`'s hooks pass no status line.
    func limits(fromStatusLine limits: [String: Any]) -> [PlanLimit] { [] }

    func fetch(profile: ClaudeProfile) async -> PlanLimitsResult {
        guard let output = Tools.runInShell("agy usage --json 2>/dev/null", timeout: 30) else { return .unavailable }
        let found = Self.limits(from: output)
        return found.isEmpty ? .unavailable : .usage(found)
    }

    /// `{"command": {"data": {"groups": [{"name": "Gemini Models", "buckets":
    /// [{"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.6, "reset_time": "2026-…Z"}]}]}}}`
    ///
    /// The first group is Gemini's, and is named the way Claude's limits
    /// are so the rings read the same. The others carry their group's name.
    static func limits(from output: String) -> [PlanLimit] {
        guard let start = output.firstIndex(of: "{"),
              let reply = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any],
              let command = reply["command"] as? [String: Any], let data = command["data"] as? [String: Any],
              let groups = data["groups"] as? [[String: Any]] else { return [] }
        var limits: [PlanLimit] = []
        for (index, group) in groups.enumerated() {
            let buckets = (group["buckets"] as? [[String: Any]] ?? []).compactMap { bucket -> PlanLimit? in
                guard let id = bucket["id"] as? String, let left = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { return nil }
                let isWeek = bucket["window"] as? String == "weekly"
                guard isWeek || bucket["window"] as? String == "5h" else { return nil }
                let reset = (bucket["reset_time"] as? String).flatMap(AntigravityTranscriptFormat.date)
                let percent = min(max((1 - left) * 100, 0), 100)
                let window = isWeek ? PlanLimit.week : PlanLimit.fiveHours
                guard index > 0 else {
                    return PlanLimit(id: isWeek ? "seven_day" : "five_hour", name: isWeek ? "This week" : "5 hours",
                                     shortName: isWeek ? "Week" : "5h", percent: percent, resetsAt: reset, window: window)
                }
                let name = Self.shortName(ofGroup: group["name"] as? String ?? "")
                // The whole name is in the details. Under a ring there's
                // room for a word, and the time left under it tells the two apart.
                return PlanLimit(id: "group:" + id, name: name + (isWeek ? ", this week" : ", 5 hours"),
                                 shortName: name.split(separator: " ").first.map(String.init) ?? "Other", percent: percent, resetsAt: reset, window: window)
            }
            // 5 hours ahead of the week, as the other agents have them.
            limits += buckets.sorted { $0.window < $1.window }
        }
        return limits
    }

    /// "Claude and GPT models" as "Claude and GPT".
    static func shortName(ofGroup name: String) -> String {
        var name = name.trimmingCharacters(in: .whitespaces)
        for ending in [" models", " Models"] where name.hasSuffix(ending) { name.removeLast(ending.count) }
        return name
    }
}
