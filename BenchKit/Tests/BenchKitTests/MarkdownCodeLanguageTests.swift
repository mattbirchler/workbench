import Testing
@testable import BenchKit

@MainActor @Test func codeBlockKeepsItsLanguage() {
    #expect(MarkdownText.blocks(in: "```swift\nlet a = 1\n```") == [.code("let a = 1", language: "swift")])
    #expect(MarkdownText.blocks(in: "```\nls\n```") == [.code("ls", language: nil)])
    // An unclosed fence still keeps its language.
    #expect(MarkdownText.blocks(in: "``` bash\necho hi") == [.code("echo hi", language: "bash")])
}

@MainActor @Test func fenceLanguageIsTheFirstWord() {
    #expect(MarkdownText.fenceLanguage("```swift") == "swift")
    #expect(MarkdownText.fenceLanguage("```  python title=\"x.py\"") == "python")
    #expect(MarkdownText.fenceLanguage("```{.ts}") == "ts")
    #expect(MarkdownText.fenceLanguage("```js,linenos") == "js")
    #expect(MarkdownText.fenceLanguage("```") == nil)
    #expect(MarkdownText.fenceLanguage("````   ") == nil)
}

@MainActor @Test func exportedCodeNamesItsLanguage() {
    let html = MarkdownExport.html("```swift\na < b\n```")
    #expect(html.contains("<pre><code class=\"language-swift\">a &lt; b</code></pre>"))
}
