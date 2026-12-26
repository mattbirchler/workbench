import Testing
@testable import BenchKit

struct AgentRowNameTests {
    @Test func theTitleWinsOverTheBranch() {
        #expect(AgentRowName.name(title: "Launch at login", branch: "feat/192-launch-at-login", pill: "#192") == "Launch at login")
        #expect(AgentRowName.name(title: "  ", branch: "feat/192-launch-at-login", pill: "#192") == "launch-at-login")
        #expect(AgentRowName.name(title: nil, branch: nil) == nil)
    }

    @Test func aBranchLosesItsKindAndTheNumberThePillShows() {
        #expect(AgentRowName.tidy(branch: "feat/119-settings-tabs", pill: "#119") == "settings-tabs")
        #expect(AgentRowName.tidy(branch: "fix/43_no_photo_crash", pill: "#43") == "no_photo_crash")
        #expect(AgentRowName.tidy(branch: "Feature/dark-mode") == "dark-mode")
    }

    @Test func aNumberShownNowhereElseStays() {
        #expect(AgentRowName.tidy(branch: "fix/43-no-photo-crash") == "43-no-photo-crash")
        #expect(AgentRowName.tidy(branch: "fix/43-no-photo-crash", pill: "#4") == "43-no-photo-crash")
        #expect(AgentRowName.tidy(branch: "feat/1192-launch", pill: "#192") == "1192-launch")
    }

    @Test func aLinearBranchLosesTheNameAndTheTicket() {
        #expect(AgentRowName.tidy(branch: "matt/eng-412-sidebar-flickers", pill: "ENG-412") == "sidebar-flickers")
        #expect(AgentRowName.tidy(branch: "matt/eng-412-sidebar-flickers") == "matt/eng-412-sidebar-flickers")
    }

    @Test func whatIsLeftIsNeverEmpty() {
        #expect(AgentRowName.tidy(branch: "feat/119", pill: "#119") == "119")
        #expect(AgentRowName.tidy(branch: "fix", pill: nil) == "fix")
        #expect(AgentRowName.tidy(branch: "main") == "main")
        #expect(AgentRowName.tidy(branch: "release/1.2") == "release/1.2")
        #expect(AgentRowName.tidy(branch: "pr-48") == "pr-48")
    }
}
