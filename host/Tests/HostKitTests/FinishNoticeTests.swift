import BenchKit
import XCTest
@testable import HostKit

/// Which finishes a phone is told about.
final class FinishNoticeTests: XCTestCase {
    private let asked = Date(timeIntervalSince1970: 1_000)

    func testATurnThatFinishedIsAnnouncedOnce() {
        let stopped = asked.addingTimeInterval(30)
        let detail = AgentDetails(state: .done, promptAt: asked, summary: "Added the file.", stoppedAt: stopped)
        XCTAssertEqual(HostSessions.finishToAnnounce(detail, announced: nil), stopped)
        XCTAssertNil(HostSessions.finishToAnnounce(detail, announced: stopped))
    }

    /// Denying a command or stopping Claude ends the turn with no finish
    /// of its own. The one on record belongs to the turn before, and so
    /// does its summary.
    func testATurnYouStoppedIsNotAnnounced() {
        let earlier = asked.addingTimeInterval(-60)
        let detail = AgentDetails(state: .done, promptAt: asked, summary: "About the turn before.", stoppedAt: earlier)
        XCTAssertNil(HostSessions.finishToAnnounce(detail, announced: nil))
        XCTAssertNil(HostSessions.finishToAnnounce(AgentDetails(state: .done, promptAt: asked), announced: nil))
    }

    func testTheNextFinishIsAnnouncedToo() {
        let first = asked.addingTimeInterval(30), second = asked.addingTimeInterval(300)
        let detail = AgentDetails(state: .done, promptAt: asked.addingTimeInterval(200), stoppedAt: second)
        XCTAssertEqual(HostSessions.finishToAnnounce(detail, announced: first), second)
    }
}
