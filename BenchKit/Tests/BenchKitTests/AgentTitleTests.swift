import Foundation
import Testing
@testable import BenchKit

@Suite struct AgentTitleTests {
    @Test(arguments: ["✳ Fix the build", "✳\u{FE0F} Fix the build", "✳\u{FE0E} Fix the build", "◐ Fix the build", "⠙ Fix the build", "Fix the build"])
    func theMarkInFrontGoes(title: String) {
        #expect(AgentTitle.withoutMark(title) == "Fix the build")
    }

    @Test(arguments: ["🚀 Ship it", "✅ Done list", "#42 Fix", "", "✳", "✳Fix"])
    func otherTitlesStay(title: String) {
        #expect(AgentTitle.withoutMark(title) == title)
    }

    /// A Mac from before this still sends the mark.
    @Test func aSessionArrivesWithoutTheMark() throws {
        let sent = CompanionSession(id: UUID(), title: "✳ Tier limits on shows", activity: .done)
        let read = try JSONDecoder().decode(CompanionSession.self, from: JSONEncoder().encode(sent))
        #expect(read.title == "Tier limits on shows")
    }
}
