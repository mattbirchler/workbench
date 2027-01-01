import BenchKit
import Foundation
import Testing
@testable import Bench

/// What phones are told as a session starts waiting and finishes.
@MainActor
@Suite(.serialized)
struct AgentAlertTests {
    private final class Heard {
        var events: [RemoteEvent] = []
        var questions: [String?] { events.compactMap { if case .waiting(_, _, _, let question, _) = $0 { .some(question) } else { nil } } }
        var offers: [Bool] { events.compactMap { if case .waiting(_, _, _, _, let offers) = $0 { offers } else { nil } } }
    }

    private func withSession(_ body: (TerminalSession, Heard) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-alerts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(fileURL: folder.appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: folder.path, source: .folderPicker) else {
            Issue.record("project wasn't added"); return
        }
        let terminals = TerminalManager(store: store)
        let session = terminals.session(for: TabRecord(kind: .shell), in: project)
        defer { session.view.close() }
        let heard = Heard()
        terminals.notifier.remote = { heard.events.append($0) }
        try await body(session, heard)
    }

    /// A tab whose last alert was about something else.
    private func working() -> AgentDetails {
        var details = AgentDetails(state: .working)
        details.question = "Claude needs your permission"
        details.questionKind = "permission_prompt"
        return details
    }

    /// The test host is never the app in front, so alerts go out at once.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(900)) }

    /// Until something is heard. The rest of the tests can keep the main
    /// thread busy for a good while.
    private func alert(_ heard: Heard) async throws {
        for _ in 0..<600 where heard.events.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func saysWhatWasAsked() async throws {
        try await withSession { session, heard in
            session.take(working())
            var asking = working()
            asking.state = .waiting
            asking.toolName = "AskUserQuestion"
            asking.question = "Which color?"
            session.take(asking)
            try await alert(heard)
            #expect(heard.questions == ["Which color?"])
            #expect(heard.offers == [false])
        }
    }

    @Test func usesWordsThatLandJustAfterTheState() async throws {
        try await withSession { session, heard in
            session.take(working())
            var asking = working()
            asking.state = .waiting
            session.take(asking)
            asking.question = "Which color?"
            session.take(asking)
            try await alert(heard)
            #expect(heard.questions == ["Which color?"])
        }
    }

    @Test func aPermissionOffersAllowAndDeny() async throws {
        try await withSession { session, heard in
            session.take(working())
            var asking = working()
            asking.state = .waiting
            asking.toolName = "Bash"
            session.take(asking)
            try await alert(heard)
            #expect(heard.offers == [true])
        }
    }

    @Test func aQuestionAnsweredRightAwaySendsNothing() async throws {
        try await withSession { session, heard in
            var asking = working()
            asking.state = .waiting
            session.take(asking)
            session.take(working())
            try await settle()
            #expect(heard.events.isEmpty)
        }
    }

    @Test func onlyAFinishedTurnCountsAsFinished() async throws {
        try await withSession { session, _ in
            #expect(session.hasFinished)
            for (state, isFinished) in [(AgentState.waiting, false), (.working, false), (.done, true)] {
                session.take(AgentDetails(state: state))
                #expect(session.hasFinished == isFinished)
            }
        }
    }

    @Test func awayMeansLockedAsleepOrIdle() {
        #expect(!Attention.isUnattended(locked: false, asleep: false, idle: 119))
        #expect(Attention.isUnattended(locked: false, asleep: false, idle: 120))
        #expect(Attention.isUnattended(locked: true, asleep: false, idle: 0))
        #expect(Attention.isUnattended(locked: false, asleep: true, idle: 0))
    }
}
