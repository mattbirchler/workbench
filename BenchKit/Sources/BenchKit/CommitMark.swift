import Foundation

/// Enough about a branch to tell a commit landing from everything else
/// that changes the Changes panel: a new project, another branch, an edit,
/// an undo, a pull.
public struct CommitMark: Equatable, Sendable {
    /// The project. Two can be on a branch of the same name.
    public var place: UUID?
    public var branch: String?
    /// Commits only on this branch, newest first.
    public var commits: [String]
    public var uncommittedFiles: Int
    public var uncommittedLines: Int

    public init(place: UUID?, branch: String?, commits: [String], uncommittedFiles: Int, uncommittedLines: Int) {
        self.place = place
        self.branch = branch
        self.commits = commits
        self.uncommittedFiles = uncommittedFiles
        self.uncommittedLines = uncommittedLines
    }

    public init(_ snapshot: ChangesSnapshot, place: UUID?) {
        let dirty = ChangeTotals(snapshot.staged + snapshot.unstaged)
        self.init(place: place, branch: snapshot.branch, commits: snapshot.commits.map(\.hash),
                  uncommittedFiles: dirty.files, uncommittedLines: dirty.lines)
    }

    /// True when `new` is this branch after committing: every commit it
    /// had, more on top, and less left uncommitted.
    public func isCommitted(in new: CommitMark) -> Bool {
        place == new.place && branch == new.branch
            && new.commits.count > commits.count && Array(new.commits.suffix(commits.count)) == commits
            && (new.uncommittedFiles < uncommittedFiles || new.uncommittedLines < uncommittedLines)
    }
}
