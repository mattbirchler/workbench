import BenchKit
import Testing
@testable import Bench

/// Which agents hear about `bench artifact` when they start.
struct ArtifactNoteTests {
    @Test func onlyAgentsWithoutTheirOwnArtifactsGetTheParagraph() {
        for provider in Agents.all {
            let note = AgentSessions.benchNote(for: provider)
            #expect(note.contains("bench artifact new") == !provider.publishesArtifacts, "\(provider.name)")
        }
        #expect(AgentSessions.benchNote(for: Agents.standard) == BenchCommand.note)
    }
}
