import Testing
@testable import BenchKit

@Test func twoPromptsThatStartAlikeGetDifferentBranches() {
    let first = BranchNames.suggest(from: "Add dark mode toggle to settings")
    let second = BranchNames.suggest(from: "Add dark mode toggle to the menu bar")
    #expect(first == second)
    #expect(BranchNames.unused(second, taken: [first]) == "feat/add-dark-mode-toggle-2")
}

@Test func freeNameIsKept() {
    #expect(BranchNames.unused("feat/export", taken: ["feat/other"]) == "feat/export")
}

@Test func countsPastEveryTakenSuffix() {
    #expect(BranchNames.unused("feat/export", taken: ["feat/export", "feat/export-2", "feat/export-3"]) == "feat/export-4")
}

@Test func takenCanBeAnyCheck() {
    // Like a worktree folder that's in the way though no branch has the name.
    #expect(BranchNames.unused("fix/crash") { $0 == "fix/crash" } == "fix/crash-2")
}

@Test func agentReplyBecomesBranchName() {
    #expect(BranchNames.name(inReply: "feat/hide-sidebar-sections") == "feat/hide-sidebar-sections")
    #expect(BranchNames.name(inReply: "`fix/Login_Crash`\n") == "fix/login-crash")
    #expect(BranchNames.name(inReply: "\n\"hide-sidebar-sections\"") == "feat/hide-sidebar-sections")
    #expect(BranchNames.name(inReply: "bugfix/sidebar/selection") == "fix/sidebar-selection")
}

@Test func agentReplyThatIsNotANameIsDropped() {
    #expect(BranchNames.name(inReply: "") == nil)
    #expect(BranchNames.name(inReply: "Sure! Here is a branch name: feat/x") == nil)
    #expect(BranchNames.name(inReply: "feat/") == nil)
}

@Test func longAgentNameIsCutAtAWord() {
    let name = BranchNames.name(inReply: "feat/reorganize-internationalization-configuration-infrastructure")
    #expect(name == "feat/reorganize-internationalization")
    #expect(BranchNames.name(inReply: "feat/one-two-three-four-five-six-seven") == "feat/one-two-three-four-five")
}

@Test func shortPromptsKeepTheirOwnWords() {
    #expect(!BranchNames.isWorthAsking("Fix the login crash"))
    #expect(BranchNames.isWorthAsking("I think we need to think about cleaning up the sidebar"))
}
