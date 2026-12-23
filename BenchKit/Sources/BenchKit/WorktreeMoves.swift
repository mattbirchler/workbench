import Foundation

/// The agents' worktrees that came or went between two lists from a Mac,
/// in a way worth showing: a new agent, and a merged one that was cleaned
/// up. A discarded one, or one made outside Workbench, isn't listed.
public struct WorktreeMoves: Equatable, Sendable {
    public struct Departure: Equatable, Sendable {
        public var project: CompanionProject
        /// What it was listed after, to keep its place while it goes.
        public var after: UUID
    }

    /// New agents' worktrees, with their projects.
    public var arrived: [UUID: UUID] = [:]
    public var tucked: [Departure] = []

    public init(from old: ProjectsSnapshot, to new: ProjectsSnapshot) {
        let before = Set(old.projects.map(\.id)), after = Set(new.projects.map(\.id))
        for project in new.projects where !before.contains(project.id) && project.isExternalWorktree != true {
            // Its project was already there, or the whole group is new.
            if let parent = project.parentID, before.contains(parent) { arrived[project.id] = parent }
        }
        for (index, project) in old.projects.enumerated() where !after.contains(project.id) {
            guard let parent = project.parentID, after.contains(parent), index > 0,
                  project.cleanup != nil || project.pullRequest?.state == .merged else { continue }
            tucked.append(Departure(project: project, after: old.projects[index - 1].id))
        }
    }
}

extension ProjectsSnapshot {
    /// This list with the ones on their way out still in their places.
    public func keeping(_ departures: [WorktreeMoves.Departure]) -> ProjectsSnapshot {
        var kept = self
        for departure in departures where !kept.projects.contains(where: { $0.id == departure.project.id }) {
            guard let index = kept.projects.firstIndex(where: { $0.id == departure.after })
                    ?? kept.projects.firstIndex(where: { $0.id == departure.project.parentID }) else { continue }
            kept.projects.insert(departure.project, at: index + 1)
        }
        return kept
    }
}
