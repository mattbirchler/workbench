import Foundation

/// A page with a row of its own above the projects in the sidebar. Each one
/// can be hidden in Settings › Sidebar & Menu Bar, and stays in the View
/// menu and the command bar when it is.
///
/// A new page above the projects gets a case here. That gives it its
/// switch in Settings, its place in exported settings, and its Hide command.
/// Its row then goes in `SidebarView.localList` with the others.
enum SidebarItem: String, CaseIterable, Identifiable {
    case overview, automations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .automations: "Automations"
        }
    }

    /// What the page is, under its switch in Settings.
    var detail: String {
        switch self {
        case .overview: "Every agent session at a glance."
        case .automations: "Prompts Workbench sends to an agent on a schedule."
        }
    }

    /// The preference that's false while the row is hidden. Shown when unset.
    nonisolated var shownKey: String { "sidebarShows.\(rawValue)" }

    var isShown: Bool {
        get { UserDefaults.standard.object(forKey: shownKey) as? Bool ?? true }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: shownKey) }
    }

    /// The group in Settings with a switch for each item.
    static let settingsGroup = "Sidebar Items"
    static let settingsEntry = SettingsEntry(page: .sidebar, title: settingsGroup,
                                             keywords: "hide show overview automations pages rows top")
}
