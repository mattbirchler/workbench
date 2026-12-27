import BenchKit
import XCTest
@testable import HostKit

/// What the host works out about its sessions: which finishes a phone is
/// told about, and which model a resumed one is on.
final class HostSessionsTests: XCTestCase {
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

    /// After a restart Claude Code doesn't say which model a session is
    /// on, so it's read from the conversation's last reply.
    func testReadsTheModelFromTheLastReply() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("host-model-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = [
            #"{"type":"assistant","message":{"model":"claude-sonnet-5-6","content":[{"type":"text","text":"One."}]}}"#,
            #"{"type":"user","message":{"content":"Again"}}"#,
            #"{"type":"assistant","message":{"model":"claude-haiku-5-5","content":[{"type":"text","text":"Two."}]}}"#,
            #"{"type":"assistant","isApiErrorMessage":true,"message":{"model":"<synthetic>","content":[{"type":"text","text":"Please run /login"}]}}"#,
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        XCTAssertEqual(HostSessions.lastModel(transcript: file.path), "claude-haiku-5-5")
        XCTAssertEqual(HostSessions.modelName(HostSessions.lastModel(transcript: file.path)), "Haiku 5.5")
        XCTAssertNil(HostSessions.lastModel(transcript: file.path + ".missing"))
    }
}
