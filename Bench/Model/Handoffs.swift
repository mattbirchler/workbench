import BenchKit
import Foundation

/// Moves a conversation from one agent to another: Claude to Codex, say.
///
/// The session itself can't move (each agent keeps its own kind), so the
/// conversation is written to a file in the project (`Handoff`) and a new
/// tab running the other agent opens beside the old one, starting on a
/// message that points at the file. The old tab stays as it was, so you
/// can go back to it.
enum Handoffs {
    /// The agents a tab's conversation can move to: every other one on offer.
    static func targets(from agent: AgentID?) -> [any AgentProvider] {
        let from = agent ?? .standard
        return Agents.offered.filter { $0.id != from }
    }

    enum Failure: LocalizedError {
        case noConversation
        case unwritable(String)

        var errorDescription: String? {
            switch self {
            case .noConversation: "There's no conversation in this tab to move yet."
            case .unwritable(let reason): "Workbench couldn't save the conversation for the new agent. \(reason)"
            }
        }
    }

    /// Writes the conversation in `transcript` to the project's handoff
    /// folder, and gives back the file's path from the project folder and
    /// the first message for the new agent. Reads the whole session, so
    /// it's for a background queue.
    nonisolated static func write(transcript: String, reader: any AgentTranscripts, from: String, to: String,
                                  folder: String, branch: String?, model: String?) throws -> (path: String, prompt: String) {
        let messages = readMessages(transcript, reader: reader)
        let handoff = Handoff(from: from, to: to, folder: folder, branch: branch, model: model, messages: messages)
        guard !handoff.isEmpty else { throw Failure.noConversation }
        let directory = URL(fileURLWithPath: folder).appendingPathComponent(Handoff.folderName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Never committed: it's a copy of a chat, not part of the project.
            let ignore = directory.appendingPathComponent(".gitignore")
            if !FileManager.default.fileExists(atPath: ignore.path) {
                try "*\n".write(to: ignore, atomically: true, encoding: .utf8)
            }
            let name = handoff.fileName()
            try handoff.markdown.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
            let path = Handoff.folderName + "/" + name
            return (path, handoff.prompt(path: path))
        } catch {
            throw Failure.unwritable(error.localizedDescription)
        }
    }

    /// Every message in a session file, as the chat reads them.
    nonisolated static func readMessages(_ transcript: String, reader: any AgentTranscripts) -> [TranscriptMessage] {
        guard let data = FileManager.default.contents(atPath: transcript) else { return [] }
        let options = TranscriptParser.Options()
        return data.split(separator: UInt8(ascii: "\n")).flatMap { reader.format.messages(in: Data($0), options: options) }
    }
}

extension AppStore {
    /// Moves the conversation in an agent tab to a new tab running
    /// `target`, right after it, and switches to that tab. Shows what went
    /// wrong if it can't.
    func handOff(tab tabID: UUID, to target: AgentID) {
        guard let projectID = projectID(ofTab: tabID), let project = project(projectID),
              let tab = project.tabs.first(where: { $0.id == tabID }), tab.kind == .agent,
              let to = Agents.provider(target) else { return }
        let from = tab.provider ?? Agents.provider(.standard) ?? Agents.all[0]
        guard let transcript = AgentSessions.transcriptPath(tabID: tabID) else {
            _ = BenchAlert(error: Handoffs.Failure.noConversation).runModal()
            return
        }
        let folder = project.path
        let model = AgentSessions.startModel(tabID: tabID).map { from.displayModel(for: $0).name }
        let reader = from.transcripts, fromName = from.name, toName = to.name
        Task {
            let branch = await GitClient(root: project.url).currentBranch()
            let result = await Task.detached {
                Result { try Handoffs.write(transcript: transcript, reader: reader, from: fromName, to: toName,
                                            folder: folder, branch: branch, model: model) }
            }.value
            switch result {
            case .success(let handoff):
                let new = addTab(.agent, to: projectID, prompt: handoff.prompt, account: tab.claudeAccountID, agent: target, after: tabID)
                // Open it the way the old one was showing: as a chat or a terminal.
                if let new, let showsChat = tab.showsChat { setShowsChat(showsChat, tab: new.id, in: projectID, byUser: false) }
                Analytics.capture(.agentHandoff, ["from": from.id.rawValue, "to": target.rawValue])
            case .failure(let error):
                _ = BenchAlert(error: error).runModal()
            }
        }
    }
}
