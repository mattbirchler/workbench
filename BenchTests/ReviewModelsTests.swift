import AppKit
import BenchKit
import Foundation
import Testing
@testable import Bench

/// Who writes a pull request's reviews: your pick while it still exists,
/// and Workbench's otherwise.
@MainActor
struct ReviewModelsTests {
    private let candidates = [
        ReviewModels.Candidate(agent: .claude, name: "Claude", models: ModelChoice.all),
        ReviewModels.Candidate(agent: .codex, name: "Codex", models: [ModelChoice(alias: "gpt-soul", name: "GPT Soul"),
                                                                      ModelChoice(alias: "gpt-luna", name: "GPT Luna")]),
    ]

    @Test func leftAloneABasicReviewGoesToTheAgentsQuickModel() {
        let reviewer = ReviewModels.reviewer(for: .basic, saved: nil, candidates: candidates, automatic: .claude)
        #expect(reviewer == .init(agent: .claude, model: nil, name: "Claude"))
        #expect(ReviewModelMenu.label(reviewer) == "Claude's quick model")
    }

    @Test func leftAloneADeepReviewGoesToTheAgentsSmartestModel() {
        #expect(ReviewModels.reviewer(for: .deep, saved: "", candidates: candidates, automatic: .claude)
                == .init(agent: .claude, model: "fable", name: "Claude Fable"))
        #expect(ReviewModels.reviewer(for: .deep, saved: nil, candidates: candidates, automatic: .codex)
                == .init(agent: .codex, model: "gpt-soul", name: "Codex GPT Soul"))
    }

    @Test func yourPickCanBeAnotherAgentsModel() {
        let saved = ReviewModels.value(agent: .codex, model: "gpt-soul")
        #expect(saved == "codex/gpt-soul")
        for kind in [ReviewModels.Kind.basic, .deep] {
            #expect(ReviewModels.reviewer(for: kind, saved: saved, candidates: candidates, automatic: .claude)
                    == .init(agent: .codex, model: "gpt-soul", name: "Codex GPT Soul", isChosen: true))
        }
        #expect(ReviewModels.reviewer(for: .deep, saved: "claude/opus", candidates: candidates, automatic: .claude).name == "Claude Opus")
    }

    @Test func aPickThatIsGoneFallsBackToWorkbenchs() {
        // A model the agent no longer lists, and an agent that's been turned off.
        for saved in ["claude/retired", "antigravity/gemini-4-neon", "nonsense", "claude/"] {
            #expect(ReviewModels.reviewer(for: .deep, saved: saved, candidates: candidates, automatic: .claude)
                    == .init(agent: .claude, model: "fable", name: "Claude Fable"))
        }
    }

    @Test func anAgentThatCantWriteThisKindHandsItToTheStandardOne() {
        let onlyClaude = [candidates[0]]
        #expect(ReviewModels.reviewer(for: .deep, saved: nil, candidates: onlyClaude, automatic: .antigravity).agent == .claude)
    }

    @Test func aModelListNotReadYetKeepsYourPick() {
        let unread = [candidates[0], ReviewModels.Candidate(agent: .codex, name: "Codex", models: [])]
        #expect(ReviewModels.reviewer(for: .deep, saved: "codex/gpt-soul", candidates: unread, automatic: .claude)
                == .init(agent: .codex, model: "gpt-soul", name: "Codex", isChosen: true))
    }

    @Test func aNamedModelIsTheOneRun() {
        let claude = ClaudeBackground()
        #expect(claude.oneShot(instructions: "x", model: .named("opus"), profile: .standard()).arguments.starts(with: ["-p", "--model", "opus"]))
        #expect(claude.deepReview(instructions: "x", model: "sonnet", profile: .standard())?.arguments.starts(with: ["-p", "--model", "sonnet"]) == true)
        #expect(claude.deepReview(instructions: "x", model: nil, profile: .standard())?.arguments.starts(with: ["-p", "--model", "fable"]) == true)
        let codex = CodexBackground()
        let quick = codex.oneShot(instructions: "x", model: .named("gpt-soul"), profile: .standard())
        #expect(quick.arguments.contains("gpt-soul") && quick.replyModel == "gpt-soul")
        let deep = codex.deepReview(instructions: "x", model: "gpt-luna", profile: .standard())
        #expect(deep?.arguments.contains("gpt-luna") == true && deep?.replyModel == "gpt-luna")
        let agy = AntigravityBackground().oneShot(instructions: "x", model: .named("gemini-4-neon"), profile: .standard())
        #expect(agy.arguments.suffix(2) == ["--model", "gemini-4-neon"])
    }

    @Test func onlyOneAndTwoOnTheirOwnStartAReview() {
        #expect(ReviewKeys.number(characters: "1", modifiers: []) == 1)
        #expect(ReviewKeys.number(characters: "2", modifiers: [.numericPad]) == 2)
        #expect(ReviewKeys.number(characters: "3", modifiers: []) == nil)
        #expect(ReviewKeys.number(characters: "1", modifiers: [.command]) == nil)
        #expect(ReviewKeys.number(characters: "2", modifiers: [.control]) == nil)
    }
}
