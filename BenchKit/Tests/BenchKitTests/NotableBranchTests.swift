import Testing
@testable import BenchKit

struct NotableBranchTests {
    @Test func namesABranchThatIsNotTheDefault() {
        #expect(NotableBranch.pick("feat/x", base: "origin/main") == "feat/x")
        #expect(NotableBranch.pick("feat/x", base: "main") == "feat/x")
        #expect(NotableBranch.pick("feat/x", base: nil) == "feat/x")
        #expect(NotableBranch.pick("main", base: "origin/develop") == "main")
    }

    @Test func saysNothingOnTheDefaultBranch() {
        #expect(NotableBranch.pick("main", base: "origin/main") == nil)
        #expect(NotableBranch.pick("main", base: "main") == nil)
        #expect(NotableBranch.pick("master", base: nil) == nil)
        #expect(NotableBranch.pick("release/1.0", base: "origin/release/1.0") == nil)
        // A detached HEAD has no branch to name.
        #expect(NotableBranch.pick(nil, base: "origin/main") == nil)
    }

    @Test func dropsOnlyTheRemote() {
        #expect(NotableBranch.withoutRemote("origin/release/1.0") == "release/1.0")
        #expect(NotableBranch.withoutRemote("fork/main", remote: "fork") == "main")
        #expect(NotableBranch.withoutRemote("release/1.0") == "release/1.0")
    }
}
