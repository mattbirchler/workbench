import Testing
@testable import Bench

struct SettingsIndexTests {
    @Test func findsARowByItsTitle() {
        let found = SettingsIndex.search("worktrees go")
        #expect(found.first?.title == "Where new worktrees go")
        #expect(found.first?.page == .claude)
        #expect(found.first?.isAdvanced == true)
    }

    @Test func findsARowByAnotherWordForIt() {
        #expect(SettingsIndex.search("telemetry").map(\.title) == ["Share anonymous usage data"])
        #expect(SettingsIndex.search("apns").first?.page == .notifications)
    }

    @Test func titlesComeBeforeKeywords() {
        // "Linear" is a title; nothing that only mentions it may outrank it.
        #expect(SettingsIndex.search("linear").first?.title == "Linear")
        #expect(SettingsIndex.search("LINEAR").first?.title == "Linear")
    }

    @Test func aPageNameFindsItsRows() {
        let found = SettingsIndex.search("dictation")
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.page == .dictation })
    }

    @Test func everyWordHasToMatch() {
        let codex = SettingsIndex.search("codex command").first
        #expect(codex?.title == "Codex command")
        #expect(codex?.isAdvanced == false)
        let agy = SettingsIndex.search("antigravity command").first
        #expect(agy?.title == "Antigravity command")
        #expect(agy?.isAdvanced == false)
        #expect(SettingsIndex.search("codex zebra").isEmpty)
        #expect(SettingsIndex.search("   ").isEmpty)
    }

    @Test func entriesAreUniqueAndOnAPageInTheSidebar() {
        #expect(Set(SettingsIndex.entries.map(\.id)).count == SettingsIndex.entries.count)
        let listed = Set(SettingsHeading.allCases.flatMap(\.sections))
        #expect(listed == Set(SettingsSection.allCases))
        #expect(SettingsHeading.allCases.flatMap(\.sections).count == SettingsSection.allCases.count)
    }
}
