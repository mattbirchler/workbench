import Foundation
import Testing
@testable import BenchKit

/// Starting a tab with a chosen agent from the phone.
struct AgentChoiceTests {
    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try CompanionCoding.decoder.decode(T.self, from: CompanionCoding.encoder.encode(value))
    }

    @Test func aNewTabCanNameItsAgent() throws {
        let message = ClientMessage.newClaudeTab(projectID: UUID(), prompt: "Hi", agent: .codex)
        guard case .newClaudeTab(_, let prompt, let agent) = try roundTrip(message) else { Issue.record("not newClaudeTab"); return }
        #expect(prompt == "Hi" && agent == .codex)
    }

    @Test func anOlderPhonesNewTabStartsTheDefault() throws {
        let project = UUID()
        let data = Data(#"{"newClaudeTab":{"projectID":"\#(project.uuidString)"}}"#.utf8)
        guard case .newClaudeTab(let id, let prompt, let agent) = try CompanionCoding.decoder.decode(ClientMessage.self, from: data)
        else { Issue.record("not newClaudeTab"); return }
        #expect(id == project && prompt == nil && agent == nil)
    }

    @Test func theSnapshotListsTheAgents() throws {
        let agents = [CompanionAgentOption(id: .claude, name: "Claude", symbol: "sparkle"),
                      CompanionAgentOption(id: .codex, name: "Codex", symbol: "hexagon")]
        #expect(try roundTrip(ProjectsSnapshot(projects: [], agents: agents)).agents == agents)
        // An older Mac says nothing about them.
        #expect(try roundTrip(ProjectsSnapshot(projects: [])).agents == nil)
    }
}
