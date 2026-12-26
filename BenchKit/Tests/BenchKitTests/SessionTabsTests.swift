import Foundation
import Testing
@testable import BenchKit

struct SessionTabsTests {
    private func session(_ title: String, _ activity: ActivityKind = .idle, prompt: String? = nil,
                         action: String? = nil, question: String? = nil, summary: String? = nil) -> CompanionSession {
        CompanionSession(id: UUID(), title: title, activity: activity, prompt: prompt, action: action,
                         question: question, summary: summary)
    }

    @Test func idleTabsAreListedBesideABusyOne() {
        let sessions = [session("Add a list", .working, action: "Editing List.swift"), session("Claude")]
        let tabs = sessions.tabs
        #expect(tabs.map(\.id) == sessions.map(\.id))
        #expect(tabs.map(\.activity) == [.working, .idle])
        #expect(tabs.map(\.name) == ["Add a list", "Claude"])
        #expect(tabs.map(\.detail) == ["Editing List.swift", nil])
    }

    @Test func onlyNamesThatMatchAreNumbered() {
        let names = [session("Claude"), session("Fix the crash"), session("Claude "), session("")].tabs.map(\.name)
        #expect(names == ["Claude 1", "Fix the crash", "Claude 2", "Claude 3"])
    }

    @Test func detailFollowsActivity() {
        func detail(_ activity: ActivityKind) -> String? {
            [session("Claude", activity, prompt: "Asked", action: "Doing", question: "Which?", summary: "Did")].tabs[0].detail
        }
        #expect(detail(.working) == "Doing")
        #expect(detail(.remoteWorking) == "Doing")
        #expect(detail(.waiting) == "Which?")
        #expect(detail(.done) == "Did")
        #expect(detail(.attention) == "Did")
        #expect(detail(.idle) == "Did")
    }

    @Test func detailFallsBackToThePromptOnOneLine() {
        #expect([session("Claude", prompt: "\n  \n  Fix the crash \nand test it")].tabs[0].detail == "Fix the crash")
        #expect([session("Claude", prompt: " \n ")].tabs[0].detail == nil)
    }
}
