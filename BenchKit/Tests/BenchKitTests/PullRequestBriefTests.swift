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
    // Too big between them, so each gets an even share of the room.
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

@Test func theDiffSaysWhereTheChangeIsAndWhatItDidToTests() {
    let more = diff + """

    diff --git a/RecipesTests/ShoppingListTests.swift b/RecipesTests/ShoppingListTests.swift
    new file mode 100644
    --- /dev/null
    +++ b/RecipesTests/ShoppingListTests.swift
    @@ -0,0 +1,3 @@
    +@Test func addingARecipeAddsItsIngredients() {}
    +    func testCheckedItemsStayChecked() {}
    +let notATest = 1
    diff --git a/Recipes/Old.swift b/Recipes/Old.swift
    deleted file mode 100644
    --- a/Recipes/Old.swift
    +++ /dev/null
    @@ -1,2 +0,0 @@
    -struct Old {}
    -struct Older {}
    """
    let facts = PullRequestFacts(diff: ReviewDiff(parsing: more))
    // The lockfile is no part of the change; the picture sits at the top.
    #expect(facts.areas.map(\.name) == ["Recipes", "Tests", "Top level"])
    #expect(facts.areas[0].paths.count == 3)
    #expect(facts.areas[0].additions == 4)
    #expect(facts.areas[0].deletions == 3)
    #expect(facts.testsAdded == 2)
    #expect(facts.testsRemoved == 0)
    #expect(facts.dependencyFiles == ["package-lock.json"])
    #expect(facts.deletedFiles == ["Recipes/Old.swift"])
    #expect(facts.area(of: "RecipeStore.swift")?.name == "Recipes")
}

@Test func manyFoldersBecomeAFewAreas() {
    let paths = ["App/Views/A.swift", "App/Views/Detail/B.swift", "App/Model/C.swift", "App/Git/D.swift",
                 "App/Remote/E.swift", "App/Terminal/F.swift"]
    let text = paths.enumerated().map { index, path in
        "diff --git a/\(path) b/\(path)\n--- a/\(path)\n+++ b/\(path)\n@@ -0,0 +1,\(index + 1) @@\n"
            + Array(repeating: "+line", count: index + 1).joined(separator: "\n")
    }.joined(separator: "\n")
    let facts = PullRequestFacts(diff: ReviewDiff(parsing: text))
    // The three biggest by lines changed, with the folder they share left off.
    #expect(facts.areas.map(\.name) == ["Terminal", "Remote", "Git", "Elsewhere"])
    #expect(facts.areas[3].paths.count == 3)
}

@Test func changesAndConcernsCarryTheirKinds() throws {
    let brief = try PullRequestBrief.parse("""
        {"headline": "Adds a shopping list.",
         "changes": [{"kind": "new", "text": "Each recipe has a new button."}, {"kind": "Changed", "text": "Deleting a recipe clears its items."},
                     {"kind": "inside", "text": ""}],
         "concerns": [{"level": "check", "kind": "data", "title": "The saved file format changed"},
                      {"level": "minor", "kind": "other", "title": "A timer was renamed"}]}
        """)
    #expect(brief.changes == ["Each recipe has a new button.", "Deleting a recipe clears its items."])
    #expect(brief.changeKinds == [.new, .changed])
    #expect(brief.concerns.map(\.kind) == [.data, nil])
    // One change without a kind we know, and none of them show one.
    let mixed = try PullRequestBrief.parse(#"{"headline": "Fixes it.", "changes": [{"kind": "new", "text": "A."}, {"kind": "tweak", "text": "B."}, "C."]}"#)
    #expect(mixed.changes == ["A.", "B.", "C."])
    #expect(mixed.changeKinds == nil)
}

@Test func aBriefSavedBeforeKindsStillOpens() throws {
    let old = #"{"headline": "Adds a list.", "risk": "some", "riskNote": "", "changes": ["A."], "untouched": "", "concerns": [{"id": 0, "level": "check", "title": "Format changed", "what": "", "why": "", "howToCheck": ""}]}"#
    let brief = try JSONDecoder().decode(PullRequestBrief.self, from: Data(old.utf8))
    #expect(brief.changeKinds == nil)
    #expect(brief.concerns[0].kind == nil)
}

@Test func smallFilesAreReadWholeWhenABigOneWontFit() {
    func file(_ name: String, lines: Int) -> String {
        "diff --git a/\(name) b/\(name)\n--- a/\(name)\n+++ b/\(name)\n@@ -0,0 +1,\(lines) @@\n"
            + (0..<lines).map { "+let value\($0) = \($0)" }.joined(separator: "\n")
    }
    // The big file comes first in the diff, and no longer uses up the room.
    let diff = [file("big.swift", lines: 400), file("small.swift", lines: 5), file("last.swift", lines: 5)].joined(separator: "\n")
    let input = PullRequestBrief.input(title: "Mixed", branch: nil, base: nil, commits: [], diff: diff, budget: 3_000, perFile: 30_000)
    #expect(input.shortened == ["big.swift"])
    #expect(input.text.contains("+let value4 = 4\ndiff --git a/last.swift"))
    #expect(input.text.contains("(the rest of this file's diff is not shown)"))
}

@Test func theQuestionSaysWhatWasAskedAndWhatWasRaisedBefore() throws {
    let before = [PullRequestBrief.Concern(id: 0, level: .check, title: "The saved file format changed", what: "The list is saved with the recipes."),
                  PullRequestBrief.Concern(id: 1, level: .minor, title: "No tests for the screen", what: "")]
    let input = PullRequestBrief.input(title: "Add a shopping list", branch: nil, base: nil, commits: [], diff: diff,
                                       request: .init(label: "#118", title: "Shopping list", body: "Add a list people can check off."),
                                       earlier: before)
    #expect(input.text.contains("What was asked for (#118): Shopping list\nAdd a list people can check off."))
    #expect(input.text.contains("1. The saved file format changed: The list is saved with the recipes.\n2. No tests for the screen"))
    #expect(PullRequestBrief.instructions(request: true, earlier: false).contains("\"asked\""))
    #expect(!PullRequestBrief.instructions(request: false, earlier: false).contains("\"asked\""))
    #expect(PullRequestBrief.instructions(request: false, earlier: true).contains("\"earlier\""))

    let brief = try PullRequestBrief.parse("""
        {"headline": "Adds a shopping list.",
         "asked": {"done": "Partly", "missing": "Items can't be reordered yet.", "extras": ["Deleting a recipe clears its items.", ""]},
         "concerns": [{"level": "check", "title": "The saved file format changed", "earlier": "1"}, {"level": "minor", "title": "New", "earlier": 9}]}
        """)
    #expect(brief.asked == .init(done: .partly, missing: "Items can't be reordered yet.", extras: ["Deleting a recipe clears its items."]))
    #expect(brief.concerns.map(\.earlier) == [1, 9])
}
