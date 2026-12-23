import Foundation

/// What Summary leads with: the project's latest finished turn, in a few
/// lines. The Mac's right panel and the phone's Changes both show it.
public struct ChangesRecap: Equatable, Sendable {
    /// Markdown, when it's the agent's own words.
    public var text: String
    public var at: Date

    public init(text: String, at: Date) {
        self.text = text
        self.at = at
    }

    /// The recap, or the opening of the agent's reply (`closing`) when
    /// there isn't one. The rest of the reply is in the chat.
    public init(summary: String, closing: String?, at: Date) {
        self.init(text: closing.map { MarkdownLead.lead(of: $0) } ?? summary, at: at)
    }

    /// The latest turn that finished with no prompt since, across a
    /// project's sessions on a Mac.
    public static func latest(in sessions: [CompanionSession]) -> ChangesRecap? {
        sessions.compactMap { session -> ChangesRecap? in
            guard let text = session.summary, let at = session.stoppedAt, at >= (session.promptAt ?? .distantPast) else { return nil }
            return ChangesRecap(summary: text, closing: session.closing, at: at)
        }
        .max { $0.at < $1.at }
    }
}

extension [ArtifactLink] {
    /// The pages worth offering under Try it: today's, newest first, three
    /// at most. The rest are in Artifacts.
    public func toTry(now: Date = .now) -> [ArtifactLink] {
        Array(filter { Calendar.current.isDate($0.updated, inSameDayAs: now) }
            .sorted { $0.updated > $1.updated }
            .prefix(3))
    }
}

extension Date {
    /// "just now", "4m ago", "2h ago", then the day: for a time in a corner.
    public func shortAgo(now: Date) -> String {
        let seconds = Swift.max(0, now.timeIntervalSince(self))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3600))h ago"
        case ..<(86_400 * 7): return "\(Int(seconds / 86_400))d ago"
        default: return formatted(.dateTime.month(.abbreviated).day())
        }
    }
}
