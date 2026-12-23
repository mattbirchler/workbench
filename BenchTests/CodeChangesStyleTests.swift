import BenchKit
import Foundation
import Testing
@testable import Bench

struct CodeChangesStyleTests {
    private func file(_ path: String, _ section: ChangeSection, add: Int, del: Int = 0) -> FileChange {
        FileChange(path: path, kind: .modified, additions: add, deletions: del, section: section)
    }

    @Test func theSettingMovesToAnotherMac() {
        #expect(SettingsTransfer.Section.settings.preferenceKeys.contains(CodeChangesStyle.key))
    }

    @Test func settingsSearchFindsIt() {
        #expect(SettingsIndex.search("code changes").first?.title == "Show code changes as")
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "CodeChangesStyleTests-\(UUID().uuidString)")!
    }

    private func style(in defaults: UserDefaults) -> String? { defaults.string(forKey: CodeChangesStyle.key) }

    @Test func aNewInstallGetsSummaryAndIsNeverAsked() {
        let defaults = defaults()
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "summary")
        // The next launch, with the welcome finished.
        defaults.set(true, forKey: SetupCheck.seenKey)
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "summary")
        #expect(!CodeChangesStyle.shouldAsk(in: defaults))
    }

    @Test func anUpdateKeepsDetailedAndAsksUntilAnswered() {
        let defaults = defaults()
        defaults.set(true, forKey: SetupCheck.seenKey)
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "detailed")
        #expect(CodeChangesStyle.shouldAsk(in: defaults))
        // Quit without answering.
        CodeChangesStyle.settle(in: defaults)
        #expect(CodeChangesStyle.shouldAsk(in: defaults))
        CodeChangesStyle.answer(.summary, in: defaults)
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "summary")
        #expect(!CodeChangesStyle.shouldAsk(in: defaults))
    }

    @Test func keepingDetailedIsntAskedAgain() {
        let defaults = defaults()
        defaults.set(true, forKey: SetupCheck.seenKey)
        CodeChangesStyle.settle(in: defaults)
        CodeChangesStyle.answer(.detailed, in: defaults)
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "detailed")
        #expect(!CodeChangesStyle.shouldAsk(in: defaults))
    }

    @Test func someoneWhoAlreadyPickedIsLeftAlone() {
        let defaults = defaults()
        defaults.set(true, forKey: SetupCheck.seenKey)
        defaults.set("summary", forKey: CodeChangesStyle.key)
        CodeChangesStyle.settle(in: defaults)
        #expect(style(in: defaults) == "summary")
        #expect(!CodeChangesStyle.shouldAsk(in: defaults))
    }

    /// A file with both staged and unstaged edits is one file, with the
    /// lines from both.
    @Test func totalsCountAPartlyStagedFileOnce() {
        let totals = ChangeTotals([file("a.swift", .staged, add: 3, del: 1), file("a.swift", .unstaged, add: 2),
                                   file("b.swift", .unstaged, add: 5, del: 4)])
        #expect(totals == ChangeTotals(files: 2, additions: 10, deletions: 5))
        #expect(ChangeTotals([]).files == 0)
    }

    /// Only today's pages are worth trying now, newest first, and a few at most.
    @Test func thingsToTryAreTodaysNewestPages() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let day = Calendar.current.startOfDay(for: now)
        let links = [ArtifactLink(url: "old", title: "Old", updated: day.addingTimeInterval(-60))]
            + (1...4).map { ArtifactLink(url: "\($0)", title: "\($0)", updated: day.addingTimeInterval(Double($0) * 60)) }
        #expect(links.toTry(now: now).map(\.url) == ["4", "3", "2"])
    }
}

struct LatestReplyTests {
    /// The summary draws the reply's Markdown, so its line breaks stay.
    @Test func theClosingWordsKeepTheirMarkdown() {
        let reply = "\nLive in [#251](https://github.com/a/b/pull/251).\n\n- **Fixed:** three pages\n"
        #expect(AgentStateWatcher.closing(of: reply) == "Live in [#251](https://github.com/a/b/pull/251).\n\n- **Fixed:** three pages")
        #expect(AgentStateWatcher.closing(of: String(repeating: "a", count: 5000)).count == 1200)
    }
}
