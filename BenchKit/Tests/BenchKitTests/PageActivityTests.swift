import Foundation
import Testing
@testable import BenchKit

/// What a paired device is told about agents and the Mac's browser tabs.
struct PageActivityTests {
    @Test func pageMessagesSurviveTheTrip() throws {
        let asking = PageActivity(id: UUID(), agentTab: UUID(), agent: "Claude", site: "localhost:5173", projectName: "Recipes", asks: true, offersAlways: true)
        let using = PageActivity(id: UUID(), agentTab: nil, agent: "Codex", site: "example.com", projectName: "", step: "Clicking [2]")
        let sent = try CompanionCoding.encoder.encode(ServerMessage.pages([asking, using]))
        guard case .pages(let got) = try CompanionCoding.decoder.decode(ServerMessage.self, from: sent) else {
            Issue.record("Not a pages message")
            return
        }
        #expect(got == [asking, using])

        let answered = try CompanionCoding.encoder.encode(ClientMessage.answerPage(tab: asking.id, answer: .always))
        guard case .answerPage(let tab, let answer) = try CompanionCoding.decoder.decode(ClientMessage.self, from: answered) else {
            Issue.record("Not an answer")
            return
        }
        #expect(tab == asking.id && answer == .always)
        let stopped = try CompanionCoding.encoder.encode(ClientMessage.stopPage(tab: using.id))
        guard case .stopPage(let stoppedTab) = try CompanionCoding.decoder.decode(ClientMessage.self, from: stopped) else {
            Issue.record("Not a stop")
            return
        }
        #expect(stoppedTab == using.id)
    }

    @Test func saysWhatIsGoingOn() {
        var activity = PageActivity(id: UUID(), agentTab: nil, agent: "Claude", site: "example.com", projectName: "Recipes", asks: true)
        #expect(activity.title == "Claude wants to use a browser tab")
        // A page that isn't local comes with the warning.
        #expect(activity.explanation.contains("signed in as you"))
        activity.offersAlways = true
        #expect(!activity.explanation.contains("signed in as you"))
        activity.asks = false
        #expect(activity.title == "Claude is using a browser tab")
    }
}
