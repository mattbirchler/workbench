import Foundation

/// A conversation written out so a different agent can pick it up.
///
/// Moving a chat from one agent to another (Claude to Codex, say) can't
/// carry the session itself: each agent keeps its conversations in a
/// format of its own. So Workbench writes what was said, and what was
/// done, to a Markdown file in the project, and the new agent's first
/// message points it there. It's made from the messages the chat already
/// reads, so it works the same whichever agent the conversation came from,
/// and it needs nothing from the old agent: it works when that agent is
/// out of its usage limit, which is often why you'd switch.
public struct Handoff: Sendable {
    /// The agent the conversation was with: "Claude".
    public var from: String
    /// The agent picking it up: "Codex".
    public var to: String
    /// The project folder.
    public var folder: String
    /// The branch the work is on, when it's a git repository.
    public var branch: String?
    /// The model the conversation ended on, when known.
    public var model: String?
    public var messages: [TranscriptMessage]
    public var date: Date

    public init(from: String, to: String, folder: String, branch: String? = nil, model: String? = nil,
                messages: [TranscriptMessage], date: Date = .now) {
        self.from = from
        self.to = to
        self.folder = folder
        self.branch = branch
        self.model = model
        self.messages = messages
        self.date = date
    }

    /// Where handoff files go, inside the project.
    public static let folderName = ".bench/handoffs"

    /// A tool call's input is cut to this many characters. Commands and
    /// paths are short; the rare long one (a heredoc) isn't worth the room.
    static let detailLimit = 300

    /// The file's name: when it was written, so they sort and never clash.
    public func fileName(calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d-%02d-%02d-%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                           c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return "\(stamp)-\(from.lowercased().filter(\.isLetter)).md"
    }

    /// The files the conversation edited or made, in the order first touched.
    public var changedFiles: [String] {
        var seen = Set<String>()
        return messages.compactMap { message -> String? in
            guard message.role == .tool, message.edit != nil, let path = message.detail, !path.isEmpty else { return nil }
            let shown = relative(path)
            return seen.insert(shown).inserted ? shown : nil
        }
    }

    /// True when there's nothing worth handing over.
    public var isEmpty: Bool {
        !messages.contains { ($0.role == .user || $0.role == .assistant) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The file, in Markdown.
    public var markdown: String {
        var out = "# Conversation handed over from \(from)\n\n"
        out += "Workbench copied this conversation from a \(from) session so \(to) can carry on with the work. "
        out += "It has everything that was said, and a line for each step \(from) took (the commands it ran and the files it read or changed), "
        out += "but not what those steps printed. Look at the files themselves for their current state.\n\n"
        var facts = ["- Project: `\(folder)`"]
        if let branch { facts.append("- Branch: `\(branch)`") }
        if let model { facts.append("- \(from) model: \(model)") }
        facts.append("- Handed over: \(Self.stamp(date))")
        out += facts.joined(separator: "\n") + "\n"

        let files = changedFiles
        if !files.isEmpty {
            out += "\n## Files \(from) changed\n\n" + files.map { "- `\($0)`" }.joined(separator: "\n") + "\n"
        }

        out += "\n## Conversation\n"
        // Steps run together in one list under the reply they follow.
        var inSteps = false
        for message in messages {
            switch message.role {
            case .user, .assistant:
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                out += "\n### \(message.role == .user ? "User" : from)\n\n\(text)\n"
                inSteps = false
            case .tool:
                if !inSteps { out += "\n"; inSteps = true }
                out += "- \(step(message))\n"
            case .system:
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, message.alert != nil || message.command != nil else { continue }
                out += "\n> \(text.replacingOccurrences(of: "\n", with: "\n> "))\n"
                inSteps = false
            case .image:
                continue
            }
        }
        return out
    }

    /// The first message the new agent is sent.
    public func prompt(path: String) -> String {
        "I'm moving this conversation over from \(from). Workbench saved everything we said and did there to `\(path)`. "
            + "Read it in full, then check the current state of any files it mentions before relying on them. "
            + "When you're caught up, reply in a few sentences: what we're working on, where it stands, and what you'd do next. "
            + "Don't change anything yet. Wait for me to say how to continue."
    }

    /// A step as one line: what it did, then what it was given.
    private func step(_ message: TranscriptMessage) -> String {
        let what = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var detail = message.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty else { return what }
        detail = relative(detail).replacingOccurrences(of: "\n", with: " ")
        if detail.count > Self.detailLimit { detail = String(detail.prefix(Self.detailLimit)) + "…" }
        // Backticks inside would end the code span early.
        let fence = detail.contains("`") ? "`` " : "`"
        let close = detail.contains("`") ? " ``" : "`"
        return "\(what): \(fence)\(detail)\(close)"
    }

    /// A path inside the project, written from the project folder.
    private func relative(_ path: String) -> String {
        let root = folder.hasSuffix("/") ? folder : folder + "/"
        return path.replacingOccurrences(of: root, with: "")
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
