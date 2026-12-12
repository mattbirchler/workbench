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
