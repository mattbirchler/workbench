import Foundation

/// What changed between two project lists, for a device that has the first
/// one and accepts `CompanionFeature.projectChanges`. With agents working,
/// something changes about every second, nearly always in one project.
public struct ProjectsUpdate: Codable, Sendable, Hashable {
    /// Projects that are new or different, whole.
    public var projects: [CompanionProject]
    /// Every project in order, when any were added, removed or moved.
    public var order: [UUID]?
    /// The rest of the list (groups, accounts and so on) with no projects
    /// in it, when any of that changed.
    public var rest: ProjectsSnapshot?

    /// Nil when there's no telling the projects apart by id.
    public init?(from old: ProjectsSnapshot, to new: ProjectsSnapshot) {
        let before = Dictionary(old.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = new.projects.map(\.id)
        guard before.count == old.projects.count, Set(ids).count == ids.count else { return nil }
        projects = new.projects.filter { before[$0.id] != $0 }
        order = ids == old.projects.map(\.id) ? nil : ids
        rest = new.withoutProjects == old.withoutProjects ? nil : new.withoutProjects
    }

    /// The new list, or nil if this isn't a change to `old`.
    public func applied(to old: ProjectsSnapshot) -> ProjectsSnapshot? {
        var byID = Dictionary(old.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for project in projects { byID[project.id] = project }
        let ids = order ?? old.projects.map(\.id)
        var new = rest ?? old
        new.projects = ids.compactMap { byID[$0] }
        let listed = Set(ids)
        guard new.projects.count == ids.count, projects.allSatisfy({ listed.contains($0.id) }) else { return nil }
        return new
    }
}

private extension ProjectsSnapshot {
    var withoutProjects: ProjectsSnapshot {
        var copy = self
        copy.projects = []
        return copy
    }
}
