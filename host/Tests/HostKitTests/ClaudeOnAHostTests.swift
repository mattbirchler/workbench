import BenchKit
import XCTest
@testable import HostKit

/// Things the Mac app's own tests cover for Claude Code, checked again
/// where the host runs. The code is shared, but the Mac's tests don't run
/// on Linux, so a change that only breaks there would go unseen.
final class ClaudeOnAHostTests: XCTestCase {
    private let driver = ClaudeTerminalDriver()
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("host-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func ask(_ question: String, id: String) -> String {
        #"{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_use_id":"\#(id)","tool_input":{"questions":[{"question":"\#(question)","header":"Pick","options":[{"label":"One"},{"label":"Two"}],"multiSelect":false}]}}"#
    }

    private func write(_ text: String, to name: String, at date: Date) throws {
        let file = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    /// Claude can ask twice in one message. Its terminal shows the first
    /// question first, though the newest tool file holds the second.
    func testTwoQuestionsAtOnceShowTheOlderOne() throws {
        let tab = UUID().uuidString
        let start = Date(timeIntervalSinceNow: -60)
        try write(#"{"prompt":"Which ones?"}"#, to: "\(tab).prompt.json", at: start)
        try write(ask("First?", id: "toolu_a"), to: "\(tab).ask-toolu_a.json", at: start.addingTimeInterval(1))
        try write(ask("Second?", id: "toolu_b"), to: "\(tab).ask-toolu_b.json", at: start.addingTimeInterval(2))
        try write(ask("Second?", id: "toolu_b"), to: "\(tab).tool.json", at: start.addingTimeInterval(2))
        try write("waiting", to: tab, at: start.addingTimeInterval(2))

        var files = AgentStateFiles()
        let id = try XCTUnwrap(UUID(uuidString: tab))
        var reading = files.read(folder: folder, message: { _ in nil })
        XCTAssertEqual(reading.changed, [id])
        XCTAssertEqual(reading.details[id]?.questions?.map(\.question), ["First?"])
        XCTAssertEqual(reading.details[id]?.question, "First?")

        // Answering the first takes its file away, and the second is next.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("\(tab).ask-toolu_a.json"))
        reading = files.read(folder: folder, message: { _ in nil })
        XCTAssertEqual(reading.details[id]?.questions?.map(\.question), ["Second?"])

        // Nothing changed since, so nothing is reported as changed.
        XCTAssertEqual(files.read(folder: folder, message: { _ in nil }).changed, [])
    }

    /// A question left over from a turn that ended without an answer
    /// isn't on screen any more.
    func testAQuestionFromBeforeTheLatestPromptIsDropped() throws {
        let tab = UUID().uuidString
        let start = Date(timeIntervalSinceNow: -60)
        try write(ask("Old?", id: "toolu_old"), to: "\(tab).ask-toolu_old.json", at: start)
        try write(#"{"prompt":"Never mind"}"#, to: "\(tab).prompt.json", at: start.addingTimeInterval(5))
        try write("working", to: tab, at: start.addingTimeInterval(5))
        var files = AgentStateFiles()
        let id = try XCTUnwrap(UUID(uuidString: tab))
        XCTAssertNil(files.read(folder: folder, message: { _ in nil }).details[id]?.pendingQuestions)
    }

    /// A lone question that takes several answers has its own Submit row.
    /// Right moves to it and Return presses it.
    func testALoneMultipleChoiceQuestionIsSubmitted() throws {
        let question = CompanionQuestion(question: "Which toppings?", options: [.init(label: "Ham"), .init(label: "Olives"), .init(label: "Basil")],
                                         multiSelect: true)
        let steps = try driver.answerSteps(questions: [question], answers: [.init(selected: [0, 2])]).get()
        XCTAssertEqual(steps, [.key(.digit(1)), .key(.digit(3)), .key(.rightArrow), .key(.returnKey)])

        // One with a single answer needs no Submit.
        let single = CompanionQuestion(question: "Which pet?", options: [.init(label: "Cat"), .init(label: "Dog")])
        XCTAssertEqual(try driver.answerSteps(questions: [single], answers: [.init(selected: [1])]).get(), [.key(.digit(2))])
    }

    /// Newer versions of Claude Code word the plan picker's last row
    /// differently. Either way it means "type what to change".
    func testReadsThePlanPickerInBothWordings() {
        let newer = driver.planApproval(in: """
            Would you like to proceed?

            ❯ 1. Yes, and use auto mode
              2. Yes, manually approve edits
              3. Tell Claude what to change
            """)
        XCTAssertEqual(newer?.options.map(\.label), ["Yes, and use auto mode", "Yes, manually approve edits"])
        XCTAssertEqual(newer?.allowsOther, true)

        let older = driver.planApproval(in: """
            Would you like to proceed?

            ❯ 1. Yes, and auto-accept edits (shift+tab)
              2. Yes, and manually approve edits
              3. Type here to tell Claude what to change
            """)
        XCTAssertEqual(older?.options.map(\.label), ["Yes, and auto-accept edits", "Yes, and manually approve edits"])
        XCTAssertEqual(older?.allowsOther, true)
    }

    /// The hint about Full Disk Access is the Mac's. On a host it would
    /// blame macOS whenever 1Password's command line tool has no account.
    func testAHostsHooksLeaveOutTheDiskAccessHint() throws {
        let host = try JSONSerialization.data(withJSONObject: ClaudeHooks.hooks(diskAccessHints: false), options: [.sortedKeys])
        XCTAssertFalse(String(decoding: host, as: UTF8.self).contains("Full Disk Access"))
        let mac = try JSONSerialization.data(withJSONObject: ClaudeHooks.hooks, options: [.sortedKeys])
        XCTAssertTrue(String(decoding: mac, as: UTF8.self).contains("Full Disk Access"))
        // Everything else is the same: a failed question still clears itself.
        let events = try XCTUnwrap(ClaudeHooks.hooks(diskAccessHints: false)["hooks"] as? [String: Any])
        XCTAssertEqual((events["PostToolUseFailure"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(Set(events.keys), Set((ClaudeHooks.hooks["hooks"] as? [String: Any] ?? [:]).keys))
    }
}
