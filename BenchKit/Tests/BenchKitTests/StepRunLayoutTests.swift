import Foundation
import Testing
@testable import BenchKit

struct StepRunLayoutTests {
    private func read(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .tool, text: "Reading a.swift", detail: "/p/a.swift", toolName: "Read", toolUseID: id)
    }

    private func edit(_ id: String, _ path: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .tool, text: "Editing", detail: path, toolName: "Edit",
                          edit: ToolEdit(removed: ["a"], added: ["b"], removedCount: 1, addedCount: 1, isNewFile: false), toolUseID: id)
    }

    private func command(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .tool, text: "Ran the tests", detail: "swift test", toolName: "Bash", toolUseID: id)
    }

    @Test func readsEditsAndCommandsShareOneThread() {
        let pieces = StepRunLayout.pieces(for: [read("1"), read("2"), edit("3", "/p/a.swift"), command("4"), read("5")])
        #expect(pieces == [.thread([
            .quiet([read("1"), read("2")]),
            .edit([edit("3", "/p/a.swift")]),
            .command(command("4")),
            .quiet([read("5")]),
        ])])
    }

    @Test func editsToOneFileInARowShareALine() {
        let pieces = StepRunLayout.pieces(for: [edit("1", "/p/a.swift"), edit("2", "/p/a.swift"), edit("3", "/p/b.swift"), edit("4", "/p/a.swift")])
        #expect(pieces == [.thread([
            .edit([edit("1", "/p/a.swift"), edit("2", "/p/a.swift")]),
            .edit([edit("3", "/p/b.swift")]),
            .edit([edit("4", "/p/a.swift")]),
        ])])
    }

    @Test func aStepBetweenTwoEditsKeepsThemApart() {
        let pieces = StepRunLayout.pieces(for: [edit("1", "/p/a.swift"), read("2"), edit("3", "/p/a.swift")])
        #expect(pieces == [.thread([.edit([edit("1", "/p/a.swift")]), .quiet([read("2")]), .edit([edit("3", "/p/a.swift")])])])
    }

    /// A skill being loaded keeps a line to itself, so it can't fold away
    /// with a long stretch of reading.
    @Test func aSkillGetsItsOwnLine() {
        let skill = TranscriptMessage(id: "2", role: .tool, text: "Loading the matt skill", detail: "matt", toolName: "Skill", toolUseID: "2")
        let pieces = StepRunLayout.pieces(for: [read("1"), skill, read("3")])
        #expect(pieces == [.thread([.quiet([read("1")]), .skill(skill), .quiet([read("3")])])])
        #expect(StepWording(step: skill, isLive: false).verb == "Loaded skill")
        #expect(StepWording(step: skill, isLive: false).target == "matt")
    }

    @Test func aSkillIsNamedInItsWording() {
        #expect(ToolWording.describe(tool: "Skill", input: ["skill": "matt"]) == "Loading the matt skill")
        #expect(ToolWording.describe(tool: "Skill", input: [:]) == "Loading a skill")
        #expect(ToolWording.past("Loading the matt skill") == "Loaded the matt skill")
        #expect(ToolWording.detail(tool: "Skill", input: ["skill": "matt", "args": "x"]) == "matt")
        // What an older Mac sends a newer phone.
        #expect(StepWording.skillName(#"{"skill":"matt"}"#) == "matt")
    }

    @Test func aPlanBreaksTheThread() {
        let plan = TranscriptMessage(id: "2", role: .tool, text: "Plan", toolName: "ExitPlanMode", toolUseID: "2", plan: "# Plan")
        let pieces = StepRunLayout.pieces(for: [read("1"), plan, read("3")])
        #expect(pieces == [.thread([.quiet([read("1")])]), .plan(plan), .thread([.quiet([read("3")])])])
    }

    /// A thread's id is its first step's, so it keeps its place and its
    /// open lines as more steps join it.
    @Test func aThreadKeepsItsIDAsItGrows() {
        let short = StepRunLayout.pieces(for: [read("1")])
        let long = StepRunLayout.pieces(for: [read("1"), edit("2", "/p/a.swift"), command("3")])
        #expect(short.map(\.id) == long.map(\.id))
    }

    @Test func toDoListUpdatesAreNotTurns() {
        let todo = TranscriptMessage(id: "1", role: .tool, text: "Updating its to-do list", toolName: "TodoWrite", toolUseID: "1")
        let task = TranscriptMessage(id: "2", role: .tool, text: "Updating its to-do list", toolName: "TaskUpdate", toolUseID: "2")
        #expect(TranscriptTurn.group([todo, task]).isEmpty)
        let turns = TranscriptTurn.group([todo, read("3"), task])
        #expect(turns.count == 1)
        guard case .steps(let steps) = turns.first?.kind else {
            Issue.record("expected a run of steps")
            return
        }
        #expect(steps.map(\.id) == ["3"])
    }
}

#if os(macOS)
extension StepRunLayoutTests {
    @Test func finishedLookupsGroupAroundFailuresAndKeepTheLiveStepVisible() {
        let search = TranscriptMessage(id: "2", role: .tool, text: "Searching", toolName: "Grep", toolUseID: "2")
        let steps = [read("1"), search, read("3"), read("4"), read("5"), read("6")]
        let error = TranscriptMessage(id: "r3", role: .tool, text: "Missing", resultOf: "3", isError: true)
        let groups = LookupGroup.groups(steps, results: ["3": error], liveID: "6")
        #expect(groups.map(\.summary) == ["1 read · 1 search", nil, "2 reads", nil])
        #expect(groups.flatMap(\.steps) == steps)
        #expect(groups.map(\.id) == ["1", "3", "4", "6"])
    }

    @Test func questionsCommandsAndStoppedLookupsNeverDisappearInSummaries() {
        let question = TranscriptMessage(id: "2", role: .tool, text: "Ask", toolName: "AskUserQuestion")
        let steps = [read("1"), question, read("3"), command("4"), read("5"), read("6")]
        let stopped = TranscriptMessage(id: "r6", role: .tool, text: "[Request interrupted]", resultOf: "6", isError: true)
        let groups = LookupGroup.groups(steps, results: ["6": stopped], liveID: nil)
        #expect(groups.allSatisfy { $0.summary == nil })
        #expect(groups.flatMap(\.steps) == steps)
    }
}
#endif
