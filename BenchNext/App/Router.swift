import BenchKit
import Foundation
import Observation

/// Every screen that can be shown, by what it shows rather than how it
/// was reached, so links from notifications, widgets and URLs land the
/// same way taps do.
enum Route: Hashable, Codable {
    /// A project, on the tab it would show on the Mac.
    case project(mac: String, id: UUID)
    /// A project, on this session's tab.
    case session(mac: String, id: UUID)
    case changes(mac: String, project: UUID)
    case diff(mac: String, project: UUID, change: FileChange)
    case commit(mac: String, project: UUID, hash: String)
    case files(mac: String, project: UUID)
    case file(mac: String, project: UUID, path: String)
    case artifacts(mac: String, project: UUID)
    case pastSessions(mac: String, project: UUID)
    case mac(id: String)
    case overview
    case settings
    case search
}

/// Where the app is, as the Mac's window would have it: the sidebar is
/// always the start, and `path` is what's open beside it (on an iPad) or
/// on top of it (on an iPhone).
@MainActor
@Observable
final class Router {
    var path: [Route] = [] { didSet { save() } }

    /// The Brain Dump sheet, open with this text.
    var brainDump: BrainDumpRequest?
    /// The New Agent sheet, for this project.
    var newAgent: NewAgentRequest?
    /// The Linear ticket picker, for this Mac.
    var tickets: TicketsRequest?

    struct BrainDumpRequest: Identifiable {
        let id = UUID()
        var text: String = ""
        var mac: String?
    }

    struct NewAgentRequest: Identifiable {
        let id = UUID()
        var mac: String
        var project: UUID
    }

    struct TicketsRequest: Identifiable {
        let id = UUID()
        var mac: String
    }

    @ObservationIgnored private var restoring = false

    init() {
        restoring = true
        if let data = UserDefaults.standard.data(forKey: "router.path"), let saved = try? JSONDecoder().decode([Route].self, from: data) {
            path = saved.filter { $0 != .settings && $0 != .search }
        }
        restoring = false
    }

    private func save() {
        guard !restoring else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(path), forKey: "router.path")
    }

    /// Shows a screen on top of what's open. From outside the app (a
    /// notification, a widget, a link) it replaces what's open instead.
    func open(_ route: Route, fromOutside: Bool = false) {
        if fromOutside {
            path = [route]
        } else if path.last != route {
            path.append(route)
        }
    }

    /// Shows several screens at once, the last on top.
    func open(_ routes: [Route]) {
        for route in routes { open(route) }
    }

    /// What clicking in the Mac's sidebar does: this, in place of
    /// whatever was open.
    func select(_ route: Route) {
        path = [route]
    }

    /// Back to the sidebar (on an iPad, the Overview beside it).
    func showSidebar() {
        path = []
    }

    /// The project or session at the root, which the sidebar marks.
    var selected: Route? { path.first }

    /// `workbench-next://session/<mac>/<id>`, `…/project/<mac>/<id>`,
    /// `…/new?text=…`, `…/now`, `…/today`.
    func open(url: URL) {
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "session":
            if parts.count >= 2, let id = UUID(uuidString: parts[1]) { open(.session(mac: parts[0], id: id), fromOutside: true) }
        case "project":
            if parts.count >= 2, let id = UUID(uuidString: parts[1]) { open(.project(mac: parts[0], id: id), fromOutside: true) }
        case "new":
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "text" }?.value
            brainDump = BrainDumpRequest(text: text ?? "")
        case "now":
            path = []
        case "today", "overview":
            path = [.overview]
        default:
            break
        }
    }

    /// Drops screens for things that no longer exist (a closed session).
    func prune(_ exists: (Route) -> Bool) {
        let kept = path.prefix { exists($0) }.map { $0 }
        if kept.count != path.count { path = kept }
    }
}
