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
