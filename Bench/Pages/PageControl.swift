import AppKit
import Foundation
import WebKit

/// What `bench page` does: lets an agent look at the page in one of a
/// project's browser tabs, as a picture or as text.
@MainActor
final class PageControl {
    struct Problem: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// The page's scripts never see ours, or the other way round.
    static let world = WKContentWorld.world(name: "Workbench")
    /// A picture's longest side, in pixels. Bigger ones cost an agent
    /// more to look at without showing it more.
    static let longestSide: CGFloat = 1600
    /// How big a page is drawn when its tab has never been on screen.
    static let offscreenSize = CGSize(width: 1280, height: 800)

    private let store: AppStore
    private let previews: PreviewPages

    init(store: AppStore, previews: PreviewPages) {
        self.store = store
        self.previews = previews
    }

    /// The browser tab to look at: the one named, else the one in front,
    /// else the project's first.
    func tab(in project: Project, named name: String?) throws -> TabRecord {
        let tabs = project.tabs.filter { $0.kind == .preview && ($0.pageURL ?? $0.previewURL) != nil }
        guard !tabs.isEmpty else {
            throw Problem(message: "\(project.name) has no browser tab open. Open a page first, like `bench open localhost:3000`.")
        }
        if let name {
            let wanted = name.lowercased()
            let matches = tabs.filter { tab in
                tab.title.lowercased().contains(wanted) || (tab.pageURL ?? tab.previewURL)?.absoluteString.lowercased().contains(wanted) == true
            }
            guard let match = matches.first else {
                throw Problem(message: "No browser tab in \(project.name) matches “\(name)”. Open: " + tabs.map(Self.address).joined(separator: ", "))
            }
            return match
        }
        return tabs.first { $0.id == project.selectedTabID } ?? tabs[0]
    }

    static func address(_ tab: TabRecord) -> String {
        (tab.pageURL ?? tab.previewURL).map(BrowserAddress.display) ?? tab.title
    }

    /// The tab's page, loaded. A tab that hasn't been on screen yet gets
    /// its page made here, and loads without coming to the front.
    func page(for tab: TabRecord) async throws -> WebPage {
        let page = previews.page(for: tab.id, url: tab.pageURL ?? tab.previewURL)
        // Up to 15 seconds for a page that's still loading.
        for _ in 0..<150 where page.isLoading {
            try await Task.sleep(for: .milliseconds(100))
        }
        if page.url == nil {
            throw Problem(message: "\(Self.address(tab)) didn't load. Is its server running? `bench ports` lists what's listening.")
        }
        return page
    }

    func read(_ tab: TabRecord, all: Bool) async throws -> String {
        let page = try await page(for: tab)
        let result = PageOutline.Result(try await page.callJavaScript(PageOutline.script, contentWorld: Self.world))
        return PageOutline.text(result, address: page.url?.absoluteString ?? Self.address(tab), all: all)
    }

    /// What the page has logged since the last look, or all that's kept.
    func console(_ tab: TabRecord, all: Bool) async throws -> String {
        // A tab that was never shown has no page yet, and so no console:
        // loading it here starts both.
        _ = try await page(for: tab)
        // A moment for what the page logs as it settles.
        try await Task.sleep(for: .milliseconds(150))
        guard let console = previews.console(for: tab.id) else { return "The page's console is empty." }
        return PageConsole.text(console.take(all: all), all: all)
    }

    // MARK: Acting

    /// The agent asking, as the tab's bar names it.
    struct Asker {
        var tabID: UUID?
        var name: String
    }

    /// A local page: this Mac, your network, or a file. Anywhere else may
    /// be signed in as you and can hold text written to steer an agent,
    /// so it's asked about every time and never allowed for good.
    static func isLocal(_ url: URL) -> Bool {
        url.isFileURL || url.host().map(BrowserAddress.isLocal(host:)) == true
    }

    /// "localhost:5173", "example.com", or a file's name.
    static func site(_ url: URL) -> String {
        url.isFileURL ? url.lastPathComponent : (url.host() ?? url.absoluteString) + (url.port.map { ":\($0)" } ?? "")
    }

    /// Makes sure the agent may click and type in the tab, asking you if
    /// that isn't settled. Throws what to tell the agent when it may not.
    private func permit(_ tab: TabRecord, page: WebPage, by asker: Asker) async throws {
        guard let url = page.url else { throw Problem(message: "That tab has no page yet.") }
        guard let project = store.projects.first(where: { $0.tabs.contains { $0.id == tab.id } }) else { return }
        let root = store.rootID(of: project.id)
        let site = Self.site(url), local = Self.isLocal(url)
        let permissions = previews.permissions
        if permissions.allows(tab: tab.id, project: root, agentTab: asker.tabID, site: site, isLocal: local) { return }
        let request = PagePermissions.Request(agentTab: asker.tabID, projectID: root, agent: asker.name, site: site, projectName: store.project(root)?.name ?? project.name, offersAlways: local)
        switch await permissions.ask(tab: tab.id, project: root, agentTab: asker.tabID, request: request) {
        case .once, .always: return
        case .deny:
            throw Problem(message: "The user said no to using that browser tab. Don't ask again unless they bring it up. `bench page shot` and `bench page read` still work.")
        case .unanswered:
            throw Problem(message: "Workbench asked the user whether you may use that browser tab, and they haven't answered. Carry on with what you can do without it, and tell them it's waiting.")
        }
    }

    /// Clicks something (when `text` is nil) or types in it.
    func act(_ tab: TabRecord, target: String, text: String?, enter: Bool, by asker: Asker) async throws -> String {
        let page = try await page(for: tab)
        try await permit(tab, page: page, by: asker)
        let quoted = target.allSatisfy(\.isNumber) ? "[\(target)]" : "“\(target)”"
        let step = text == nil ? "Clicking \(quoted)" : "Typing in \(quoted)"
        if let busy = previews.driving.begin(tab.id, agentTab: asker.tabID, name: asker.name, step: step, site: page.url.map(Self.site) ?? "") { throw Problem(message: busy) }
        let before = page.url
        let errorsBefore = previews.console(for: tab.id)?.unseenErrors ?? 0
        let result = try await page.callJavaScript(PageActions.script, arguments: [
            "action": text == nil ? "click" : "type", "target": target, "text": text ?? "", "enter": enter, "agent": asker.name,
        ], contentWorld: Self.world) as? [String: Any]
        if let error = result?["error"] as? String { throw Problem(message: error) }
        // Taken back while the outline was showing: say so rather than
        // pretend nothing happened.
        var said = result?["did"] as? String ?? "Done."
        said += try await settle(page, tab: tab, before: before, errorsBefore: errorsBefore)
        return said
    }

    /// Waits for what an action set off, then says where the page ended
    /// up and whether it complained.
    private func settle(_ page: WebPage, tab: TabRecord, before: URL?, errorsBefore: Int) async throws -> String {
        try await Task.sleep(for: .milliseconds(350))
        for _ in 0..<100 where page.isLoading {
            try await Task.sleep(for: .milliseconds(100))
        }
        var said = ""
        if page.url != before, let url = page.url { said += " The page is now \(url.absoluteString)." }
        let errors = (previews.console(for: tab.id)?.unseenErrors ?? 0) - errorsBefore
        if errors > 0 { said += " The page's console has \(errors) new error\(errors == 1 ? "" : "s"): `bench page console` shows \(errors == 1 ? "it" : "them")." }
        return said
    }

    /// Waits until some words are on the page.
    func wait(_ tab: TabRecord, for text: String, seconds: Double) async throws -> String {
        let page = try await page(for: tab)
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if !page.isLoading, try await page.callJavaScript(PageActions.hasText, arguments: ["text": text], contentWorld: Self.world) as? Bool == true {
                return "“\(text)” is on the page."
            }
            try await Task.sleep(for: .milliseconds(200))
        } while Date() < deadline
        throw Problem(message: "“\(text)” didn't show up within \(seconds.formatted()) second\(seconds == 1 ? "" : "s"). `bench page read` shows what's there, and `bench page console` any errors.")
    }

    /// Sends the tab to another page on the same site.
    func go(_ tab: TabRecord, to address: String, by asker: Asker) async throws -> String {
        let page = try await page(for: tab)
        try await permit(tab, page: page, by: asker)
        guard let here = page.url, let there = URL(string: address, relativeTo: here)?.absoluteURL else {
            throw Problem(message: "“\(address)” isn't an address Workbench can go to.")
        }
        guard there.scheme == here.scheme, there.host() == here.host(), there.port == here.port else {
            throw Problem(message: "`bench page go` stays on the site the tab is on (\(here.host() ?? "")\(here.port.map { ":\($0)" } ?? "")). `bench open \(there.absoluteString)` opens another site in a tab of its own.")
        }
        if let busy = previews.driving.begin(tab.id, agentTab: asker.tabID, name: asker.name, step: "Going to \(there.path.isEmpty ? "/" : there.path)", site: Self.site(there)) {
            throw Problem(message: busy)
        }
        let errorsBefore = previews.console(for: tab.id)?.unseenErrors ?? 0
        page.load(URLRequest(url: there))
        let said = try await settle(page, tab: tab, before: nil, errorsBefore: errorsBefore)
        return "Went to \(page.url?.absoluteString ?? there.absoluteString)." + said.replacingOccurrences(of: " The page is now \(page.url?.absoluteString ?? "").", with: "")
    }

    /// Saves a picture of the page and says where.
    func shot(_ tab: TabRecord, full: Bool) async throws -> String {
        let page = try await page(for: tab)
        let data = try await Self.picture(of: page, full: full)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workbench-pages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.sweep(folder)
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateSeparator(.omitted))
        // The end keeps two pictures in the same second apart.
        let file = folder.appendingPathComponent("page-\(stamp)-\(UUID().uuidString.prefix(4).lowercased()).png")
        try data.write(to: file)
        let size = NSBitmapImageRep(data: data).map { " It's \($0.pixelsWide) by \($0.pixelsHigh) pixels." } ?? ""
        let what = full ? "the whole page" : "what's showing"
        return "Saved a picture of \(what) at \(page.url?.absoluteString ?? Self.address(tab)) to \(file.path).\(size) Read that file to see it."
    }

    /// The page as PNG data: what's showing, or all of it top to bottom.
    static func picture(of page: WebPage, full: Bool) async throws -> Data {
        let metrics = try await page.callJavaScript("""
        return [window.innerWidth, window.innerHeight, window.scrollX, window.scrollY,
                Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)]
        """, contentWorld: world) as? [NSNumber] ?? []
        var region = WebPage.ExportedContentConfiguration.Region.contents
        var width = offscreenSize.width
        if metrics.count == 5, metrics[0].doubleValue > 0, metrics[1].doubleValue > 0 {
            width = metrics[0].doubleValue
            let height = full ? max(metrics[4].doubleValue, metrics[1].doubleValue) : metrics[1].doubleValue
            region = .rect(CGRect(x: full ? 0 : metrics[2].doubleValue, y: full ? 0 : metrics[3].doubleValue, width: width, height: height))
        }
        let data = try await page.exported(as: .image(region: region, snapshotWidth: min(width, longestSide)))
        return png(data) ?? data
    }

    /// PNG, whatever the page exported, no bigger than `longestSide`.
    private static func png(_ data: Data) -> Data? {
        guard let source = NSBitmapImageRep(data: data) else { return nil }
        let longest = CGFloat(max(source.pixelsWide, source.pixelsHigh))
        guard longest > longestSide, let cgImage = source.cgImage else { return source.representation(using: .png, properties: [:]) }
        let scale = longestSide / longest
        let width = Int(CGFloat(source.pixelsWide) * scale), height = Int(CGFloat(source.pixelsHigh) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// Pictures older than a day go, so the folder doesn't grow forever.
    private static func sweep(_ folder: URL) {
        let old = Date().addingTimeInterval(-86400)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map({ $0 < old }) == true {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
