import Foundation

/// Works out which projects sit inside another project's folder, like
/// several site repos in one "sites" folder that's a project itself. The
/// sidebar lists them under it.
enum ProjectNesting {
    /// Each project that's inside another's folder, and the project whose
    /// folder that is. There's only one level: with a project in a project
    /// in a project, the outermost holds both of the others.
    static func holders(of projects: [Project], home: String = NSHomeDirectory()) -> [UUID: UUID] {
        var byPath: [String: UUID] = [:]
        for project in projects where !project.isWorktree && groupsInside(project, home: home) {
            byPath[project.path] = project.id
        }
        guard !byPath.isEmpty else { return [:] }
        var holders: [UUID: UUID] = [:]
        for project in projects where !project.isWorktree {
            var path = project.path[...]
            while let slash = path.lastIndex(of: "/"), slash > path.startIndex {
                path = path[..<slash]
                if let holder = byPath[String(path)] { holders[project.id] = holder }
            }
        }
        return holders
    }

    /// Whether a project lists the ones inside its folder under it. Yes
    /// unless you turned it off, except for your home folder and the ones
    /// above it: everything is in those, which says nothing about what
    /// belongs together.
    static func groupsInside(_ project: Project, home: String = NSHomeDirectory()) -> Bool {
        project.groupsInside ?? !(home == project.path || project.path == "/" || home.hasPrefix(project.path + "/"))
    }

    // MARK: Repos that aren't projects yet

    /// Whether a folder is a repo of its own. A worktree's `.git` is a file
    /// rather than a folder, and those belong to the repo they came from.
    static func isRepo(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        let git = (path as NSString).appendingPathComponent(".git")
        return FileManager.default.fileExists(atPath: git, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// The repos directly inside a folder, by name.
    static func repos(in folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { !$0.hasPrefix(".") && isRepo((folder as NSString).appendingPathComponent($0)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The repo a name means: a folder, looked for in each of `places`,
    /// that's a repo inside one of the `projects` folders.
    static func repo(named name: String, places: [String], projects: [String]) -> String? {
        let expanded = (name as NSString).expandingTildeInPath
        let candidates = expanded.hasPrefix("/") ? [expanded] : places.map { ($0 as NSString).appendingPathComponent(expanded) }
        return candidates.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .first { path in projects.contains { path.hasPrefix($0 + "/") } && isRepo(path) }
    }

    /// The repo holding `folder`, looking no further up than `top`.
    static func repo(holding folder: String, below top: String) -> String? {
        var path = URL(fileURLWithPath: folder).standardizedFileURL.path
        while path.hasPrefix(top + "/") {
            if isRepo(path) { return path }
            path = (path as NSString).deletingLastPathComponent
        }
        return nil
    }
}
