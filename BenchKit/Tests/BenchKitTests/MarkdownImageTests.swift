import Foundation
import Testing
@testable import BenchKit

@MainActor @Suite struct MarkdownImageTests {
    @Test func aPictureOnItsOwnLineIsABlock() {
        let blocks = MarkdownText.blocks(in: """
        **Before (left) and after (right)**

        ![Glaze refinement comparison](./build/icon-review/glaze-comparison.png)

        Everything else stays unchanged.
        """)
        #expect(blocks == [
            .paragraph("**Before (left) and after (right)**"),
            .image(alt: "Glaze refinement comparison", source: "./build/icon-review/glaze-comparison.png"),
            .paragraph("Everything else stays unchanged."),
        ])
    }

    @Test func aPictureEndsTheParagraphAboveIt() {
        let blocks = MarkdownText.blocks(in: "Here it is:\n![shot](a.png)")
        #expect(blocks == [.paragraph("Here it is:"), .image(alt: "shot", source: "a.png")])
    }

    @Test func picturesSideBySideAreEachABlock() {
        #expect(MarkdownText.blocks(in: "![a](one.png) ![b](two.png)") == [
            .image(alt: "a", source: "one.png"), .image(alt: "b", source: "two.png"),
        ])
    }

    @Test func aPictureInASentenceStaysInline() {
        #expect(MarkdownText.images(onLine: "See ![a](one.png) here") == nil)
        #expect(MarkdownText.images(onLine: "![a](one.png) and more") == nil)
        #expect(MarkdownText.images(onLine: "[a link](one.png)") == nil)
    }

    @Test func sourcesWithSpacesTitlesAndParentheses() {
        #expect(MarkdownText.images(onLine: "![x](<my shots/a b.png>)")?.first?.source == "my shots/a b.png")
        #expect(MarkdownText.images(onLine: #"![x](shot.png "Final")"#)?.first?.source == "shot.png")
        #expect(MarkdownText.images(onLine: "![x](build/icon (2).png)")?.first?.source == "build/icon (2).png")
        #expect(MarkdownText.images(onLine: "![a [nested] alt](p.png)")?.first?.alt == "a [nested] alt")
        #expect(MarkdownText.images(onLine: "![]()") == nil)
    }

    @Test func picturesInsideCodeStayCode() {
        #expect(MarkdownText.blocks(in: "```\n![a](one.png)\n```") == [.code("![a](one.png)", language: nil)])
    }

    @Test func aSourceRidesAlongToThePhone() throws {
        let image = TranscriptImage(id: "m/md0", mediaType: "image/png", data: Data([1, 2]), source: "./a.png")
        let decoded = try JSONDecoder().decode(TranscriptImage.self, from: JSONEncoder().encode(image))
        #expect(decoded.source == "./a.png")
        // From a Mac that doesn't send it yet.
        let older = try JSONDecoder().decode(TranscriptImage.self, from: Data(#"{"id":"x","mediaType":"image/png","data":"AQI="}"#.utf8))
        #expect(older.source == nil)
    }
}
