import AppKit
import Foundation

/// Where a click on a web link goes: your default browser, a Workbench
/// browser tab, or a browser you pick.
enum WebLinkTarget: Equatable, Hashable {
    case defaultBrowser
    case workbench
    /// A browser by its bundle identifier.
    case app(String)

    /// How it's kept in UserDefaults: empty for the default browser.
    var rawValue: String {
        switch self {
        case .defaultBrowser: ""
        case .workbench: WebLinkTarget.workbenchValue
        case .app(let id): id
        }
    }

    init(rawValue: String) {
        switch rawValue {
        case "": self = .defaultBrowser
        case Self.workbenchValue: self = .workbench
        default: self = .app(rawValue)
        }
    }

    private static let workbenchValue = "workbench"
}

/// A browser installed on this Mac.
struct InstalledBrowser: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let url: URL
    var id: String { bundleID }
}

/// Opens web links from chats, terminals, Markdown files and notifications
/// the way you chose in Settings. Links that aren't web pages (mail, other
/// apps' links, files) always go to the app that handles them.
@MainActor
enum WebLinks {
    /// The `WebLinkTarget` you picked, as its `rawValue`.
    static let targetKey = "webLinkTarget"

    /// Set at launch, so clicks can open Workbench tabs.
    static weak var store: AppStore?

    static var target: WebLinkTarget {
        get { WebLinkTarget(rawValue: UserDefaults.standard.string(forKey: targetKey) ?? "") }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: targetKey) }
    }

    static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// An HTML file on this Mac, like a preview page an agent wrote. It's
    /// a web page too, so it opens where web links do, not in whatever app
    /// edits HTML.
    static func isLocalPage(_ url: URL) -> Bool {
        url.isFileURL && ["html", "htm", "xhtml"].contains(url.pathExtension.lowercased())
    }

    /// Opens a clicked link where you chose.
    static func open(_ url: URL) {
        guard isWebLink(url) || isLocalPage(url) else {
            NSWorkspace.shared.open(url)
            return
        }
        if target == .workbench, openInWorkbench(url) { return }
        openInBrowser(url)
    }

    /// Opens a page outside Workbench: in the browser you picked, or your
    /// default one. For "Open in your browser" buttons, and for links when
    /// a Workbench tab isn't an option.
    static func openInBrowser(_ url: URL) {
        // The default app for an .html file can be an editor, so a local
        // page goes to the default browser by name.
        let fallback = isLocalPage(url) ? defaultBrowserURL : nil
        guard isWebLink(url) || isLocalPage(url), let app = chosenBrowserURL ?? fallback else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            // Gone since it was picked, or it refused: the default still works.
            if error != nil { Task { @MainActor in NSWorkspace.shared.open(url) } }
        }
    }

    /// The app for `.app`, when it's still installed.
    private static var chosenBrowserURL: URL? {
        guard case .app(let id) = target else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    /// The app that opens web pages.
    private static var defaultBrowserURL: URL? {
        URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// In a new browser tab beside the current one. False when there's no
    /// project on this Mac on screen to open it in.
    private static func openInWorkbench(_ url: URL) -> Bool {
        guard let store, let project = store.selectedProject, store.selectedRemote == nil else { return false }
        store.openBrowserTab(url, in: project.id)
        return true
    }

    /// Every app that says it opens web pages, by name, without Workbench.
    static func installedBrowsers() -> [InstalledBrowser] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url -> InstalledBrowser? in
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  id != own, seen.insert(id).inserted else { return nil }
            let name = FileManager.default.displayName(atPath: url.path)
            return InstalledBrowser(bundleID: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, url: url)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name of your default browser, for the setting's first choice.
    static var defaultBrowserName: String? {
        guard let probe = URL(string: "https://example.com"),
              let url = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

// MARK: - Open With

extension WebLinks {
    /// The right-click menu for a link: open it the usual way, in a
    /// Workbench tab, or in any installed browser, or copy it.
    static func menu(for url: URL) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(LinkMenuItem("Open Link") { ArtifactLinks.open(url) })
        if canOpenInWorkbench {
            menu.addItem(LinkMenuItem("Open in Workbench Tab") { _ = openInWorkbench(url) })
        }
        let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        openWith.submenu = openWithMenu(for: url)
        menu.addItem(openWith)
        menu.addItem(.separator())
        menu.addItem(LinkMenuItem("Copy Link") {
            Toasts.shared.copy(url.absoluteString, saying: "Link copied", symbol: "link")
        })
        return menu
    }

    /// Every installed browser, with the default one marked.
    static func openWithMenu(for url: URL) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let defaultID = defaultBrowserID
        for browser in installedBrowsers() {
            let title = browser.bundleID == defaultID ? "\(browser.name) (Default)" : browser.name
            let item = LinkMenuItem(title) { open(url, with: browser) }
            let icon = NSWorkspace.shared.icon(forFile: browser.url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let none = NSMenuItem(title: "No Browsers Found", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        return menu
    }

    static func open(_ url: URL, with browser: InstalledBrowser) {
        NSWorkspace.shared.open([url], withApplicationAt: browser.url, configuration: NSWorkspace.OpenConfiguration())
    }

    private static var canOpenInWorkbench: Bool {
        store?.selectedProject != nil && store?.selectedRemote == nil
    }

    private static var defaultBrowserID: String? {
        guard let probe = URL(string: "https://example.com"),
              let url = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}

/// A menu item that runs a closure, so menus can be built without a target.
@MainActor
func LinkMenuItem(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
    let action = MenuAction(run)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.go), keyEquivalent: "")
    item.target = action
    // The item keeps its action alive; `target` alone is weak.
    item.representedObject = action
    return item
}

private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func go() { run() }
}
