import AppKit
import SwiftUI
import Testing
@testable import BenchKit

@MainActor @Test func findMatchesTheTextAsDrawnNotItsMarkdown() {
    let find = MarkdownFind(query: "bold")
    // "**bold**" draws as "bold", and case and accents don't matter.
    let blocks = MarkdownText.blocks(in: "Some **bold** text. BOLD again, bóld too.")
    #expect(find.count(in: blocks) == 3)
    // The markers themselves never match.
    #expect(MarkdownFind(query: "**").count(in: blocks) == 0)
}

@MainActor @Test func findCountsEveryKindOfPiece() {
    let text = """
    # Cat heading
    - a cat in a list
    > a quoted cat

    ```
    let cat = 1
    ```

    | Animal | Says |
    |---|---|
    | cat | meow |
    """
    let blocks = MarkdownText.blocks(in: text)
    #expect(MarkdownFind(query: "cat").count(in: blocks) == 5)
    // A query is one line; a newline in it is dropped.
    #expect(MarkdownFind(query: "me\now").count(in: blocks) == 1)
}

@MainActor @Test func findPositionIsTheShareOfTheTextBeforeTheMatch() {
    let blocks = MarkdownText.blocks(in: "aaaa x aaa x")
    let find = MarkdownFind(query: "x")
    #expect(find.position(of: 0, in: blocks) == 5.0 / 12.0)
    #expect(find.position(of: 1, in: blocks) == 11.0 / 12.0)
    #expect(find.position(of: 2, in: blocks) == nil)
}

@MainActor @Test func onlyTheCurrentMatchIsMarkedAsCurrent() {
    var text = AttributedString("one two one two")
    let marked = MarkdownFind(query: "two", current: 1).highlight(&text)
    #expect(marked == 2)
    let solid = text.runs.filter { $0.foregroundColor == MarkdownFind.currentInk }
    #expect(solid.count == 1)
    #expect(String(text[solid[0].range].characters) == "two")
    #expect(text.utf16.distance(from: text.startIndex, to: solid[0].range.lowerBound) == 12)
}

@MainActor @Test func proseHighlightsSkipListMarkersSoCountsAgree() {
    let blocks = MarkdownText.blocks(in: "- first item\n- second item")
    let built = ProseBuilder(fonts: ProseFonts(textFamily: nil, codeFamily: nil, bodySize: 13, codeSize: 12, heading1Size: 20,
                                                heading2Size: 17, heading3Size: 15, lineSpacing: 2, scale: 1), colors: ProseColors(ink: .black, muted: .gray, code: .blue, link: .blue))
        .build(blocks)
    let find = MarkdownFind(query: "•", current: 0)
    #expect(find.count(in: blocks) == 0)
    let marked = find.highlighted(built)
    var backgrounds = 0
    marked.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: marked.length)) { value, _, _ in
        if value != nil { backgrounds += 1 }
    }
    #expect(backgrounds == 0)

    // The second item's match is the current one.
    let items = MarkdownFind(query: "item", current: 1).highlighted(built)
    let second = (built.string as NSString).range(of: "item", options: .backwards)
    #expect(items.attribute(.foregroundColor, at: second.location, effectiveRange: nil) as? NSColor
        == NSColor(MarkdownFind.currentInk))
}
