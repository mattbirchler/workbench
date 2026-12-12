import Foundation
import Testing
@testable import BenchKit

private let diff = """
diff --git a/Recipes/RecipeStore.swift b/Recipes/RecipeStore.swift
index 1111111..2222222 100644
--- a/Recipes/RecipeStore.swift
+++ b/Recipes/RecipeStore.swift
@@ -46,5 +46,5 @@ final class RecipeStore {
     func save() throws {
         let encoder = JSONEncoder()
-        try encoder.encode(recipes).write(to: file)
+        try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)
     }
 }
diff --git a/Recipes/ShoppingList.swift b/Recipes/ShoppingList.swift
new file mode 100644
index 0000000..3333333
--- /dev/null
+++ b/Recipes/ShoppingList.swift
@@ -0,0 +1,3 @@
+final class ShoppingList {
+    var items: [Item] = []
+}
diff --git a/package-lock.json b/package-lock.json
index 4444444..5555555 100644
--- a/package-lock.json
+++ b/package-lock.json
@@ -1,2 +1,2 @@
-  "version": "1.0.0",
+  "version": "1.1.0",
diff --git a/icon.png b/icon.png
new file mode 100644
index 0000000..6666666
Binary files /dev/null and b/icon.png differ
"""

private let reply = """
Here you go:
```json
{"headline": "Adds a shopping list — with a button on each recipe.",
 "risk": "some", "risk_note": "One change touches how recipes are saved.",
 "changes": ["Each recipe has a new button.", "  "],
 "concerns": [
   {"level": "minor", "title": "No tests for the screen", "what": "The new screen has no tests."},
   {"level": "check", "title": "The saved file format changed", "what": "The list is saved with the recipes.",
    "why": "Older versions can't read it.", "how_to_check": "Open the app with your recipes.",
    "file": "Recipes/RecipeStore.swift", "quote": "+try encoder.encode(Saved(recipes: recipes, list: list.items)).write(to: file)"}
 ],
 "untouched": "Sync and settings are unchanged."}
```
"""

@Test func parsesAReplyWithWordsAroundIt() throws {
    let brief = try PullRequestBrief.parse(reply)
    #expect(brief.headline == "Adds a shopping list, with a button on each recipe.")
    #expect(brief.risk == .some)
    #expect(brief.changes == ["Each recipe has a new button."])
    // The one to check comes first, whatever order the model used.
    #expect(brief.concerns.map(\.level) == [.check, .minor])
    #expect(brief.concerns.map(\.id) == [0, 1])
    #expect(brief.concerns[0].howToCheck == "Open the app with your recipes.")
    #expect(brief.untouched == "Sync and settings are unchanged.")
}

@Test func aReplyWithNoHeadlineIsAnError() {
    #expect(throws: PullRequestBrief.ParseError.self) { try PullRequestBrief.parse(#"{"risk": "low"}"#) }
    #expect(throws: PullRequestBrief.ParseError.self) { try PullRequestBrief.parse("I can't help with that.") }
}

@Test func aMissingRiskGoesByTheConcerns() throws {
    let calm = try PullRequestBrief.parse(#"{"headline": "Fixes a typo."}"#)
    #expect(calm.risk == .low)
    #expect(calm.concerns.isEmpty)
    let worth = try PullRequestBrief.parse(#"{"headline": "Changes saving.", "concerns": [{"level": "check", "title": "Format changed"}]}"#)
    #expect(worth.risk == .some)
}

@Test func theQuestionListsEveryFileAndLeavesOutNoise() {
    let input = PullRequestBrief.input(title: "Add a shopping list", branch: "shopping-list", base: "main",
                                       commits: ["Add the model", "Save the list"], diff: diff)
    #expect(input.skipped == ["package-lock.json", "icon.png"])
    #expect(input.shortened.isEmpty)
    #expect(input.text.contains("Branch: shopping-list into main"))
    #expect(input.text.contains("M Recipes/RecipeStore.swift (+1 -1)"))
    #expect(input.text.contains("A Recipes/ShoppingList.swift (+3 -0)"))
    #expect(input.text.contains("M package-lock.json (+1 -1, not shown)"))
    #expect(input.text.contains("A icon.png (binary, not shown)"))
    #expect(input.text.contains("+final class ShoppingList {"))
    #expect(!input.text.contains("\"version\": \"1.1.0\""))
}

@Test func aBigDiffIsCutToItsBudget() {
    let long = (0..<400).map { "+let value\($0) = \($0)" }.joined(separator: "\n")
    let big = ["a", "b", "c"].map { "diff --git a/\($0).swift b/\($0).swift\n--- a/\($0).swift\n+++ b/\($0).swift\n@@ -0,0 +1,400 @@\n\(long)" }
        .joined(separator: "\n")
    let input = PullRequestBrief.input(title: "Big", branch: nil, base: nil, commits: [], diff: big, budget: 3_000, perFile: 2_000)
    // The first is capped, the second gets what's left, the third nothing.
    #expect(input.shortened == ["a.swift", "b.swift", "c.swift"])
    #expect(input.text.contains("M c.swift (+400 -0)"))
    #expect(input.text.count < 4_000)
    #expect(input.text.contains("some files are shown in part"))
}

@Test func theCodeBesideAConcernComesFromTheRealDiff() throws {
    let brief = try PullRequestBrief.parse(reply)
    let review = ReviewDiff(parsing: diff)
    let lines = try #require(PullRequestBrief.excerpt(for: brief.concerns[0], in: review))
    #expect(lines.map(\.kind) == [.context, .removed, .added, .context])
    #expect(lines[2].text.contains("Saved(recipes: recipes"))
    // No file, or a line that isn't there: nothing, rather than made-up code.
    #expect(PullRequestBrief.excerpt(for: brief.concerns[1], in: review) == nil)
    var wrong = brief.concerns[0]
    wrong.quote = "try everything.delete()"
    #expect(PullRequestBrief.excerpt(for: wrong, in: review) == nil)
}
