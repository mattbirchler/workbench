import BenchKit
import Foundation
import Observation
import SwiftUI

/// Where the app is, so a notification tap or a "started" reply from the
/// Mac can take you straight to a session.
///
/// A phone keeps one stack: projects, then a project, then deeper screens.
/// A wide iPad window shows projects in a sidebar like the Mac, so it
/// keeps the chosen project and the screens stacked on top of it apart.
/// Both are kept up to date, so turning or resizing the iPad between the
/// two layouts stays on the same project.
@Observable
final class Navigator {
    /// Folding the Duo replaces the entire navigation stack. Keep the
    /// active editor's position across that replacement only. Normal
    /// navigation (including a push to Changes) ends the handoff.
    struct EditorPosition: Equatable {
        let sessionID: UUID
        let split: Bool
        let text: String
        let selection: TextSelection?
        let focused: Bool
        let expanded: Bool
    }

    @ObservationIgnored var editorPosition: EditorPosition?

    /// The phone's stack. Back at the list, there's no place to reopen.
    var path = NavigationPath() {
        didSet {
            if path.count != oldValue.count { editorPosition = nil }
            if path.isEmpty, oldValue.count > 0 { Self.forgetPlace() }
        }
    }
    /// The project picked in the iPad's sidebar.
    var selected: UUID?
    /// A session to show straight away for the selected project, when a
    /// notification or the Mac pointed at one.
    var selectedSession: UUID?
    /// The project whose New Tab page the iPad shows, in place of a tab.
    var newTabFor: UUID?
    /// The artifact tab the iPad shows for the selected project, in place
    /// of a session.
    var selectedArtifact: UUID?
    /// The iPad's stack above the selected project.
    var detailPath = NavigationPath() {
        didSet { if detailPath.count != oldValue.count { editorPosition = nil } }
    }
    /// A web link from a notification (a pull request), opened once the
    /// app is up.
    var pendingURL: URL?
    /// True while the Send Tasks sheet is up.
    var showsSendTasks = false
    /// True while the Pick Up Tickets sheet is up.
    var showsPickUpTickets = false
    /// True while the Automations sheet is up.
    var showsAutomations = false
    /// What the iPad's inspector last opened in the middle pane, and how
    /// deep the stacks were then, so the next file replaces it instead of
    /// piling up.
    private var inspectorItem: InspectorItem?
    private var inspectorDepth: (detail: Int, phone: Int)?

    func open(projectID: UUID, sessionID: UUID?) {
        Self.remember(projectID: projectID, sessionID: sessionID)
        var path = NavigationPath()
        // Straight to the session, as a row in the list would: the project
        // screen underneath would open the same conversation a second time.
        if let sessionID {
            path.append(SessionRoute(projectID: projectID, sessionID: sessionID))
        } else {
            path.append(projectID)
        }
        self.path = path
        selected = projectID
        selectedSession = sessionID
        selectedArtifact = nil
        newTabFor = nil
        detailPath = NavigationPath()
        inspectorDepth = nil
    }

    /// Opens the Overview: pushed on a phone, and on an iPad what the
    /// main area shows with no project picked, as on the Mac.
    func openOverview(isSplit: Bool) {
        Self.forgetPlace()
        if isSplit {
            selected = nil
            selectedSession = nil
            selectedArtifact = nil
            newTabFor = nil
            detailPath = NavigationPath()
            inspectorDepth = nil
            return
        }
        var path = NavigationPath()
        path.append(OverviewRoute())
        self.path = path
    }

    // MARK: Where you left off

    private static let placeKey = "phone.lastPlace"
    private var hasRestored = false

    /// The project (and tab) open last, to reopen at launch, and each
    /// project's last tab, to go back to when the project is tapped.
    private static func remember(projectID: UUID, sessionID: UUID?) {
        let defaults = UserDefaults.standard
        defaults.set([projectID.uuidString, sessionID?.uuidString].compactMap(\.self), forKey: placeKey)
        if let sessionID { defaults.set(sessionID.uuidString, forKey: "phone.tab.\(projectID)") }
    }

    private static func forgetPlace() {
        UserDefaults.standard.removeObject(forKey: placeKey)
    }

    /// The tab last open in a project, if it's still open.
    static func lastTab(in project: CompanionProject) -> UUID? {
        guard let id = UserDefaults.standard.string(forKey: "phone.tab.\(project.id)").flatMap(UUID.init(uuidString:)) else { return nil }
        return project.sessions.contains { $0.id == id } ? id : nil
    }

    /// Reopens where you were, once, at launch: the project and tab open
    /// when you last left the app, if they're still there. Nothing happens
    /// when something else (a notification) already opened a screen.
    func restore(in snapshot: ProjectsSnapshot) {
        guard !hasRestored else { return }
        hasRestored = true
        guard path.isEmpty, selected == nil,
              let saved = UserDefaults.standard.stringArray(forKey: Self.placeKey),
              let projectID = saved.first.flatMap(UUID.init(uuidString:)),
              let project = snapshot.projects.first(where: { $0.id == projectID }) else { return }
        let sessionID = saved.dropFirst().first.flatMap(UUID.init(uuidString:))
        open(projectID: projectID, sessionID: project.sessions.contains { $0.id == sessionID } ? sessionID : nil)
    }

    /// Opens a project's New Tab page, beside its tabs: on the phone's
    /// stack it takes the open tab's place, as switching tabs does.
    func newTab(projectID: UUID, isSplit: Bool) {
        if isSplit {
            selected = projectID
            selectedSession = nil
            selectedArtifact = nil
            newTabFor = projectID
            detailPath = NavigationPath()
            inspectorDepth = nil
            return
        }
        var path = path
        if !path.isEmpty { path.removeLast() }
        path.append(NewTabRoute(projectID: projectID))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.path = path }
        selected = projectID
        newTabFor = nil
    }

    /// Goes from one of a project's tabs to another. On the phone's stack
    /// the new one takes the old one's place, so Back still goes where it
    /// did before.
    func switchTab(projectID: UUID, sessionID: UUID, isSplit: Bool) {
        Self.remember(projectID: projectID, sessionID: sessionID)
        guard !isSplit, !path.isEmpty else { return open(projectID: projectID, sessionID: sessionID) }
        var path = path
        path.removeLast()
        path.append(SessionRoute(projectID: projectID, sessionID: sessionID))
        // In one step and without sliding: it's the same place, not a
        // screen further.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.path = path }
        selected = projectID
        selectedSession = sessionID
        selectedArtifact = nil
        newTabFor = nil
        detailPath = NavigationPath()
        inspectorDepth = nil
    }

    /// Goes to one of a project's artifact tabs, in place of the tab that's
    /// open, as `switchTab` does for a session.
    func showArtifact(projectID: UUID, tabID: UUID, isSplit: Bool) {
        if isSplit {
            selected = projectID
            selectedSession = nil
            selectedArtifact = tabID
            newTabFor = nil
            detailPath = NavigationPath()
            inspectorDepth = nil
            return
        }
        var path = path
        if !path.isEmpty { path.removeLast() }
        path.append(ArtifactTabRoute(projectID: projectID, tabID: tabID))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.path = path }
        selected = projectID
        newTabFor = nil
    }

    /// Picks a project in the iPad's sidebar.
    func select(_ projectID: UUID) {
        Self.remember(projectID: projectID, sessionID: nil)
        selected = projectID
        selectedSession = nil
        selectedArtifact = nil
        newTabFor = nil
        detailPath = NavigationPath()
        var path = NavigationPath()
        path.append(projectID)
        self.path = path
        inspectorDepth = nil
    }

    /// Goes one screen further from the current project, in both layouts.
    func push<Route: Hashable>(_ route: Route) {
        path.append(route)
        detailPath.append(route)
        // Something else on top now: the inspector's item isn't showing.
        inspectorDepth = nil
    }

    /// Shows a diff, file or commit from the inspector in the middle pane,
    /// in place of the one it showed last if that's still on top.
    func show(_ item: InspectorItem) {
        if let depth = inspectorDepth, depth.detail == detailPath.count, depth.detail > 0 {
            detailPath.removeLast()
            if depth.phone == path.count, depth.phone > 0 { path.removeLast() }
        }
        switch item {
        case .diff(let route): push(route)
        case .file(let route): push(route)
        case .commit(let route): push(route)
        }
        inspectorItem = item
        inspectorDepth = (detailPath.count, path.count)
    }

    /// The inspector's item, while it's still the screen on top.
    var shownInspectorItem: InspectorItem? {
        guard let depth = inspectorDepth, depth.detail == detailPath.count else { return nil }
        return inspectorItem
    }

    func reset() {
        path = NavigationPath()
        selected = nil
        selectedSession = nil
        selectedArtifact = nil
        detailPath = NavigationPath()
        inspectorDepth = nil
    }
}

/// Something the iPad's inspector opens in the middle pane.
enum InspectorItem: Hashable {
    case diff(DiffRoute)
    case file(FileRoute)
    case commit(CommitRoute)
}

/// The iPad's inspector, for the screens that show its button.
struct InspectorToggle {
    var isShown: Bool
    var toggle: () -> Void
}

extension EnvironmentValues {
    /// Shows or hides the iPad's project sidebar. Set only on the screen at
    /// the bottom of the iPad's detail stack, where there's nothing to go
    /// back to, so a screen with its own header shows this instead of Back.
    @Entry var toggleSidebar: (() -> Void)?

    /// True where projects sit in a sidebar beside the chat (a wide iPad
    /// window, an open iPhone Duo turned sideways), not in one stack.
    @Entry var isSplitLayout = false

    /// True where the system runs its bar down the side of the screen: an
    /// iPhone Duo that's closed, or open and turned sideways. Never true on
    /// other iPhones or an iPad.
    var hasVerticalBar: Bool {
        if #available(iOS 27.1, *) { toolbarVerticalEdge != nil } else { false }
    }
    /// The room above a header this app draws in place of the system's bar.
    /// Under a status bar a little is plenty. Where the bar runs down the
    /// side, the clock and the rest go with it and nothing holds the header
    /// off the top of the screen, so it keeps the margin the sides have.
    var headerTopGap: CGFloat { hasVerticalBar ? 16 : 6 }
    /// Shows or hides the iPad's inspector. Set wherever the inspector can
    /// show, so headers draw its button and menus leave out what it holds.
    @Entry var inspector: InspectorToggle?
    /// Set inside the inspector: diffs, files and commits open in the
    /// middle pane through this rather than inside the narrow pane.
    @Entry var showInMain: ((InspectorItem) -> Void)?
}
