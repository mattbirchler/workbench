import BenchKit
import SwiftUI

/// Enough about a branch to tell a commit landing from everything else
/// that changes the Changes panel: a new project, another branch, an edit,
/// an undo, a pull.
struct CommitMark: Equatable {
    /// The project. Two can be on a branch of the same name.
    var place: UUID?
    var branch: String?
    /// Commits only on this branch, newest first.
    var commits: [String]
    var uncommittedFiles: Int
    var uncommittedLines: Int

    init(place: UUID?, branch: String?, commits: [String], uncommittedFiles: Int, uncommittedLines: Int) {
        self.place = place
        self.branch = branch
        self.commits = commits
        self.uncommittedFiles = uncommittedFiles
        self.uncommittedLines = uncommittedLines
    }

    init(_ snapshot: ChangesSnapshot, place: UUID?) {
        let dirty = ChangeTotals(snapshot.staged + snapshot.unstaged)
        self.init(place: place, branch: snapshot.branch, commits: snapshot.commits.map(\.hash),
                  uncommittedFiles: dirty.files, uncommittedLines: dirty.lines)
    }

    /// True when `new` is this branch after committing: every commit it
    /// had, more on top, and less left uncommitted.
    func isCommitted(in new: CommitMark) -> Bool {
        place == new.place && branch == new.branch
            && new.commits.count > commits.count && Array(new.commits.suffix(commits.count)) == commits
            && (new.uncommittedFiles < uncommittedFiles || new.uncommittedLines < uncommittedLines)
    }
}

/// How a commit plays: solid color crosses the bar's stripes, then the
/// counts under it settle and the commit joins the list.
@MainActor
enum CommitSeal {
    static let seconds = 0.24
    static var wipe: Animation { Animation.easeInOut(duration: seconds).flourish }
    static var settle: Animation { Theme.Motion.layout.flourish }
}

/// A commit's row settling into the list, from just above its place.
struct CommitArrival: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(y: phase == .willAppear ? -8 : 0)
    }
}

/// The green that fades off a commit that has just been made.
struct CommitWash: View {
    @State private var isOver = false

    var body: some View {
        TerminalTheme.shared.added
            .opacity(isOver ? 0 : 0.22)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(Animation.easeOut(duration: 0.5).flourish) { isOver = true }
            }
    }
}
