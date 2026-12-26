import Foundation
import Testing
import WebKit
@testable import Bench

/// Reading a web page as an outline, on a page that was never on screen.
@MainActor
struct PageOutlineTests {
    private func page(_ html: String) async throws -> WebPage {
        let page = WebPage()
        for try await _ in page.load(html: html, baseURL: URL(string: "http://localhost:5173/")!) {}
        return page
    }

    private func outline(_ html: String) async throws -> PageOutline.Result {
        let page = try await page(html)
        return PageOutline.Result(try await page.callJavaScript(PageOutline.script, contentWorld: PageControl.world))
    }

    @Test func numbersWhatCanBeClickedOrTypedIn() async throws {
        let result = try await outline("""
        <title>Pancakes</title><h1>Pancakes</h1><p>Makes 8. Takes <b>20 minutes</b>.</p>
        <ul><li>2 cups flour</li><li>2 eggs</li></ul>
        <a href="/recipes">All recipes</a>
        <label for="q">Servings</label><input id="q" value="8">
        <input type="password" value="hunter2" placeholder="Password">
        <input type="checkbox" checked aria-label="Vegan">
        <select aria-label="Units"><option>Cups</option><option selected>Grams</option></select>
        <button onclick="document.title='Added'">Add to shopping list</button>
        <div style="display:none"><button>Hidden</button></div>
        <script>var x = "not text"</script>
        """)
        #expect(result.title == "Pancakes")
        #expect(result.lines.contains("# Pancakes"))
        #expect(result.lines.contains("Makes 8. Takes 20 minutes."))
        #expect(result.lines.contains("- 2 cups flour"))
        #expect(result.lines.contains(#"[1] link "All recipes" -> /recipes"#))
        #expect(result.lines.contains(#"[2] field "Servings" = "8""#))
        // A password's value never leaves the page.
        #expect(result.lines.contains(#"[3] field "Password" (password)"#))
        #expect(!result.lines.joined().contains("hunter2"))
        #expect(result.lines.contains(#"[4] checkbox "Vegan" (on)"#))
        #expect(result.lines.contains(#"[5] menu "Units" = "Grams" (also: Cups)"#))
        #expect(result.lines.contains(#"[6] button "Add to shopping list""#))
        #expect(result.count == 6)
        #expect(!result.lines.joined().contains("Hidden"))
        #expect(!result.lines.joined().contains("not text"))
    }

    @Test func takesAPictureOfAPageThatWasNeverShown() async throws {
        let page = try await page("<body style='background:#06c'><h1 style='color:white'>Hello</h1></body>")
        let data = try await PageControl.picture(of: page, full: false)
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsWide > 100 && image.pixelsHigh > 100)
        // Blue from the page, not a blank sheet.
        let color = try #require(image.colorAt(x: image.pixelsWide - 5, y: image.pixelsHigh - 5)?.usingColorSpace(.sRGB))
        #expect(color.blueComponent > 0.6 && color.redComponent < 0.3)
    }

    @Test func aLongPageIsCutUnlessAllIsAskedFor() {
        var result = PageOutline.Result(nil)
        result.title = "Long"
        result.lines = (1...600).map { "Line \($0) of a very long page with words in it" }
        let cut = PageOutline.text(result, address: "localhost:5173", all: false)
        #expect(cut.count < PageOutline.limit + 400)
        #expect(cut.contains("bench page read --all"))
        let whole = PageOutline.text(result, address: "localhost:5173", all: true)
        #expect(whole.contains("Line 600"))
    }

    // MARK: The console

    @Test func keepsWhatThePageLogsAndThrows() async throws {
        var configuration = WebPage.Configuration()
        let console = PageConsole()
        console.attach(to: &configuration)
        let page = WebPage(configuration: configuration)
        for try await _ in page.load(html: """
        <script>
        console.log("hello", {count: 3});
        console.warn("careful");
        setTimeout(() => { const list = undefined; list.items.push(1); }, 0);
        Promise.reject(new Error("no network"));
        </script><img src="http://localhost:1/missing.png">
        """, baseURL: URL(string: "http://localhost:5173/recipes")!) {}
        for _ in 0..<40 where console.entries.count < 6 { try await Task.sleep(for: .milliseconds(50)) }
        let lines = console.take(all: false)
        #expect(lines.first == .init(level: .page, text: "http://localhost:5173/recipes"))
        #expect(lines.contains(.init(level: .log, text: #"hello {"count":3}"#)))
        #expect(lines.contains(.init(level: .warn, text: "careful")))
        #expect(lines.contains { $0.level == .error && $0.text.contains("TypeError") })
        #expect(lines.contains { $0.level == .error && $0.text.contains("Unhandled promise rejection: Error: no network") })
        #expect(lines.contains { $0.level == .error && $0.text.contains("Couldn't load http://localhost:1/missing.png") })
        // Asked again, there's nothing new.
        #expect(console.take(all: false).isEmpty)
        #expect(console.take(all: true).count == lines.count)
    }

    @Test func saysWhatIsNewInTheConsole() {
        #expect(PageConsole.text([], all: false) == "Nothing new in the page's console since the last look.")
        #expect(PageConsole.text([.init(level: .page, text: "http://localhost:5173/")], all: true) == "The page's console is empty.")
        let text = PageConsole.text([
            .init(level: .page, text: "http://localhost:5173/"),
            .init(level: .log, text: "ready"),
            .init(level: .error, text: "TypeError: list.items is undefined", source: "ShoppingList.tsx:42"),
        ], all: false)
        #expect(text == """
        New in the page's console, with 1 error:
        Loaded http://localhost:5173/
        log    ready
        error  TypeError: list.items is undefined (ShoppingList.tsx:42)
        """)
    }

    @Test func keepsOnlyTheLatestLines() {
        let console = PageConsole()
        for index in 0..<(PageConsole.kept + 50) { console.add(.init(level: .log, text: "line \(index)")) }
        #expect(console.entries.count == PageConsole.kept)
        #expect(console.entries.first?.text == "line 50")
        #expect(console.take(all: false).count == PageConsole.kept)
    }
}
