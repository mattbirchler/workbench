import Foundation

/// One of a project's tabs, as a list of them shows it.
public struct SessionTab: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Its title, numbered when another tab has the same one.
    public var name: String
    public var activity: ActivityKind
    /// What it's doing, asking, or last did. Nil when there's nothing to
    /// say past its activity.
    public var detail: String?
}

extension Array where Element == CompanionSession {
    /// A project's tabs, in the Mac's order. Fresh tabs are all called
    /// "Claude" or "Claude Code", so names that match get a number.
    public var tabs: [SessionTab] {
        let names = map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            .enumerated().map { $1.isEmpty ? self[$0].agentTitle : $1 }
        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        return zip(self, names).map { session, name in
            seen[name, default: 0] += 1
            let shared = counts[name, default: 0] > 1
            return SessionTab(id: session.id, name: shared ? "\(name) \(seen[name, default: 1])" : name,
                              activity: session.activity, detail: session.tabDetail)
        }
    }
}

extension CompanionSession {
    /// What it's doing, in a few words, with compacting called out.
    public var actionText: String? {
        isCompacting ? "Compacting the conversation" : action
    }
}

extension CompanionSession {
    /// One line that tells this tab from its neighbors. A tab that isn't
    /// busy falls back to what you last asked it.
    var tabDetail: String? {
        let text: String? = switch activity {
        case .working, .remoteWorking: actionText ?? prompt
        case .waiting: question ?? actionText ?? prompt
        case .done, .attention, .idle: summary ?? prompt
        }
        return text?.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }
}
