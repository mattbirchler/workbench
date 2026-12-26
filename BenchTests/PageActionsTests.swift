import BenchKit
import Foundation
import Testing
import WebKit
@testable import Bench

/// Clicking and typing in a web page for an agent, and who gets to.
@MainActor
struct PageActionsTests {
    private static let html = """
    <title>Pancakes</title><h1>Pancakes</h1>
    <label for="s">Servings</label><input id="s" value="8" oninput="document.getElementById('echo').textContent = 'servings ' + this.value">
    <form onsubmit="event.preventDefault(); document.getElementById('out').textContent = 'searched ' + this.q.value"><input name="q" aria-label="Search"></form>
    <input type="password" aria-label="Password">
    <select aria-label="Units" onchange="document.getElementById('out').textContent = 'units ' + this.value"><option>Cups</option><option>Grams</option></select>
    <button onclick="document.getElementById('out').textContent = 'Added 3 things'">Add to shopping list</button>
    <button disabled>Print</button>
    <a href="#one">Read more</a><a href="#two">Read more</a>
    <p id="out"></p><p id="echo"></p>
    """

    private func page() async throws -> WebPage {
        let page = WebPage()
        for try await _ in page.load(html: Self.html, baseURL: URL(string: "http://localhost:5173/")!) {}
        _ = try await page.callJavaScript(PageOutline.script, contentWorld: PageControl.world)
        return page
    }

    private func act(_ page: WebPage, _ action: String, _ target: String, text: String = "", enter: Bool = false) async throws -> [String: Any] {
        try await page.callJavaScript(PageActions.script, arguments: ["action": action, "target": target, "text": text, "enter": enter, "agent": "Claude"],
                                      contentWorld: PageControl.world) as? [String: Any] ?? [:]
    }

    private func text(_ page: WebPage, _ id: String) async throws -> String {
        try await page.callJavaScript("return document.getElementById(id).textContent", arguments: ["id": id]) as? String ?? ""
    }

    @Test func clicksByNameAndByNumber() async throws {
        let page = try await page()
        let named = try await act(page, "click", "add to shopping list")
        #expect(named["did"] as? String == #"Clicked button "Add to shopping list"."#)
        #expect(try await text(page, "out") == "Added 3 things")
        // [5] is the button too: the outline numbered it.
        _ = try await page.callJavaScript("document.getElementById('out').textContent = ''")
        let numbered = try await act(page, "click", "5")
        #expect(numbered["did"] as? String == #"Clicked button "Add to shopping list"."#)
        #expect(try await text(page, "out") == "Added 3 things")
    }

    @Test func saysWhenItCannotTellWhatIsMeant() async throws {
        let page = try await page()
        #expect((try await act(page, "click", "99"))["error"] as? String == "There's no [99] on the page now. Run `bench page read` again: the numbers change when the page does.")
        #expect(((try await act(page, "click", "Checkout"))["error"] as? String)?.contains("Nothing on the page") == true)
        #expect(((try await act(page, "click", "Read more"))["error"] as? String)?.hasPrefix("2 things are called that") == true)
        #expect(((try await act(page, "click", "Print"))["error"] as? String)?.contains("disabled") == true)
    }

    @Test func typesSoThePageHears() async throws {
        let page = try await page()
        let typed = try await act(page, "type", "Servings", text: "12")
        #expect(typed["did"] as? String == #"Typed "12" in field "Servings"."#)
        #expect(try await text(page, "echo") == "servings 12")
        let searched = try await act(page, "type", "Search", text: "waffles", enter: true)
        #expect((searched["did"] as? String)?.hasSuffix("Pressed Return.") == true)
        #expect(try await text(page, "out") == "searched waffles")
        let chose = try await act(page, "type", "Units", text: "grams")
        #expect(chose["did"] as? String == #"Chose "Grams" in menu "Units"."#)
        #expect(try await text(page, "out") == "units Grams")
    }

    @Test func neverTypesAPassword() async throws {
        let page = try await page()
        let refused = try await act(page, "type", "Password", text: "hunter2")
        #expect((refused["error"] as? String)?.contains("doesn't type passwords") == true)
        #expect(try await page.callJavaScript("return document.querySelector('[type=password]').value") as? String == "")
    }

    @Test func waitsForWords() async throws {
        let page = try await page()
        #expect(try await page.callJavaScript(PageActions.hasText, arguments: ["text": "added 3"], contentWorld: PageControl.world) as? Bool == false)
        _ = try await act(page, "click", "Add to shopping list")
        #expect(try await page.callJavaScript(PageActions.hasText, arguments: ["text": "added 3"], contentWorld: PageControl.world) as? Bool == true)
    }

    // MARK: Who's driving

    @Test func oneAgentAtATimeAndYouCanTakeItBack() {
        let driving = PageDriving()
        let tab = UUID(), claude = UUID(), codex = UUID()
        let now = Date()
        #expect(driving.begin(tab, agentTab: claude, name: "Claude", step: "Clicking [2]", now: now) == nil)
        #expect(driving.drivers[tab]?.step == "Clicking [2]")
        // The same agent carries on; another is told the tab is busy.
        #expect(driving.begin(tab, agentTab: claude, name: "Claude", step: "Typing in [4]", now: now.addingTimeInterval(2)) == nil)
        #expect(driving.begin(tab, agentTab: codex, name: "Codex", step: "Clicking [1]", now: now.addingTimeInterval(3))?.hasPrefix("Claude is using that tab") == true)
        // Once the first has been quiet a while, the other gets a turn.
        #expect(driving.begin(tab, agentTab: codex, name: "Codex", step: "Clicking [1]", now: now.addingTimeInterval(60)) == nil)

        driving.takeOver(tab)
        #expect(driving.drivers[tab] == nil)
        #expect(driving.tookOver[tab] == "Codex")
        #expect(driving.begin(tab, agentTab: codex, name: "Codex", step: "Clicking [1]")?.contains("took this tab over") == true)
        driving.giveBack(tab)
        #expect(driving.begin(tab, agentTab: codex, name: "Codex", step: "Clicking [1]") == nil)
    }

    @Test func stopInterruptsTheAgentUsingTheTab() {
        let driving = PageDriving()
        var stopped: [UUID] = []
        driving.interrupt = { stopped.append($0) }
        let tab = UUID(), claude = UUID()
        _ = driving.begin(tab, agentTab: claude, name: "Claude", step: "Clicking [2]")
        driving.stop(tab)
        #expect(stopped == [claude])
        #expect(driving.drivers[tab] == nil)
        // Taking over a tab nobody is using does nothing.
        driving.takeOver(tab)
        #expect(driving.tookOver[tab] == nil)
    }

    @Test func knowsALocalPageFromTheWeb() {
        #expect(PageControl.isLocal(URL(string: "http://localhost:5173/recipes")!))
        #expect(PageControl.isLocal(URL(string: "http://127.0.0.1:3000/")!))
        #expect(PageControl.isLocal(URL(string: "http://mini.local:8080/")!))
        #expect(PageControl.isLocal(URL(fileURLWithPath: "/tmp/page.html")))
        #expect(!PageControl.isLocal(URL(string: "https://example.com/login")!))
        #expect(PageControl.site(URL(string: "http://localhost:5173/recipes")!) == "localhost:5173")
        #expect(PageControl.site(URL(string: "https://example.com/login")!) == "example.com")
    }

    // MARK: Permission

    private func permissions() -> PagePermissions {
        PagePermissions(file: FileManager.default.temporaryDirectory.appendingPathComponent("page-permissions-\(UUID().uuidString).json"))
    }

    private func request(always: Bool = true) -> PagePermissions.Request {
        .init(agentTab: nil, projectID: UUID(), agent: "Claude", site: always ? "localhost:5173" : "example.com", projectName: "Recipes", offersAlways: always)
    }

    @Test func asksOnceAndAlwaysSticksToTheProject() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("page-permissions-\(UUID().uuidString).json")
        let permissions = PagePermissions(file: file)
        let tab = UUID(), project = UUID(), claude = UUID()
        #expect(!permissions.allows(tab: tab, project: project, agentTab: claude, site: "localhost:5173", isLocal: true))
        async let answer = permissions.ask(tab: tab, project: project, agentTab: claude, request: request())
        while permissions.asking[tab] == nil { await Task.yield() }
        permissions.answer(tab, .always, project: project)
        #expect(await answer == .always)
        #expect(permissions.asking[tab] == nil)
        // Any tab and any agent in that project now, and after a relaunch.
        #expect(permissions.allows(tab: UUID(), project: project, agentTab: UUID(), site: "localhost:3000", isLocal: true))
        #expect(PagePermissions(file: file).allows(tab: UUID(), project: project, agentTab: nil, site: "localhost:3000", isLocal: true))
        // But never a site out on the web.
        #expect(!permissions.allows(tab: UUID(), project: project, agentTab: claude, site: "example.com", isLocal: false))
        permissions.revoke(project)
        #expect(!permissions.allows(tab: UUID(), project: project, agentTab: claude, site: "localhost:3000", isLocal: true))
    }

    @Test func onceIsForThatAgentOnThatSiteForAWhile() async {
        let permissions = permissions()
        let tab = UUID(), project = UUID(), claude = UUID()
        async let answer = permissions.ask(tab: tab, project: project, agentTab: claude, request: request(always: false))
        while permissions.asking[tab] == nil { await Task.yield() }
        // "Always" isn't on offer for a site on the web, and wouldn't stick.
        permissions.answer(tab, .always, project: project)
        _ = await answer
        #expect(permissions.always.isEmpty)
        let now = Date()
        #expect(permissions.allows(tab: tab, project: project, agentTab: claude, site: "example.com", isLocal: false, now: now.addingTimeInterval(60)))
        // Each step keeps it going; a long pause ends it.
        #expect(permissions.allows(tab: tab, project: project, agentTab: claude, site: "example.com", isLocal: false, now: now.addingTimeInterval(150)))
        #expect(!permissions.allows(tab: tab, project: project, agentTab: claude, site: "example.com", isLocal: false, now: now.addingTimeInterval(400)))
        #expect(!permissions.allows(tab: tab, project: project, agentTab: UUID(), site: "example.com", isLocal: false, now: now.addingTimeInterval(151)))
        #expect(!permissions.allows(tab: tab, project: project, agentTab: claude, site: "other.com", isLocal: false, now: now.addingTimeInterval(151)))
    }

    @Test func denyAndAClosedTabBothSayNo() async {
        let permissions = permissions()
        let tab = UUID(), project = UUID()
        async let denied = permissions.ask(tab: tab, project: project, agentTab: nil, request: request())
        while permissions.asking[tab] == nil { await Task.yield() }
        permissions.answer(tab, .deny, project: project)
        #expect(await denied == .deny)
        #expect(!permissions.allows(tab: tab, project: project, agentTab: nil, site: "localhost:5173", isLocal: true))
        async let closed = permissions.ask(tab: tab, project: project, agentTab: nil, request: request())
        while permissions.asking[tab] == nil { await Task.yield() }
        permissions.forget(tab)
        #expect(await closed == .deny)
    }

    // MARK: Paired devices

    @Test func tellsPairedDevicesWhoIsAskingAndWhoIsUsing() async {
        let previews = PreviewPages()
        var told = 0
        previews.driving.changed = { told += 1 }
        previews.permissions.changed = { told += 1 }
        let using = UUID(), asked = UUID(), claude = UUID(), codex = UUID()
        let request = PagePermissions.Request(agentTab: codex, projectID: UUID(), agent: "Codex", site: "example.com", projectName: "Recipes", offersAlways: false)
        async let answer = previews.permissions.ask(tab: asked, project: request.projectID, agentTab: codex, request: request)
        while previews.permissions.asking[asked] == nil { await Task.yield() }
        #expect(previews.activity == [PageActivity(id: asked, agentTab: codex, agent: "Codex", site: "example.com", projectName: "Recipes", asks: true)])

        // The agent using a tab comes second, with nothing awaited before
        // the check: it's dropped after 12 seconds, and a full test run
        // can hold up an await for longer than that.
        _ = previews.driving.begin(using, agentTab: claude, name: "Claude", step: "Clicking [2]", site: "localhost:5173")
        let driver = previews.activity.first { $0.id == using }
        #expect(driver == PageActivity(id: using, agentTab: claude, agent: "Claude", site: "localhost:5173", projectName: "", step: "Clicking [2]"))
        #expect(previews.activity.count == 2)
        previews.driving.stop(using)
        #expect(previews.activity.map(\.id) == [asked])

        // An answer from a conversation or another device, by the tab alone.
        previews.answer(asked, .once)
        #expect(await answer == .once)
        #expect(previews.activity.isEmpty)
        // Each change was passed on: asking, using, stopped, answered.
        #expect(told == 4)
    }
}
