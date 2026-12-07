import Testing
@testable import Bench

struct UsageFormatTests {
    @Test(arguments: [
        (999, "999"),
        (270_000, "270K"),
        (999_499, "999K"),
        (999_500, "1.0M"),
        (9_949_999, "9.9M"),
        (9_950_000, "10M"),
        (40_000_000, "40M"),
        (999_499_999, "999M"),
        (999_500_000, "1.0B"),
        (8_400_000_000, "8.4B"),
    ])
    func formatsTokens(value: Int, expected: String) {
        #expect(UsageFormat.tokens(value) == expected)
    }
}

/// What the Usage page says, given which agents the usage came from.
@MainActor
struct UsageWordingTests {
    private func range(_ models: [String], prefersTokens: Bool = false) -> UsageRange {
        let today = UsageLedger.dayFormatter.string(from: .now)
        var buckets: [UsageBucket: UsageTally] = [:]
        for model in models {
            buckets[UsageBucket(day: today, model: model, folder: "/tmp/x")] =
                UsageTally(requests: 1, input: 1000, output: 500, cost: ModelPrice.price(for: model) == nil ? 0 : 1.5)
        }
        return UsageRange(days: 7, buckets: buckets, prefersTokens: prefersTokens)
    }

    @Test func claudeAloneReadsAsItAlwaysHas() {
        let claude = range(["claude-opus-5-5"])
        #expect(claude.hasPrices && !claude.hasUnpriced && !claude.showsTokens)
        #expect(UsageView.subtitle(claude) == "at Claude API prices in the last 7 days")
        #expect(UsageView.footnote(hasPrices: true, unpricedAgents: []).hasPrefix("Estimated from the session logs Claude Code keeps"))
    }

    @Test func codexAloneIsInTokensWithNoClaudePrices() {
        let codex = range(["gpt-5.5"])
        #expect(!codex.hasPrices && codex.hasUnpriced)
        // Asked for cost, shown tokens: there's nothing to price.
        #expect(codex.showsTokens)
        #expect(UsageView.subtitle(codex) == "tokens in the last 7 days")
        let note = UsageView.footnote(hasPrices: false, unpricedAgents: ["Codex"])
        #expect(note.hasPrefix("Codex usage comes from") && !note.contains("Claude") && !note.contains("Anthropic"))
    }

    @Test func bothSayTheCostIsClaudesOnly() {
        let both = range(["claude-opus-5-5", "gpt-5.5"])
        #expect(both.hasPrices && both.hasUnpriced && !both.showsTokens)
        #expect(UsageView.subtitle(both) == "for Claude at API prices in the last 7 days")
        #expect(UsageView.subtitle(range(["claude-opus-5-5", "gpt-5.5"], prefersTokens: true)).hasSuffix("for Claude at API prices"))
        let note = UsageView.footnote(hasPrices: true, unpricedAgents: ["Codex"])
        #expect(note.contains("Claude Code usage") && note.contains("Codex usage"))
    }

    @Test func codexModelsReadTheWayCodexNamesThem() {
        #expect(ContextUsage.modelName("gpt-6.2-sol") == "GPT-6.2 Sol")
        #expect(ContextUsage.modelName("claude-opus-5-5") == "Opus 5.5")
        #expect(ModelFamily(model: "gpt-6.2-sol") == .gpt && ModelFamily(model: "GPT-6 Luna").name == "GPT")
        #expect(ModelFamily(model: "claude-opus-5-5") == .opus)
    }

    @Test func aProjectWithNoPricedUsageHasNoCost() {
        let today = UsageLedger.dayFormatter.string(from: .now)
        let buckets: [UsageBucket: UsageTally] = [
            UsageBucket(day: today, model: "claude-opus-5-5", folder: "/a"): UsageTally(requests: 1, input: 1000, cost: 2),
            UsageBucket(day: today, model: "gpt-6.2-sol", folder: "/b"): UsageTally(requests: 1, input: 3000),
        ]
        let cost = UsageRange(days: 7, buckets: buckets)
        #expect(cost.pricedFolders == ["/a"])
        // In the cost view only what has a price is drawn and shared out.
        #expect(cost.chartFamilies == [.opus])
        #expect(cost.share(cost.byFolder["/a"]!) == 1 && cost.share(cost.byFolder["/b"]!) == 0)
        #expect(cost.byModel.first?.id == "claude-opus-5-5")
        // In tokens, everything counts by its tokens.
        let tokens = UsageRange(days: 7, buckets: buckets, prefersTokens: true)
        #expect(tokens.chartFamilies == [.opus, .gpt])
        #expect(tokens.share(tokens.byFolder["/b"]!) == 0.75)
        #expect(tokens.byModel.first?.id == "gpt-6.2-sol")
    }
}
