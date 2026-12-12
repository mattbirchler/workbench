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

    /// Opens a clicked link where you chose.
    static func open(_ url: URL) {
        guard isWebLink(url) else {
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
        guard isWebLink(url), let app = chosenBrowserURL else {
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
