import Foundation
import Testing
@testable import Bench

/// Which Claude account is main, and what taking one off the list leaves
/// behind. All on made-up accounts: nothing here reads a real one.
struct ClaudeAccountListTests {
    private let work = ClaudeProfile(id: UUID(), name: "Work", folder: "/tmp/me/.claude-work")
    private let side = ClaudeProfile(id: UUID(), name: "Side", folder: "/tmp/me/.claude-side")
    private let standard = ClaudeProfile.standardID

    private func list() -> AccountList<ClaudeProfile> {
        var list = AccountList<ClaudeProfile>()
        list.add(work)
        list.add(side)
        return list
    }

    private func reloaded(_ list: AccountList<ClaudeProfile>) throws -> AccountList<ClaudeProfile> {
        try JSONDecoder().decode(AccountList<ClaudeProfile>.self, from: JSONEncoder().encode(list))
    }

    @Test func aFileFromBeforeKeepsItsAccounts() throws {
        let json = """
        {"profiles":[{"id":"\(standard.uuidString)","name":"Personal"},
                     {"id":"\(work.id.uuidString)","name":"Work","folder":"/tmp/me/.claude-work","madeByWorkbench":true}],
         "ignored":["/tmp/me/.claude-old"],"newlyFound":["\(work.id.uuidString)"]}
        """
        let list = try JSONDecoder().decode(AccountList<ClaudeProfile>.self, from: Data(json.utf8))
        #expect(list.main.id == standard)
        #expect(list.profiles.map(\.name) == ["Personal", "Work"])
        #expect(list.ignored == ["/tmp/me/.claude-old"])
        #expect(list.newlyFound == [work.id])
        #expect(list.removed.isEmpty)
    }

    @Test func anyAccountCanBeMain() throws {
        var list = list()
        list.makeMain(work.id)
        list = try reloaded(list)
        #expect(list.main.id == work.id)
        #expect(list.offered(nil).id == work.id)
        #expect(list.offered(side.id).id == side.id)
        // Where the accounts keep things doesn't move with the tag.
        #expect(list.main.folder == work.folder)
        #expect(list.profile(standard).folder == nil)
        #expect(list.profile(standard).keychainService == "Claude Code-credentials")
        #expect(list.profile(standard).statusFile.lastPathComponent == "claude-status.json")
        // And it can go back.
        list.makeMain(standard)
        #expect(try reloaded(list).main.id == standard)
    }

    @Test func anAccountCalledMainIsRenamedWhenItIsnt() {
        var list = list()
        list.makeMain(work.id)
        #expect(list.profile(standard).name == "Account 1")

        var named = self.list()
        named.rename(standard, to: "Personal")
        named.makeMain(work.id)
        #expect(named.profile(standard).name == "Personal")
    }

    @Test func theMainAccountCantBeRemoved() {
        var list = list()
        list.remove(standard)
        list.makeMain(work.id)
        list.remove(work.id)
        #expect(list.profiles.count == 3)
    }

    @Test func removingTheFirstAccountKeepsItsConversations() throws {
        var list = list()
        list.makeMain(work.id)
        list.remove(standard)
        list = try reloaded(list)
        #expect(list.profiles.map(\.id) == [work.id, side.id])
        #expect(list.offered(standard).id == work.id)
        // Still known, for its open tabs and past sessions.
        #expect(list.known.contains { $0.isStandard })
        #expect(list.profile(standard).id == standard)
        #expect(list.profile(ofTab: standard, project: nil).id == standard)

        list.restore(standard)
        list = try reloaded(list)
        #expect(list.profiles.map(\.id) == [standard, work.id, side.id])
        #expect(list.removed.isEmpty)
        #expect(list.main.id == work.id)
    }

    @Test func aRemovedAccountComesBackAsItself() throws {
        var list = list()
        list.remove(work.id)
        #expect(list.ignored == [work.folder])
        list = try reloaded(list)
        list.restore(work.id)
        #expect(list.profile(work.id) == work)
        #expect(list.profiles.contains(work))
        #expect(list.ignored.isEmpty)
    }

    /// Tabs saved before tabs kept their account ran under `~/.claude`.
    @Test func anOldTabStaysWithTheStandardAccount() {
        var list = list()
        list.makeMain(work.id)
        #expect(list.profile(ofTab: nil, project: nil).id == standard)
        #expect(list.profile(ofTab: UUID(), project: nil).id == standard)
        #expect(list.profile(ofTab: nil, project: side.id).id == side.id)
        #expect(list.profile(ofTab: side.id, project: work.id).id == side.id)
    }

    @Test func aFileWithNoAccountsStillHasOne() throws {
        let list = try JSONDecoder().decode(AccountList<ClaudeProfile>.self, from: Data(#"{"profiles":[],"ignored":[]}"#.utf8))
        #expect(list.profiles.map(\.id) == [standard])
        #expect(list.main.id == standard)
    }
}
