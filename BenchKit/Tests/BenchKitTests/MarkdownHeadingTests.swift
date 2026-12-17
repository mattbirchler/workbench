import Testing
@testable import BenchKit

@MainActor @Test func headingsNeedASpaceAfterTheHashes() {
    #expect(MarkdownText.blocks(in: "# Title\n\n## Part\n\n###\tDeep") == [
        .heading(level: 1, "Title"),
        .heading(level: 2, "Part"),
        .heading(level: 3, "Deep"),
    ])
}

@MainActor @Test func aLineOpeningWithAPullRequestNumberIsASentence() {
    #expect(MarkdownText.blocks(in: "#95 is merged, and your folder is up to date.") == [
        .paragraph("#95 is merged, and your folder is up to date."),
    ])
    // Inside a paragraph too: the line joins the ones around it.
    #expect(MarkdownText.blocks(in: "The fix is in\n#95 and\n#hashtag things.") == [
        .paragraph("The fix is in #95 and #hashtag things."),
    ])
}

@Test func aPullRequestNumberDoesNotSplitAFile() {
    #expect("#95 is merged".markdownHeadingHashes == nil)
    #expect("##".markdownHeadingHashes == 2)
    #expect("# Title".markdownHeadingHashes == 1)
}
