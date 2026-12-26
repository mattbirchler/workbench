import Foundation

/// What an agent's row is called in the sidebar. The title of the issue,
/// pull request or ticket it was started from says the most. Without
/// one, the branch does, less the parts that say nothing in a narrow row.
public enum AgentRowName {
    /// - Parameters:
    ///   - title: the issue's, pull request's or ticket's title, if known.
    ///   - branch: the branch the worktree is on.
    ///   - pill: what the row's pill shows, like "#192" or "ENG-412".
    public static func name(title: String?, branch: String?, pill: String? = nil) -> String? {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        return branch.map { tidy(branch: $0, pill: pill) }
    }

    /// The kind of work a branch is named for, as its first part.
    static let kinds: Set<String> = ["feat", "feature", "fix", "bugfix", "hotfix", "bug", "chore", "docs", "doc", "refactor",
                                     "test", "tests", "perf", "style", "build", "ci", "task", "issue", "agent"]

    /// "feat/119-settings-tabs" as "settings-tabs", when the pill says
    /// #119. The kind of work goes, and so does a number or ticket the
    /// pill already shows, along with a person's name in front of that
    /// ticket ("matt/eng-412-sidebar" as "sidebar"). A number the row
    /// shows nowhere else stays.
    public static func tidy(branch: String, pill: String? = nil) -> String {
        var parts = branch.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return branch }
        if parts.count > 1, kinds.contains(parts[0].lowercased()) { parts.removeFirst() }
        if let pill = pill?.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased(), !pill.isEmpty {
            // The ticket leads one of the parts: everything before that part goes too.
            if let index = parts.firstIndex(where: { rest(of: $0, after: pill) != nil }),
               let rest = rest(of: parts[index], after: pill) {
                parts = [rest] + parts[(index + 1)...]
            }
        }
        return parts.joined(separator: "/")
    }

    /// What follows a leading ticket in a branch's part: "sidebar" from
    /// "eng-412-sidebar". Nil when the part doesn't start with the
    /// ticket, or is nothing but the ticket.
    private static func rest(of part: String, after ticket: String) -> String? {
        guard part.lowercased().hasPrefix(ticket) else { return nil }
        let rest = part.dropFirst(ticket.count)
        guard let separator = rest.first, separator == "-" || separator == "_" else { return nil }
        let name = rest.drop { $0 == "-" || $0 == "_" }
        return name.isEmpty ? nil : String(name)
    }
}
