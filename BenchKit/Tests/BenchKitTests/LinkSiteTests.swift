#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BenchKit

@MainActor struct LinkSiteTests {
    private func icon(_ url: String) -> String? { URL(string: url).flatMap(LinkSite.assetName(for:)) }

    private func prose(_ markdown: String) -> NSAttributedString {
        let fonts = ProseFonts(textFamily: nil, codeFamily: nil, bodySize: 13, codeSize: 12,
                               heading1Size: 20, heading2Size: 17, heading3Size: 15, lineSpacing: 2, scale: 1)
        let colors = ProseColors(ink: .white, muted: .gray, code: .orange, link: .blue)
        return ProseBuilder(fonts: fonts, colors: colors).build(MarkdownText.blocks(in: markdown))
    }

    @Test func hostsAndTheirSubdomainsGetALogo() {
        #expect(icon("https://github.com/a/b/pull/251") == "site.github")
        #expect(icon("https://GIST.github.com/a") == "site.github")
        #expect(icon("https://docs.google.com/document/d/1") == "site.googledocs")
        #expect(icon("https://mail.google.com") == "site.google")
        #expect(icon("https://my-app.vercel.app") == "site.vercel")
    }

    @Test func otherLinksGetNone() {
        for url in ["https://notgithub.com", "https://netflix.com", "https://github.com.evil.test", "http://localhost:3000",
                    "mailto:a@github.com", "bench-copy://0", "README.md"] {
            #expect(icon(url) == nil, "\(url)")
        }
    }

    /// Run scripts/site-symbols.py if this fails.
    @Test func everyLogoIsInTheCatalog() {
        #expect(LinkSite.assetNames.filter { Bundle.module.image(forResource: $0) == nil }.isEmpty)
    }

    @Test func aLinkInSeveralStylesGetsOneLogo() {
        let line = MarkdownText.parseInline("[**PR** 12](https://github.com/a/b/pull/12) and [x](https://example.com)")
        #expect(LinkSite.icons(in: line).count == 1)
    }

    @Test func copyingLeavesTheLogoOut() {
        let source = "Merged [#251](https://github.com/a/b/pull/251) today"
        let text = prose(source)
        #expect(text.string.contains("\u{FFFC}"))
        #expect(ProseCopy.copied(in: text, range: NSRange(location: 0, length: text.length)) == .init(text: source, isMarkdown: true))
        let link = (text.string as NSString).range(of: "\u{FFFC}\(LinkSite.gap)#251")
        #expect(ProseCopy.copied(in: text, range: link) == .init(text: "#251", isMarkdown: false))
    }

    /// Built twice, as while a reply streams in, it's still the same text.
    @Test func theSameLogoComparesEqual() {
        #expect(prose("[a](https://github.com)").isEqual(to: prose("[a](https://github.com)")))
    }

    @Test func findingRunsAcrossALogo() {
        let marked = MarkdownFind(query: "live. #251", current: 0).highlighted(prose("It's live. [#251](https://github.com/a) here"))
        var lit = ""
        marked.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: marked.length)) { value, range, _ in
            if value != nil { lit += (marked.string as NSString).substring(with: range) }
        }
        #expect(lit == "live. \u{FFFC}\(LinkSite.gap)#251")
    }

    @Test func codeAndLinksMovePastTheLogosBeforeThem() {
        let styled = InlineStyle(MarkdownText.parseInline("[ab](https://github.com) `cd`"), codeFont: nil, codeColor: .blue)
        #expect(styled.drawnLinks == [0..<4])
        #expect(styled.drawnCode.map(\.range) == [5..<7])
    }

    @Test func aDigestKeepsListsAndDropsTheMarks() {
        let digest = MarkdownDigest.digest("Live. [#251](https://github.com/a)\n\n- **Fixed:** the `x`\n\n| a |\n|---|\n| b |")
        #expect(String(digest.characters) == "Live. #251\n• Fixed: the x")
        #expect(digest.runs.contains { $0.link != nil })
    }

    @Test func textCutShortShowsNoStrayMarks() {
        func shown(_ text: String) -> String { String(MarkdownDigest.digest(text).characters) }
        #expect(shown("See [#251](https://github.com/a…") == "See …")
        #expect(shown("See [#25…") == "See …")
        #expect(shown("Now **very bo…") == "Now very bo…")
        #expect(shown("Now **very …") == "Now very…")
        #expect(shown("Now **…") == "Now …")
        #expect(shown("Run `make bu…") == "Run make bu…")
        #expect(shown("**All** done [here](https://a.com) no…") == "**All** done here no…".replacingOccurrences(of: "*", with: ""))
    }

    /// Links keep their mark past a line break and where the text is cut.
    @Test(arguments: [(4, [[], [6...10], [6...10]]), (2, [[], [6...10]])] as [(Int, [[ClosedRange<Int>]])])
    func aDigestsLinksAreMarkedWhereTheyreDrawn(limit: Int, expected: [[ClosedRange<Int>]]) {
        final class Found { var lines: [[Int]] = [] }
        let found = Found()
        let digest = MarkdownDigest.digest("Done with `it`.\n\n- see [#12](https://github.com/a) ok\n- and [plain](https://example.com) end")
        let view = LinkSite.text(digest, marksLinks: true).lineLimit(limit).frame(width: 300, alignment: .leading)
            .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                let _ = found.lines = layouts.flatMap { $0.layout }.map { line in
                    guard let start = line.first?.characterIndices.first else { return [] }
                    return line.filter { $0[LinkMark.self] != nil }.flatMap { $0.characterIndices.map { start.distance(to: $0) } }.sorted()
                }
                Color.clear
            }
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(found.lines == expected.map { $0.flatMap(Array.init) })
    }

    /// Set LINK_SHOT to a path to look at the logos in both kinds of text.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINK_SHOT"] != nil)) func picture() throws {
        let sites = LinkSite.hosts.keys.sorted().map { "[\($0)](https://\($0))" }.joined(separator: ", ")
        let text = "The fix is live. [#251](https://github.com/a/b/pull/251) passed CI, then `make build` and [BIR-9](https://linear.app/x) shipped.\n- **Full articles:** see [`README.md`](https://github.com/a) and `code`\n\n\(sites)"
        let fonts = ProseFonts(textFamily: nil, codeFamily: nil, bodySize: 13.5, codeSize: 12, heading1Size: 20,
                               heading2Size: 17, heading3Size: 15, lineSpacing: 2, scale: 1)
        var mac = MarkdownFonts.standard
        mac.prose = fonts
        let view = VStack(alignment: .leading, spacing: 20) {
            MarkdownText(text: text).environment(\.markdownFonts, mac)
            MarkdownText(text: text)
            MarkdownDigest(text).lineLimit(8).frame(width: 300, alignment: .leading)
        }
        .padding(16).frame(width: 560).background(Color(red: 0.12, green: 0.13, blue: 0.18)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        RunLoop.main.run(until: .now + 0.5)
        let size = host.bounds.size
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let path = ProcessInfo.processInfo.environment["LINK_SHOT"]!
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
#endif
