import SwiftUI
import BenchKit

/// What's left of the sidebar when it's collapsed: a thin column of
/// project icons, so you can still see your projects and switch between
/// them. Each icon shows what its agents are doing; hover for the name.
struct ProjectRail: View {
    @Environment(AppStore.self) private var store
    private var shownItems = ShownSidebarItems()

    static let width: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            // The traffic lights sit over the top of the rail.
            Color.clear
                .frame(height: WindowChrome.bandHeight)
                .background(WindowTitleArea())
            if shownItems.contains(.overview) {
                RailOverviewButton()
                    .padding(.top, 6)
                Divider()
                    .frame(width: 24)
                    .padding(.vertical, 8)
            } else {
                Color.clear.frame(height: 6)
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(projects) { project in
                        let inside = store.sidebarProjectsInside(project.id).hidden
                        let hidden = store.sidebarWorktrees(of: project.id).hidden
                            + inside.flatMap { [$0] + store.worktrees(of: $0.id) }
                        RailProjectButton(project: project, isSelected: isSelected(project), hidden: hidden)
                        ForEach(store.worktrees(of: project.id).filter { worktree in
                            !hidden.contains { $0.id == worktree.id }
                        }) { worktree in
                            RailProjectButton(project: worktree, isSelected: isSelected(worktree))
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            .animation(.snappy(duration: 0.2), value: projects.map(\.id))
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The sidebar's listed projects on this Mac, in its order, plus the
    /// selected one if it's tucked away under Inactive.
    private var projects: [Project] {
        var list = store.listedEntries
            .filter { $0.host == nil }
            .compactMap { store.project($0.projectID) }
            .filter { !$0.isWorktree }
        // Folded away under the project whose folder they're in.
        let hidden = Set(list.flatMap { store.sidebarProjectsInside($0.id).hidden.map(\.id) })
        list.removeAll { hidden.contains($0.id) }
        if let selected = store.selectedProjectID.flatMap({ store.project(store.rootID(of: $0)) }),
           !list.contains(where: { $0.id == selected.id }) {
            list.append(selected)
        }
        return list
    }

    private func isSelected(_ project: Project) -> Bool {
        !store.showsPage && store.selectedRemote == nil && project.id == store.selectedProjectID
    }
}

/// One project in the rail: its icon, with a dot for its agents' activity.
/// Worktrees get a smaller icon so they read as belonging to the one above.
private struct RailProjectButton: View {
    @Environment(AppStore.self) private var store
    @Environment(TerminalManager.self) private var terminals
    @Environment(ProjectIcons.self) private var icons
    let project: Project
    let isSelected: Bool
    /// Worktrees and projects folded away in the sidebar. Its mark speaks for them too.
    var hidden: [Project] = []
    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        let activity = TabActivity.mostNotable(([project] + hidden).map { terminals.activity(for: $0) }) ?? .idle
        let size: CGFloat = project.isWorktree ? 20 : store.holder(of: project.id) != nil ? 24 : 28
        ProjectIcon(project: project, image: icons.image(for: project), size: size)
            .frame(width: 38, height: project.isWorktree ? 28 : 38)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .fill(isSelected ? Color(nsColor: .controlBackgroundColor)
                          : Color.primary.opacity(isPressed ? 0.12 : isHovering ? 0.07 : 0))
                    .shadow(color: .black.opacity(isSelected ? 0.14 : 0), radius: 3, y: 1)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if store.isWindowed(project.id) {
                    Image(benchSymbol: "macwindow.on.rectangle")
                        .font(.ui(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(2)
                        .background(Circle().fill(.background))
                        .offset(x: 3, y: 3)
                        .accessibilityLabel("In a window of its own")
                }
            }
            .contextMenu {
                if store.isWindowed(project.id) {
                    Button("Move Back to Main Window") { store.moveToMainWindow(project.id) }
                } else {
                    Button("Open in New Window") { store.openInWindow(project.id) }
                }
            }
            .overlay(alignment: .topTrailing) {
                if activity != .idle {
                    ActivityIndicator(activity: activity, size: 10)
                        .padding(2)
                        .background(Circle().fill(.background))
                        .offset(x: 4, y: -4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { store.selectedProjectID = project.id }
            .onPressing { isPressed = $0 }
            .onHover { isHovering = $0 }
            .help(name)
            .task { icons.reload(project) }
            .animation(.easeOut(duration: 0.15), value: isSelected)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .pressAnimation(isPressed)
    }

    /// A worktree goes by its branch, like in the sidebar.
    private var name: String {
        project.isWorktree ? (project.branch ?? project.name) : project.name
    }
}

/// The Overview, at the top of the rail, with how many agents are waiting.
private struct RailOverviewButton: View {
    @Environment(AppStore.self) private var store
    @Environment(TerminalManager.self) private var terminals
    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        let waiting = OverviewView.items(store: store, terminals: terminals).filter { $0.activity == .waiting }.count
        let selected = store.showsOverview
        BenchIcon("square.grid.2x2")
            .font(.ui(size: 14, weight: .medium))
            .frame(width: 38, height: 32)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .fill(selected ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(isPressed ? 0.12 : isHovering ? 0.07 : 0))
                    .shadow(color: .black.opacity(selected ? 0.14 : 0), radius: 3, y: 1)
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if waiting > 0 {
                    Text("\(waiting)")
                        .font(.ui(size: 9, weight: .bold).monospacedDigit())
                        .rolls(with: waiting)
                        .foregroundStyle(Color(light: .white, dark: .black))
                        .padding(.horizontal, 4)
                        .background(Capsule().fill(Theme.Status.waiting))
                        .offset(x: 4, y: -4)
                }
            }
            .contentShape(Rectangle())
            .playsIcons(hovering: isHovering, pressed: isPressed)
            .onTapGesture { store.showOverview(from: .rail) }
            .onPressing { isPressed = $0 }
            .onHover { isHovering = $0 }
            // On the same clocks as the project icons under it.
            .animation(.easeOut(duration: 0.15), value: selected)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .pressAnimation(isPressed)
            .help(waiting > 0 ? "Overview: \(waiting) waiting for you" : "Overview: every agent session at a glance")
    }
}
