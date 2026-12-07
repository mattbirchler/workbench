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
        #expect(SettingsIndex.search("codex command", shown: { _ in true }).first?.title == "Codex command")
        #expect(SettingsIndex.search("codex zebra", shown: { _ in true }).isEmpty)
        #expect(SettingsIndex.search("   ").isEmpty)
    }

    @Test func rowsThatArentOnThePageArentFound() {
        // A Mac with only Codex: nothing about Claude, and no switch to turn Codex off.
        let codexOnly: (SettingsEntry.Need) -> Bool = { $0 == .codex || $0 == .noClaude }
        #expect(SettingsIndex.search("claude", shown: codexOnly).allSatisfy { !$0.title.contains("Claude") })
        #expect(SettingsIndex.search("claude command", shown: codexOnly).isEmpty)
        #expect(SettingsIndex.search("plan usage", shown: codexOnly).isEmpty)
        #expect(SettingsIndex.search("use codex", shown: codexOnly).isEmpty)
        #expect(SettingsIndex.search("codex command", shown: codexOnly).first?.title == "Codex command")
        #expect(SettingsIndex.search("usage", shown: codexOnly).contains { $0.title == "Usage" })
        // With Claude, they're all back.
        let claudeOnly: (SettingsEntry.Need) -> Bool = { $0 == .claude }
        #expect(SettingsIndex.search("claude command", shown: claudeOnly).first?.title == "Claude command")
        #expect(SettingsIndex.search("codex", shown: claudeOnly).allSatisfy { !$0.title.contains("Codex") })
    }

    @Test func entriesAreUniqueAndOnAPageInTheSidebar() {
        #expect(Set(SettingsIndex.entries.map(\.id)).count == SettingsIndex.entries.count)
        let listed = Set(SettingsHeading.allCases.flatMap(\.sections))
        #expect(listed == Set(SettingsSection.allCases))
        #expect(SettingsHeading.allCases.flatMap(\.sections).count == SettingsSection.allCases.count)
    }
}
