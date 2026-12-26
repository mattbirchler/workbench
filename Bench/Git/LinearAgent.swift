import BenchKit
import Foundation

/// Starts an agent on one of your Linear tickets: reads the ticket, saves
/// it and its pictures into the new worktree, opens an agent tab on the
/// branch Linear suggests, and moves the ticket to In Progress.
enum LinearAgent {
    /// A ticket read from Linear and ready to hand to an agent.
    struct Prepared: Sendable {
        var ticket: LinearTicket
        var pictures: [(image: LinearTask.Image, data: Data)]

        var issue: LinearIssue { ticket.issue }
    }

    /// Reads the ticket and downloads its pictures. Fails when Linear
    /// can't be asked, and for a ticket that isn't yours unless `anyones`
    /// allows one nobody has or a teammate's.
    static func prepare(_ identifier: String, anyones: Bool = false) async throws -> Prepared {
        let ticket = try await LinearIssues.ticket(identifier, anyones: anyones).get()
        return Prepared(ticket: ticket, pictures: await LinearIssues.pictures(in: ticket))
    }

    /// Starts the agent. The branch is Linear's unless another is given.
    @discardableResult
    static func start(_ prepared: Prepared, parent: Project, branch: String? = nil, base: String?, prompt: String,
                      files: [String]? = nil, command: String? = nil, select: Bool, savesSetup: Bool = false,
                      store: AppStore, terminals: TerminalManager, agent: AgentID? = nil,
                      pictures: [Data] = []) async throws -> UUID {
        let id = try await AgentLauncher.start(
            parent: parent, branch: branch?.nilIfEmpty ?? prepared.issue.branchName, base: base, prompt: prompt,
            files: files ?? parent.setupFiles ?? Worktrees.suggestedSetupFiles(repo: parent.url),
            command: command ?? parent.setupCommand, select: select, savesSetup: savesSetup,
            store: store, terminals: terminals, agent: agent, pictures: pictures
        ) { folder in
            try save(prepared, in: folder)
        }
        store.setLinear(LinearLink(identifier: prepared.issue.identifier, url: prepared.issue.url, title: prepared.issue.title), for: id)
        // The ticket is being worked on now, so it says so in Linear.
        Task { await LinearIssues.markStarted(prepared.issue) }
        return id
    }

    /// Writes the ticket's folder into a worktree: a .gitignore that keeps
    /// it out of git, the ticket as a file, and its pictures.
    static func save(_ prepared: Prepared, in worktree: URL) throws {
        let folder = worktree.appendingPathComponent(LinearTask.folder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LinearTask.gitignore.write(to: folder.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        var saved: [URL: String] = [:]
        for picture in prepared.pictures {
            // A picture that can't be written keeps its address in the file.
            if (try? picture.data.write(to: folder.appendingPathComponent(picture.image.name))) != nil {
                saved[picture.image.url] = picture.image.name
            }
        }
        try LinearTask.document(for: prepared.ticket, saved: saved)
            .write(to: folder.appendingPathComponent(LinearTask.fileName(for: prepared.issue)), atomically: true, encoding: .utf8)
    }
}
