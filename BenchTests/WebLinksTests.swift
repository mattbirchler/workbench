import Foundation
import Testing
@testable import Bench

/// Where clicked web links go (BIR-702).
@MainActor
struct WebLinksTests {
    @Test func theTargetSurvivesBeingSaved() {
        for target in [WebLinkTarget.defaultBrowser, .workbench, .app("com.google.Chrome")] {
            #expect(WebLinkTarget(rawValue: target.rawValue) == target)
        }
        // Nothing saved yet is the default browser, the way it always was.
        #expect(WebLinkTarget(rawValue: "") == .defaultBrowser)
    }

    @Test func onlyWebPagesAreWebLinks() {
        #expect(WebLinks.isWebLink(URL(string: "https://example.com")!))
        #expect(WebLinks.isWebLink(URL(string: "HTTP://localhost:3000")!))
        #expect(!WebLinks.isWebLink(URL(string: "mailto:someone@example.com")!))
        #expect(!WebLinks.isWebLink(URL(fileURLWithPath: "/tmp/a.txt")))
        #expect(!WebLinks.isWebLink(URL(string: "linear://issue/1")!))
    }

    @Test func browsersLeaveOutWorkbench() {
        let ids = WebLinks.installedBrowsers().map(\.bundleID)
        #expect(!ids.contains(Bundle.main.bundleIdentifier ?? "-"))
        #expect(Set(ids).count == ids.count)
    }
}

/// Finding the link under the pointer in a terminal.
struct TerminalLinksTests {
    private let line = "  see https://example.com/docs for more"

    @Test func findsTheLinkUnderThePointer() {
        #expect(TerminalLinks.url(in: line, at: 10)?.absoluteString == "https://example.com/docs")
        #expect(TerminalLinks.url(in: line, at: 6)?.absoluteString == "https://example.com/docs")
    }

    @Test func nothingAwayFromALink() {
        #expect(TerminalLinks.url(in: line, at: 0) == nil)
        #expect(TerminalLinks.url(in: line, at: 36) == nil)
        // A bare domain isn't treated as a link.
        #expect(TerminalLinks.url(in: "go to example.com now", at: 8) == nil)
        #expect(TerminalLinks.url(in: "mail me@example.com", at: 9) == nil)
    }

    @Test func aWrappedLinkIsFoundFromEitherRow() {
        let first = "xx https://exam"   // fills a 15-column row
        let second = "ple.com/a b"
        let rows = (previous: Optional(first), current: second, next: String?.none)
        #expect(TerminalLinks.url(rows: rows, columns: 15, at: 2)?.absoluteString == "https://example.com/a")
        let fromTop = (previous: String?.none, current: first, next: Optional(second))
        #expect(TerminalLinks.url(rows: fromTop, columns: 15, at: 5)?.absoluteString == "https://example.com/a")
    }
}
