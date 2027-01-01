import BenchKit
import SwiftUI

/// One row across the top of the sidebar naming the Mac whose projects
/// the sidebar lists. Clicking it opens a menu of this Mac and every Mac
/// it's paired with, plus Add a Mac. The other Macs show as status dots
/// at the row's trailing edge, so a dropped connection is still visible.
struct MacSwitcher: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsAddMac = false
    @State private var forgetting: String?
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                menuItems
            } label: {
                label.contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(current.map(helpText) ?? "Projects on this Mac. Click to switch Macs.")
            .accessibilityLabel("Showing projects on \(currentName)")
            .accessibilityHint("Opens a menu of your Macs")
            // With no other Mac paired, a + right on the row, so adding one
            // stays a click away rather than inside the menu.
            if macs.macs.isEmpty {
                Button { showsAddMac = true } label: {
                    BenchIcon("plus")
                        .font(.ui(size: 11, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .playsIcons()
                .foregroundStyle(.secondary)
                .help("Add a Mac running Workbench")
                .accessibilityLabel("Add a Mac")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, macs.macs.isEmpty ? 4 : 10)
        .frame(height: 30)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.08 : 0.05))
        }
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .padding(.horizontal, 10)
        // Around the row, the window drags and zooms like a title bar.
        .background(WindowTitleArea())
        .onChange(of: store.selectedRemote) { _, selection in
            if let selection { macs.lastProject[selection.host] = selection.projectID }
        }
        .sheet(isPresented: $showsAddMac) { AddMacSheet() }
        .confirmationDialog("Forget \(forgetting.map { macs.name(for: $0) } ?? "this Mac")?",
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) {
                guard let host = forgetting else { return }
                if store.sidebarHost == host || store.selectedRemote?.host == host { show(nil) }
                store.removeFromActive(host: host)
                macs.forget(host: host)
            }
        } message: {
            Text("To see its projects again, paste its pairing link again.")
        }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.environment["BENCH_SHOW_ADD_MAC"] != nil { showsAddMac = true } }
        // BENCH_SHOW_FIRST_MAC=1 switches the sidebar to the first other
        // Mac a few seconds after launch, for screenshots.
        .task {
            guard ProcessInfo.processInfo.environment["BENCH_SHOW_FIRST_MAC"] != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            show(macs.macs.first?.host)
        }
        #endif
    }

    /// The paired Mac the sidebar is showing, or nil for this Mac.
    private var current: String? { store.sidebarHost }

    private var currentName: String { current.map { macs.name(for: $0) } ?? "This Mac" }

    private var label: some View {
        HStack(spacing: 8) {
            Image(benchSymbol: current == nil ? "laptopcomputer" : "desktopcomputer")
                .font(.ui(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .overlay(alignment: .bottomTrailing) {
                    // A paired Mac that isn't connected says so right here.
                    if let current, macs.client(for: current)?.status != .connected {
                        Circle().fill(dotColor(current))
                            .frame(width: 6, height: 6)
                            .offset(x: 2, y: 1)
                    }
                }
            Text(currentName)
                .font(.ui(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Image(benchSymbol: "chevron.up.chevron.down")
                .font(.ui(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 6)
            others
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 30)
    }

    /// The Macs not being shown: a dot each for the paired ones, and a count.
    @ViewBuilder private var others: some View {
        let hosts = macs.macs.map(\.host).filter { $0 != current }
        let count = hosts.count + (current == nil ? 0 : 1)
        if count > 0 {
            HStack(spacing: 3) {
                ForEach(hosts.prefix(4), id: \.self) { host in
                    Circle().fill(dotColor(host)).frame(width: 6, height: 6)
                }
                Text("\(count) more")
                    .font(.ui(size: Theme.TypeScale.meta, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .padding(.leading, hosts.isEmpty ? 0 : 2)
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var menuItems: some View {
        Picker("Mac", selection: Binding(get: { current ?? "" }, set: { show($0.isEmpty ? nil : $0) })) {
            Label { Text("This Mac") } icon: { Image(benchSymbol: "laptopcomputer") }
                .tag("")
            ForEach(macs.macs) { mac in
                Label { Text(menuTitle(mac.host)) } icon: { Image(nsImage: Self.dot(NSColor(dotColor(mac.host)))) }
                    .tag(mac.host)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        if !macs.macs.isEmpty {
            Toggle("Open to \(currentName) at Launch", isOn: Binding(
                get: { macs.launchHost == current },
                // Turning it off for another Mac goes back to this one.
                set: { macs.openAtLaunch(host: $0 ? current : nil) }))
            Divider()
        }
        if let current {
            Button("Reconnect \(macs.name(for: current))") { macs.reconnect(host: current) }
            Button("Forget \(macs.name(for: current))…") { forgetting = current }
            Divider()
        }
        Button("Add a Mac…") { showsAddMac = true }
    }

    /// A paired Mac's name, with what's wrong when it isn't connected.
    private func menuTitle(_ host: String) -> String {
        switch macs.client(for: host)?.status {
        case .connected: macs.name(for: host)
        case .connecting: "\(macs.name(for: host)) (Connecting)"
        default: "\(macs.name(for: host)) (Not Connected)"
        }
    }

    /// A colored dot for a menu item: menus draw SwiftUI colors as
    /// template images, so it's drawn as a plain image instead.
    private static func dot(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: 6, height: 6)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Switches the sidebar to a Mac, and the main area to the project you
    /// last had open there (or its first one).
    private func show(_ host: String?) {
        guard let host else {
            store.selectedRemote = nil
            store.sidebarHost = nil
            return
        }
        guard host != store.sidebarHost else { return }
        let projects = macs.client(for: host)?.snapshot?.projects ?? []
        if let id = macs.lastProject[host].flatMap({ id in projects.first { $0.id == id }?.id })
            ?? macs.client(for: host)?.snapshot?.topLevel.first?.id {
            store.selectedRemote = RemoteSelection(host: host, projectID: id)
        }
        store.sidebarHost = host
    }

    private func dotColor(_ host: String) -> Color {
        switch macs.client(for: host)?.status {
        case .connected: ActivityBackground.done
        case .connecting: ActivityBackground.waiting
        default: Color.secondary.opacity(0.5)
        }
    }

    private func helpText(_ host: String) -> String {
        let client = macs.client(for: host)
        switch client?.status {
        case .connected: return "Projects on \(macs.name(for: host)). Click to switch Macs."
        default: return macs.problem(for: host) ?? (client?.status == .connecting ? "Connecting to \(host)" : "Not connected to \(host)")
        }
    }
}

/// The sidebar's list when another Mac is picked: its projects in the
/// same sections as this Mac's. Pinned and Active on the raised tray,
/// Recent in compact rows, and Inactive, dimmed, folding away. Pinned
/// rows drag to change their order on that Mac. When that Mac sorts its
/// sidebar into custom groups, its groups instead, then Ungrouped.
struct RemoteProjectList: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(AppStore.self) private var store
    let host: String
    /// The ⌘1 to ⌘9 hints, while Command is held.
    var shortcuts: [SidebarShortcuts.Target: Int] = [:]
    @AppStorage("inactiveCollapsed") private var inactiveCollapsed = false
    /// Which of other Macs' groups are folded away here (see RemoteGroupFolds).
    @AppStorage(RemoteGroupFolds.key) private var folds = ""
    @State private var dragging: UUID?
    /// The order just dragged into, shown until that Mac's next snapshot
    /// agrees, so rows don't snap back for a second.
    @State private var pendingOrder: [UUID]?
    @State private var showsAddProject = false
    private var shownItems = ShownSidebarItems()

    private var client: CompanionClient? { macs.client(for: host) }
    /// Whether that Mac can add a folder as a project for us.
    private var canAdd: Bool { client?.canAddProjects == true && client?.status == .connected }
    private var addHelp: String { "Add a Project on \(macs.name(for: host))" }

    var body: some View {
        ScrollView {
            if let client, let snapshot = client.snapshot {
                let list = ordered(snapshot.topLevel)
                let current = currentSections(list)
                let recent = list.filter { $0.placement == .recent }
                let inactive = list.filter { $0.placement == .inactive }
                // Not lazy, like this Mac's list (see SidebarView): a lazy
                // stack lays the window out again on every scroll step.
                VStack(spacing: 0) {
                    if client.canAutomate, shownItems.contains(.automations) {
                        // That Mac's automations, where this Mac has its Overview.
                        let running = (client.automations?.runs ?? []).filter { $0.state == .running }
                        SidebarPageRow(item: .automations, symbol: "clock", isSelected: store.showsAutomations,
                                       waiting: running.filter(\.needsYou).count, working: running.filter { !$0.needsYou }.count,
                                       help: "Prompts Workbench on \(macs.name(for: host)) sends to an agent on a schedule") {
                            store.showsAutomations = true
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                    }
                    if let grouped = snapshot.grouped {
                        customGroups(grouped, client: client, snapshot: snapshot)
                    } else {
                        if !current.isEmpty {
                            VStack(spacing: 5) {
                                ForEach(Array(current.enumerated()), id: \.element.title) { index, section in
                                    SectionTitle(title: section.title, symbol: section.title == "Pinned" ? "pin.fill" : nil,
                                                 addsProject: index == 0 && canAdd, isLoading: index == 0 && isConnecting,
                                                 add: { showsAddProject = true }, addHelp: addHelp)
                                        .padding(.top, index == 0 ? 0 : 6)
                                    rows(section.projects, compact: false, client: client, snapshot: snapshot)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                        }
                        if !recent.isEmpty {
                            SectionTitle(title: "Recent", hint: snapshot.recentHint, addsProject: current.isEmpty && canAdd,
                                         isLoading: current.isEmpty && isConnecting,
                                         add: { showsAddProject = true }, addHelp: addHelp)
                                .padding(.horizontal, 10)
                            VStack(spacing: 1) {
                                rows(recent, compact: true, client: client, snapshot: snapshot)
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 4)
                        }
                        if current.isEmpty && recent.isEmpty {
                            SectionTitle(title: "Projects", addsProject: canAdd, isLoading: isConnecting,
                                         add: { showsAddProject = true }, addHelp: addHelp)
                                .padding(.horizontal, 10)
                            Text(snapshot.projects.isEmpty
                                 ? "No projects in Workbench on \(macs.name(for: host))"
                                 : "Projects used on \(macs.name(for: host)) in the last day show up here.")
                                .font(.ui(size: 11))
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 8)
                        }
                        if !inactive.isEmpty {
                            InactiveHeader(count: inactive.count, busiest: busiest(inactive, snapshot: snapshot),
                                           collapsed: $inactiveCollapsed)
                            Fold(isOpen: !inactiveCollapsed) {
                                VStack(spacing: 1) {
                                    ForEach(inactive) { project in
                                        block(project, compact: true, client: client, snapshot: snapshot)
                                            // The back catalog: quieter until you pick one.
                                            .opacity(isPicked(project, snapshot: snapshot) ? 1 : 0.6)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.bottom, 12)
                            }
                        }
                    }
                }
                // As on this Mac's list: a row changing state takes its neighbours along.
                .animation(SidebarMotion.rowChange, value: snapshot.projects.map(\.activity))
                .animation(.snappy(duration: 0.2), value: snapshot.groups)
                .animation(.snappy(duration: 0.2), value: folds)
                .animation(.snappy(duration: 0.2), value: store.foldedProjects)
                .animation(.snappy(duration: 0.2), value: list.map(\.id))
                .animation(.snappy(duration: 0.2), value: list.map(\.placement))
                .animation(.snappy(duration: 0.2), value: inactiveCollapsed)
                .animation(.easeOut(duration: 0.15), value: store.selectedRemote)
            } else {
                status
            }
        }
        .onChange(of: client?.snapshot?.topLevel.map(\.id)) {
            // That Mac's answer to a drag is the next change in order.
            pendingOrder = nil
        }
        .sheet(isPresented: $showsAddProject) {
            AddRemoteProjectSheet(host: host)
        }
    }

    private var isConnecting: Bool { client?.status == .connecting }

    /// That Mac's own groups on the raised tray, each folding away, then
    /// everything else in compact rows under Ungrouped: its sidebar as it
    /// looks there. Folding is this Mac's own. Empty groups are left out,
    /// since nothing can be dragged into them from here.
    @ViewBuilder
    private func customGroups(_ grouped: GroupedProjects, client: CompanionClient,
                              snapshot: ProjectsSnapshot) -> some View {
        let sections = grouped.sections.filter { !$0.projects.isEmpty }
        if !sections.isEmpty {
            VStack(spacing: 5) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    let key = section.group.id.uuidString
                    let folded = RemoteGroupFolds.isFolded(key, in: folds)
                    RemoteGroupHeader(title: section.group.name, count: section.projects.count, collapsed: folded,
                                      busiest: busiest(section.projects, snapshot: snapshot),
                                      addsProject: index == 0 && canAdd, isLoading: index == 0 && isConnecting,
                                      add: { showsAddProject = true }, addHelp: addHelp) {
                        folds = RemoteGroupFolds.toggling(key, in: folds)
                    }
                    .padding(.top, index == 0 ? 0 : 4)
                    Fold(isOpen: !folded) {
                        VStack(spacing: 5) {
                            rows(section.projects, compact: false, client: client, snapshot: snapshot, reorders: false)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        if !grouped.ungrouped.isEmpty {
            let key = RemoteGroupFolds.ungroupedKey(host: host)
            let folded = RemoteGroupFolds.isFolded(key, in: folds)
            RemoteGroupHeader(title: "Ungrouped", count: grouped.ungrouped.count, collapsed: folded,
                              busiest: busiest(grouped.ungrouped, snapshot: snapshot),
                              addsProject: sections.isEmpty && canAdd, isLoading: sections.isEmpty && isConnecting,
                              add: { showsAddProject = true }, addHelp: addHelp) {
                folds = RemoteGroupFolds.toggling(key, in: folds)
            }
            // Lined up with the group headers on the tray above, as on this Mac's list.
            .padding(.horizontal, 10)
            Fold(isOpen: !folded) {
                VStack(spacing: 1) {
                    rows(grouped.ungrouped, compact: true, client: client, snapshot: snapshot, reorders: false)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        if sections.isEmpty && grouped.ungrouped.isEmpty {
            SectionTitle(title: "Projects", addsProject: canAdd, isLoading: isConnecting,
                         add: { showsAddProject = true }, addHelp: addHelp)
                .padding(.horizontal, 10)
            Text("No projects in Workbench on \(macs.name(for: host))")
                .font(.ui(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
    }

    /// Pinned and Active, for the tray, leaving out empty ones. A Mac too
    /// old to sort its projects sends them all as one list.
    private func currentSections(_ list: [CompanionProject]) -> [(title: String, projects: [CompanionProject])] {
        let all: [(title: String, projects: [CompanionProject])] = [
            ("Pinned", list.filter { $0.placement == .pinned }),
            ("Active", list.filter { $0.placement == .active }),
            ("Projects", list.filter { $0.placement == nil }),
        ]
        return all.filter { !$0.projects.isEmpty }
    }

    /// One section's rows. Only pinned ones (or all of them, on a Mac that
    /// doesn't sort its projects) drag to reorder, and none in that Mac's
    /// custom groups.
    @ViewBuilder
    private func rows(_ projects: [CompanionProject], compact: Bool, client: CompanionClient,
                      snapshot: ProjectsSnapshot, reorders: Bool = true) -> some View {
        ForEach(projects) { project in
            block(project, compact: compact, client: client, snapshot: snapshot, reorders: reorders)
        }
    }

    /// A project with its agents' worktrees indented under it.
    @ViewBuilder
    private func block(_ project: CompanionProject, compact: Bool, client: CompanionClient,
                       snapshot: ProjectsSnapshot, reorders: Bool = true) -> some View {
        let reorders = reorders && (project.placement == nil || project.placement == .pinned)
        RemoteProjectRow(host: host, project: project, icon: client.icons[project.id], indented: false,
                         shortcut: shortcuts[.remote(host: host, projectID: project.id)], compact: compact)
            .onDrag {
                guard reorders else { return NSItemProvider() }
                dragging = project.id
                return NSItemProvider(object: project.id.uuidString as NSString)
            }
            .sidebarDrop(RemoteReorderDelegate(
                target: project.id, dragging: $dragging,
                order: {
                    ordered(client.snapshot?.topLevel ?? [])
                        .filter { $0.placement == nil || $0.placement == .pinned }.map(\.id)
                },
                move: { ids in
                    let rest = ordered(client.snapshot?.topLevel ?? []).map(\.id).filter { !ids.contains($0) }
                    pendingOrder = ids + rest
                    client.reorderProjects(ids: ids)
                }))
        ForEach(store.remoteWorktrees(of: project.id, host: host, in: snapshot).listed) { worktree in
            RemoteProjectRow(host: host, project: worktree, icon: client.icons[project.id], indented: true,
                             shortcut: shortcuts[.remote(host: host, projectID: worktree.id)], compact: compact)
                .padding(.leading, compact ? 14 : 18)
        }
    }

    /// Whether the open project is this one or one of its worktrees.
    private func isPicked(_ project: CompanionProject, snapshot: ProjectsSnapshot) -> Bool {
        guard !store.showsPage, let selected = store.selectedRemote, selected.host == host else { return false }
        return selected.projectID == project.id || snapshot.worktrees(of: project.id).contains { $0.id == selected.projectID }
    }

    /// Waiting first, then working, among folded projects and their worktrees.
    private func busiest(_ projects: [CompanionProject], snapshot: ProjectsSnapshot) -> TabActivity? {
        TabActivity.busiest(projects.flatMap { [$0] + snapshot.worktrees(of: $0.id) }.map(\.activity.tabActivity))
    }

    /// Top-level projects in that Mac's order, or the order just dragged into.
    private func ordered(_ projects: [CompanionProject]) -> [CompanionProject] {
        guard let pendingOrder else { return projects }
        return projects.sorted { a, b in
            (pendingOrder.firstIndex(of: a.id) ?? .max) < (pendingOrder.firstIndex(of: b.id) ?? .max)
        }
    }

    /// Shown until the first snapshot arrives.
    private var status: some View {
        VStack(spacing: 8) {
            let problem = macs.problem(for: host)
            if client?.status == .connecting {
                Text("Connecting to \(macs.name(for: host))…")
                if let problem {
                    Text(problem)
                        .font(.ui(size: 10))
                        .textSelection(.enabled)
                }
            } else {
                Text(problem ?? "Not connected to \(macs.name(for: host)).")
                    .textSelection(.enabled)
                Button("Reconnect") { macs.reconnect(host: host) }
                    .controlSize(.small)
            }
        }
        .font(.ui(size: 12))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.top, 24)
        .padding(.horizontal, 16)
    }
}

extension AppStore {
    /// Another Mac's project's worktrees: the rows this Mac's sidebar lists,
    /// and the ones hidden while the project is folded here. The one on
    /// screen is never hidden.
    func remoteWorktrees(of projectID: UUID, host: String,
                         in snapshot: ProjectsSnapshot) -> (listed: [CompanionProject], hidden: [CompanionProject]) {
        let all = snapshot.worktrees(of: projectID)
        guard foldedProjects.contains(projectID) else { return (all, []) }
        let shown = selectedRemote?.host == host ? selectedRemote?.projectID : nil
        return (all.filter { $0.id == shown }, all.filter { $0.id != shown })
    }
}

/// Switching to a Mac before its projects arrived, or launching to one,
/// leaves the main area on a local project. This opens one of that Mac's
/// once they're here. Not part of the sidebar, which may be collapsed.
struct OpensRemoteProject: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(AppStore.self) private var store

    var body: some View {
        Color.clear
            .onChange(of: store.remoteToOpen(in: store.sidebarHost.flatMap { macs.client(for: $0)?.snapshot }), initial: true) { _, remote in
                if let remote { store.selectedRemote = remote }
            }
    }
}

extension AppStore {
    /// The project to open on the Mac the sidebar shows, or nil when one of
    /// its projects is open already. A page you opened while it connected
    /// (Settings, the Overview) stays up until you leave it.
    func remoteToOpen(in snapshot: ProjectsSnapshot?) -> RemoteSelection? {
        guard let host = sidebarHost, selectedRemote?.host != host, !showsPage,
              let first = snapshot?.grouped?.listed.first ?? snapshot?.topLevel.first else { return nil }
        return RemoteSelection(host: host, projectID: first.id)
    }
}

/// Which of other Macs' custom groups are folded away in this Mac's
/// sidebar: group ids, and one Ungrouped key per Mac, a line each.
enum RemoteGroupFolds {
    static let key = "remoteCollapsedGroups"

    static func ungroupedKey(host: String) -> String { "ungrouped@\(host)" }

    static func isFolded(_ key: String, in stored: String) -> Bool {
        stored.split(separator: "\n").contains { $0 == key }
    }

    static func toggling(_ key: String, in stored: String) -> String {
        var keys = stored.split(separator: "\n").map(String.init)
        if keys.contains(key) { keys.removeAll { $0 == key } } else { keys.append(key) }
        return keys.joined(separator: "\n")
    }

    /// The rows on show for a Mac, top to bottom, leaving out folded groups.
    static func shown(_ grouped: GroupedProjects, host: String,
                      stored: String = UserDefaults.standard.string(forKey: key) ?? "") -> [CompanionProject] {
        grouped.sections.filter { !isFolded($0.group.id.uuidString, in: stored) }.flatMap(\.projects)
            + (isFolded(ungroupedKey(host: host), in: stored) ? [] : grouped.ungrouped)
    }
}

/// One of another Mac's custom groups, or its Ungrouped, with a count,
/// folding the rows under it away. A dot shows when a folded project is
/// busy or waiting. Like this Mac's group headers, without the editing.
private struct RemoteGroupHeader: View {
    let title: String
    let count: Int
    let collapsed: Bool
    /// The busiest of the group's projects, for the dot while folded.
    let busiest: TabActivity?
    var addsProject = false
    var isLoading = false
    let add: () -> Void
    let addHelp: String
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(benchSymbol: "chevron.down")
                        .font(.ui(size: 8, weight: .bold))
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                        .frame(width: 10)
                    Text(title)
                        .font(.ui(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Text("\(count)")
                        .font(.ui(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .rolls(with: count)
                    Spacer(minLength: 4)
                    if collapsed, let busiest {
                        ActivityIndicator(activity: busiest, size: 9)
                            .help("A project in \(title) is busy or waiting on you")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help(collapsed ? "Show \(title)" : "Hide \(title)")
            if isLoading {
                ProgressView().controlSize(.mini)
                    .frame(width: 20, height: 20)
            }
            if addsProject {
                Button(action: add) {
                    BenchIcon("plus")
                        .font(.ui(size: 11, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderlessIcon)
                .help(addHelp)
                .accessibilityLabel("Add Project")
            }
        }
        .foregroundStyle(.secondary)
        .frame(minHeight: 20)
        .padding(.leading, 4)
        .padding(.trailing, 2)
        .padding(.top, 4)
        .padding(.bottom, 1)
    }
}

/// A project from another Mac in this Mac's Active section, with its
/// agents' worktrees under it. While that Mac is away, a stand-in row
/// keeps its place and says why.
struct PinnedRemoteRows: View {
    @Environment(AppStore.self) private var store
    @Environment(RemoteMacs.self) private var macs
    let entry: ActiveEntry
    let host: String
    /// The ⌘1 to ⌘9 hints, while Command is held.
    var shortcuts: [SidebarShortcuts.Target: Int] = [:]
    /// Smaller rows, to match this Mac's projects in the same section.
    var compact = false

    private var client: CompanionClient? { macs.client(for: host) }
    private var project: CompanionProject? { client?.snapshot?.projects.first { $0.id == entry.projectID } }

    var body: some View {
        Group {
            if let project, let client, let snapshot = client.snapshot {
                RemoteProjectRow(host: host, project: project, icon: client.icons[project.id], indented: false,
                                 pinned: true, shortcut: shortcuts[.remote(host: host, projectID: project.id)], compact: compact)
                ForEach(store.remoteWorktrees(of: project.id, host: host, in: snapshot).listed) { worktree in
                    RemoteProjectRow(host: host, project: worktree, icon: client.icons[project.id], indented: true, pinned: true,
                                     shortcut: shortcuts[.remote(host: host, projectID: worktree.id)], compact: compact)
                        .padding(.leading, compact ? 14 : 18)
                }
            } else {
                away
            }
        }
        .onChange(of: project?.name) { _, name in
            if let name { store.rememberName(name, host: host, projectID: entry.projectID) }
        }
    }

    /// Shown until the Mac answers, or if the project left Bench there.
    private var away: some View {
        HStack(spacing: compact ? 8 : 10) {
            Image(benchSymbol: "cloud")
                .font(.ui(size: compact ? 10 : 13))
                .foregroundStyle(.secondary)
                .frame(width: compact ? 18 : 28, height: compact ? 18 : 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: compact ? 5 : 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name ?? "Project")
                    .font(.ui(size: compact ? 12 : 13, weight: compact ? .regular : .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(reason)
                    .font(.ui(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, compact ? 4 : 6)
        .contentShape(Rectangle())
        .help(reason)
        .contextMenu {
            Button("Reconnect") { macs.reconnect(host: host) }
            if store.grouping == .custom {
                GroupMenu(entry: entry)
                Button("Remove from This Mac's List") { store.removeFromActive(host: host, projectID: entry.projectID) }
            } else {
                Button("Remove from Active") { store.removeFromActive(host: host, projectID: entry.projectID) }
            }
        }
    }

    private var reason: String {
        guard client?.snapshot != nil, client?.status == .connected else {
            return client?.status == .connecting ? "Connecting to \(macs.name(for: host))…" : "\(macs.name(for: host)) isn't connected"
        }
        return "No longer in Workbench on \(macs.name(for: host))"
    }
}

/// Reorders another Mac's projects live as a dragged row passes over the
/// others, and tells that Mac each new order.
private struct RemoteReorderDelegate: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?
    let order: () -> [UUID]
    let move: ([UUID]) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) {
        var ids = order()
        guard let dragging, dragging != target,
              let from = ids.firstIndex(of: dragging),
              let to = ids.firstIndex(of: target) else { return }
        ids.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        move(ids)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

#if DEBUG
/// For screenshots: BENCH_OPEN_REMOTE=<project name> opens that project on
/// the first Mac that has it; BENCH_OPEN_REMOTE_TAB=shell, =diff, =claude or
/// =automations opens a shell there, its first changed file, a new Claude
/// tab, or that Mac's Automations page;
/// BENCH_REMOTE_SAY=<text> then sends that to the project's first session
/// once it can take a message. BENCH_SHOW_ADD_MAC=1 opens the pairing sheet.
struct RemoteScreenshotHooks: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(AppStore.self) private var store

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: snapshotIDs, initial: true) { _, _ in openForScreenshot() }
    }

    private var snapshotIDs: [UUID] {
        macs.macs.flatMap { macs.client(for: $0.host)?.snapshot?.projects.map(\.id) ?? [] }
    }

    private func openForScreenshot() {
        guard store.selectedRemote == nil, let name = ProcessInfo.processInfo.environment["BENCH_OPEN_REMOTE"] else { return }
        for mac in macs.macs {
            guard let client = macs.client(for: mac.host),
                  let project = client.snapshot?.projects.first(where: { $0.name == name }) else { continue }
            store.selectedRemote = RemoteSelection(host: mac.host, projectID: project.id)
            store.sidebarHost = mac.host
            switch ProcessInfo.processInfo.environment["BENCH_OPEN_REMOTE_TAB"] {
            case "shell":
                _ = macs.shell(host: mac.host, project: project)
            case "automations":
                store.showsAutomations = true
            case "claude":
                client.newClaudeTab(projectID: project.id, prompt: nil)
            case "terminal":
                Task {
                    for _ in 0..<120 {
                        if let session = client.snapshot?.projects.first(where: { $0.id == project.id })?.sessions.first {
                            macs.setShowsTerminal(true, sessionID: session.id)
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
            case "diff":
                client.watchChanges(projectID: project.id)
                Task {
                    for _ in 0..<40 {
                        try? await Task.sleep(for: .milliseconds(250))
                        if let changes = client.changes[project.id],
                           let change = (changes.unstaged + changes.staged + changes.againstBase).first {
                            macs.openDiff(host: mac.host, projectID: project.id, change: change)
                            return
                        }
                    }
                }
            default: break
            }
            if let text = ProcessInfo.processInfo.environment["BENCH_REMOTE_SAY"] {
                Task {
                    for _ in 0..<120 {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard let session = client.snapshot?.projects.first(where: { $0.id == project.id })?.sessions.first else { continue }
                        macs.openTabs[RemoteMacs.key(host: mac.host, projectID: project.id)] = .session(session.id)
                        guard session.canReply, session.activity != .working else { continue }
                        client.reply(sessionID: session.id, text: text)
                        return
                    }
                }
            }
            return
        }
    }
}
#endif

/// A project on another Mac, drawn like a local one.
struct RemoteProjectRow: View {
    @Environment(AppStore.self) private var store
    @Environment(RemoteMacs.self) private var macs
    let host: String
    let project: CompanionProject
    let icon: Data?
    let indented: Bool
    /// True in this Mac's Active section, where a cloud marks it as remote.
    var pinned = false
    var shortcut: Int?
    /// Recent and Inactive: a smaller icon, a lighter name, no status line.
    var compact = false
    @State private var isHovering = false
    @State private var isPressed = false
    /// What a request sent from here (Clean Up, Discard, a new icon) was,
    /// while it waits on that Mac, so this row shows the problem if it fails.
    @State private var pendingFailure: String?

    private var isSelected: Bool {
        !store.showsPage && store.selectedRemote == RemoteSelection(host: host, projectID: project.id)
    }

    var body: some View {
        let client = macs.client(for: host)
        SidebarRowBody(model: model(client: client), isSelected: isSelected, compact: compact, actions: actions(client: client))
            .modifier(SidebarRowChrome(activity: project.activity.tabActivity, isSelected: isSelected,
                                       isHovering: isHovering, isPressed: isPressed, isCard: !compact))
            .onTapGesture { store.selectedRemote = RemoteSelection(host: host, projectID: project.id) }
            .onPressing { isPressed = $0 }
            .onHover { isHovering = $0 }
            // The same button and selected traits as this Mac's rows.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(project.name) on \(macs.name(for: host))")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { store.selectedRemote = RemoteSelection(host: host, projectID: project.id) }
            .contextMenu { menu }
            .onChange(of: macs.client(for: host)?.lastProblem) { _, problem in
            guard let failure = pendingFailure, let problem else { return }
            pendingFailure = nil
            let alert = BenchAlert()
            alert.messageText = failure
            alert.informativeText = problem
            alert.runModal()
        }
    }

    // MARK: Right-click menu

    /// The same commands as a local project's menu, run on that Mac, plus
    /// keeping an eye on it from this Mac's own list. Show in Finder is
    /// left out: it would open a window on a Mac you're not in front of.
    @ViewBuilder
    private var menu: some View {
        if let client = macs.client(for: host) {
            if indented {
                worktreeMenu(client)
            } else {
                projectMenu(client)
            }
        }
    }

    @ViewBuilder
    private func projectMenu(_ client: CompanionClient) -> some View {
        let place = macs.name(for: host)
        // Shown in this Mac's own list, the Mac's name says which list
        // each command changes.
        let there = pinned ? " on \(place)" : ""
        localListItems
        Divider()
        if client.canPlaceProjects, let isActive = project.isActive {
            if project.isPinned == true {
                Button("Unpin" + there) { client.pinProject(project.id, pinned: false) }
            } else {
                Button("Pin to Top" + there) { client.pinProject(project.id, pinned: true) }
            }
            if isActive {
                Button("Move to Inactive" + there) { client.setProjectActive(project.id, active: false) }
            } else {
                Button("Make Active" + there) { client.setProjectActive(project.id, active: true) }
            }
        }
        if client.snapshot?.worktrees(of: project.id).isEmpty == false { WorktreeFoldMenuItem(projectID: project.id) }
        phoneToggle(client)
        Divider()
        Button("New Agent Tab") { client.newClaudeTab(projectID: project.id, prompt: nil) }
        Button("Open Shell on \(place)") { openShell() }
        // A server can't start one yet.
        if !client.isHeadless { Button("New Agent on a Branch…") { newAgent() } }
        accountMenu(client)
        if client.canEditProjects {
            Divider()
            Button("Rename…") {
                GroupNamePrompt.ask(title: "Rename \(project.name)", confirm: "Rename", initial: project.name,
                                    placeholder: "Project name") { client.renameProject(project.id, to: $0) }
            }
            if project.hasCustomName == true {
                Button("Use Folder Name") { client.renameProject(project.id, to: "") }
            }
            Button("Ask an Agent to Set Icon") {
                store.selectedRemote = RemoteSelection(host: host, projectID: project.id)
                client.newClaudeTab(projectID: project.id, prompt: ProjectIcons.claudePrompt)
            }
            Button("Choose Icon…") { chooseIcon(client) }
            if project.hasCustomIcon == true {
                Button("Reset Icon") { client.setProjectIcon(project.id, image: nil, fileExtension: nil) }
            }
            if project.hasHiddenWorktrees == true {
                Divider()
                Button("Show Hidden Worktrees") { client.showHiddenWorktrees(of: project.id) }
            }
            Divider()
            Button("Remove from Workbench on \(place)…", role: .destructive) { confirmRemoveProject(client) }
        }
    }

    @ViewBuilder
    private func worktreeMenu(_ client: CompanionClient) -> some View {
        if let pr = project.pullRequest {
            Button("Open Pull Request #\(pr.number)") { NSWorkspace.shared.open(pr.url) }
        }
        Button("New Agent Tab") { client.newClaudeTab(projectID: project.id, prompt: nil) }
        Button("Open Shell on \(macs.name(for: host))") { openShell() }
        // A server can't start one yet.
        if !client.isHeadless { Button("New Agent on a Branch…") { newAgent() } }
        accountMenu(client)
        // Before the group that removes things, so Discard Agent is last.
        phoneToggle(client)
        if project.isExternalWorktree == true {
            if client.canEditProjects {
                Divider()
                Button("Remove from Sidebar", role: .destructive) { client.hideExternalWorktree(project.id) }
            }
        } else if client.canManageAgents {
            Divider()
            if let cleanup = project.cleanup {
                Button("Clean Up…") { confirmRemove(client, discard: false, cleanup: cleanup) }
            }
            Button("Discard Agent…", role: .destructive) { confirmRemove(client, discard: true, cleanup: project.cleanup) }
        }
    }

    /// Adding it to this Mac's own list, or taking it off, to keep an eye
    /// on it from here.
    @ViewBuilder
    private var localListItems: some View {
        if store.isActive(host: host, projectID: project.id), store.grouping == .custom {
            GroupMenu(entry: ActiveEntry(projectID: project.id, host: host, name: project.name))
            Button("Remove from This Mac's List") { store.removeFromActive(host: host, projectID: project.id) }
        } else if store.isActive(host: host, projectID: project.id) {
            Button("Remove from Active on This Mac") { store.removeFromActive(host: host, projectID: project.id) }
        } else if store.grouping == .custom {
            Button("Add to This Mac's List") { store.addToActive(host: host, projectID: project.id, name: project.name) }
        } else {
            Button("Add to Active on This Mac") { store.addToActive(host: host, projectID: project.id, name: project.name) }
        }
    }

    @ViewBuilder
    private func phoneToggle(_ client: CompanionClient) -> some View {
        if client.canEditProjects, let isOn = project.notifiesPhone {
            Divider()
            Toggle("Send Notifications to iPhone", isOn: Binding(
                get: { isOn },
                set: { client.setNotifiesPhone(project.id, isOn: $0) }))
        }
    }

    /// Which of that Mac's Claude accounts new tabs use, once it has more than one.
    @ViewBuilder
    private func accountMenu(_ client: CompanionClient) -> some View {
        if client.canEditProjects, let accounts = client.snapshot?.claudeAccounts, accounts.count > 1 {
            Menu("Claude Account") {
                ForEach(accounts) { account in
                    Toggle(isOn: Binding(get: { project.claudeAccountID == account.id },
                                         set: { if $0 { client.setClaudeAccount(account.id, for: project.id) } })) {
                        Text(account.email.map { "\(account.name) (\($0))" } ?? account.name)
                    }
                }
            }
        }
    }

    private func newAgent() {
        store.selectedRemote = RemoteSelection(host: host, projectID: project.id)
        store.pendingRemoteAction = .newAgent
    }

    private func openShell() {
        _ = macs.shell(host: host, project: project)
        store.selectedRemote = RemoteSelection(host: host, projectID: project.id)
    }

    /// Picks an image here and sends it to that Mac as the project's icon.
    private func chooseIcon(_ client: CompanionClient) {
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.message = "Choose an icon for \(project.name) on \(macs.name(for: host))"
            panel.prompt = "Use as Icon"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let ext = url.pathExtension.lowercased()
            guard ProjectIcons.extensions.contains(ext), let data = try? Data(contentsOf: url) else {
                let alert = BenchAlert()
                alert.messageText = "Workbench can't use that file as an icon"
                alert.informativeText = "Pick a PNG, JPEG, HEIC, WebP, TIFF, GIF, ICNS, SVG, or PDF."
                alert.runModal()
                return
            }
            guard data.count <= 8 << 20 else {
                let alert = BenchAlert()
                alert.messageText = "That image is too big"
                alert.informativeText = "Pick an image under 8 MB."
                alert.runModal()
                return
            }
            pendingFailure = "Couldn't change the icon for \(project.name)"
            client.setProjectIcon(project.id, image: data, fileExtension: ext)
        }
    }

    /// Asks first: the project and its tabs leave Workbench on that Mac,
    /// where nobody may be watching.
    private func confirmRemoveProject(_ client: CompanionClient) {
        DispatchQueue.main.async {
            let alert = BenchAlert()
            let place = macs.name(for: host)
            alert.messageText = "Remove \(project.name) from Workbench on \(place)?"
            alert.informativeText = "Its tabs on \(place) close. The folder stays where it is, and you can add it again later."
            alert.addButton(withTitle: "Remove").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if store.selectedRemote?.host == host,
               store.selectedRemote?.projectID == project.id
                || client.snapshot?.worktrees(of: project.id).contains(where: { $0.id == store.selectedRemote?.projectID }) == true {
                store.selectedRemote = client.snapshot?.topLevel.first { $0.id != project.id }
                    .map { RemoteSelection(host: host, projectID: $0.id) }
            }
            if pinned { store.removeFromActive(host: host, projectID: project.id) }
            client.removeProject(project.id)
        }
    }

    /// Asks with the same warnings as that Mac's own Clean Up and Discard,
    /// then sends the request.
    private func confirmRemove(_ client: CompanionClient, discard: Bool, cleanup: CompanionCleanup?) {
        let alert = BenchAlert()
        let name = project.branch ?? project.name
        let place = macs.name(for: host)
        let risk: String = switch cleanup {
        case .uncommitted?: " It has uncommitted changes, which will be lost."
        case .unpushed?: " It has commits that were never pushed. Its branch will be deleted, so they'll only be recoverable from git's reflog."
        case .unknown?: " Workbench couldn't check it for uncommitted changes or unpushed commits."
        case .ready?: ""
        case nil: " Any uncommitted changes will be lost."
        }
        if discard {
            alert.messageText = "Discard \(name) on \(place)?"
            alert.informativeText = "The agent's worktree folder is removed from \(place) and its local branch is deleted. Anything already pushed stays on GitHub." + risk
        } else {
            alert.messageText = "Clean up \(name) on \(place)?"
            alert.informativeText = "Its pull request is merged. The folder is removed from \(place) and its local branch is deleted." + risk
        }
        alert.alertStyle = discard || (cleanup != .ready && cleanup != nil) ? .critical : .warning
        alert.addButton(withTitle: discard ? "Discard" : "Clean Up").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        pendingFailure = "Couldn't remove \(project.branch ?? project.name)"
        client.removeAgent(projectID: project.id, discard: discard)
        if store.selectedRemote == RemoteSelection(host: host, projectID: project.id) {
            store.selectedRemote = project.parentID.map { RemoteSelection(host: host, projectID: $0) }
        }
    }

    /// What the row says, from the Mac's latest snapshot. Its activity is
    /// drawn like a local project's; the Mac name pill is what marks it
    /// as remote.
    private func model(client: CompanionClient?) -> SidebarRowModel {
        var model = SidebarRowModel(name: indented ? (project.branch ?? project.name) : project.name,
                                    isWorktree: indented, icon: .remote(project, icon), activity: project.activity.tabActivity)
        model.shortcut = shortcut
        if pinned && !indented { model.macName = macs.name(for: host) }
        if !indented, let snapshot = client?.snapshot, !snapshot.worktrees(of: project.id).isEmpty {
            let hidden = store.remoteWorktrees(of: project.id, host: host, in: snapshot).hidden
            model.fold = .init(isFolded: store.foldedProjects.contains(project.id), hiddenCount: hidden.count,
                               activity: .mostNotable(hidden.map(\.activity.tabActivity)))
        }
        if let active = project.activeSince {
            model.timer = ActiveTimerModel(since: active.since, action: active.action)
            model.task = project.sessions.first { $0.activity == project.activity }
                .map(\.title).flatMap { $0.isEmpty || $0 == "Claude" ? nil : $0 }
            model.checklist = project.checklist
            if let session = waitingSession, session.question != nil || session.isAllowOrDeny {
                model.waiting = WaitingPrompt(question: session.question, action: session.isAllowOrDeny ? session.action : nil,
                                              canAnswer: session.isAllowOrDeny && session.canReply && client != nil)
            }
        }
        if let finish = project.lastFinish {
            model.finished = FinishedSummary(recap: finish.summary, at: finish.at,
                                             changes: client?.changes[project.id].map { $0.staged + $0.unstaged } ?? [])
            model.lastFinish = FinishedSummary(recap: finish.summary, at: finish.at)
        }
        model.status = status
        if !indented { model.branch = NotableBranch.pick(project.branch, base: project.defaultBranch) }
        return model
    }

    /// The session asking, while the project waits on you.
    private var waitingSession: CompanionSession? {
        project.activity == .waiting ? project.sessions.first { $0.activity == .waiting } : nil
    }

    /// A quiet row's second line, picked the same way as a local row's.
    private var status: RowStatus? {
        RowStatus.pick(pr: project.pullRequest.map(PullRequestInfo.init), deploy: project.deploy.map(DeployInfo.init),
                       isWorktree: indented)
    }

    private func actions(client: CompanionClient?) -> SidebarRowActions {
        SidebarRowActions(allow: { answer(allow: true, client: client) },
                          deny: { answer(allow: false, client: client) },
                          toggleFold: { store.setFolded(project.id, !store.foldedProjects.contains(project.id)) })
    }

    /// Answers the allow-or-deny question on that Mac.
    private func answer(allow: Bool, client: CompanionClient?) {
        guard let client, let session = waitingSession else { return }
        client.answer(sessionID: session.id, allow: allow)
    }
}

nonisolated extension PullRequestInfo {
    /// A pull request as another Mac reported it, in this Mac's terms.
    init(_ pr: CompanionPullRequest) {
        let state: State = switch pr.state {
        case .open: .open
        case .draft: .draft
        case .merged: .merged
        case .closed: .closed
        }
        let checks: Checks = switch pr.checks {
        case .none: .none
        case .pending: .pending
        case .passing: .passing
        case .failing: .failing
        }
        self.init(number: pr.number, title: pr.title, url: pr.url, state: state, checks: checks,
                  passedCount: pr.passedCount, totalCount: pr.totalCount, failingNames: pr.failingNames)
    }
}

nonisolated extension DeployInfo {
    /// A deploy as another Mac reported it, in this Mac's terms: the one
    /// place it names is where it went, or where it failed.
    init(_ deploy: CompanionDeploy) {
        let state: State = switch deploy.state {
        case .deploying: .deploying
        case .succeeded: .succeeded
        case .failed: .failed
        }
        let places = deploy.place.map { [$0] } ?? []
        self.init(state: state, prNumber: deploy.prNumber, prTitle: "", environments: places,
                  failing: deploy.state == .failed ? places : [], url: deploy.url)
    }
}

extension CompanionProject {
    /// The latest finished turn, seen or not: its recap and when.
    var lastFinish: (summary: String, at: Date)? {
        sessions.compactMap { session -> (summary: String, at: Date)? in
            guard let summary = session.summary, let at = session.stoppedAt,
                  at >= (session.promptAt ?? .distantPast) else { return nil }
            return (summary, at)
        }
        .max { $0.at < $1.at }
    }
}

/// The name of the Mac a project is on, with a cloud, in a small blue pill.
struct MacNamePill: View {
    let name: String

    var body: some View {
        HStack(spacing: 3) {
            Image(benchSymbol: "cloud.fill").font(.ui(size: 8.5))
            Text(name).lineLimit(1).truncationMode(.tail)
        }
        .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
        .foregroundStyle(ActiveTimer.ink(for: .remoteWorking))
        .padding(.leading, 5)
        .padding(.trailing, 7)
        .padding(.vertical, 1.5)
        .background(ActivityBackground.remote.opacity(0.16), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("On \(name)")
        .help("On \(name)")
    }
}

#if DEBUG
/// Rows and chat bars for projects on another Mac, drawn to
/// PNGs in light and dark from a saved snapshot, for checking them.
/// BENCH_RENDER_REMOTE=<folder> BENCH_RENDER_REMOTE_SNAPSHOT=<file>.
enum RemoteRowsPreview {
    static func render(to folder: URL, snapshotFile: URL) {
        _ = NSApplication.shared
        guard let data = try? Data(contentsOf: snapshotFile),
              let snapshot = try? CompanionCoding.decoder.decode(ProjectsSnapshot.self, from: data) else {
            print("Couldn't read the snapshot"); return
        }
        let store = AppStore()
        let macs = RemoteMacs()
        for layout in [SidebarLayout.standard, .compact] {
            // Its own settings, so the real app's layout is left alone.
            let defaults = UserDefaults(suiteName: "RemoteRowsPreview-\(layout.rawValue)")!
            defaults.set(layout.rawValue, forKey: SidebarLayout.key)
            draw(VStack(spacing: 2) {
                ForEach(snapshot.projects) { project in
                    RemoteProjectRow(host: "studio.example", project: project, icon: nil, indented: false)
                }
            }
            .padding(8).frame(width: 280)
            .environment(store).environment(macs).defaultAppStorage(defaults), name: "rows-\(layout.rawValue)", folder: folder)
        }
        if let session = snapshot.projects.first?.sessions.first {
            let bars = VStack(spacing: 10) {
                if let items = session.checklist {
                    ChatChecklistBar(items: items, session: session, agents: session.pinnedAgents)
                }
                if let agents = session.agents {
                    ChatAgentsBar(agents: agents)
                }
            }
            .padding(16).frame(width: 520)
            .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
            draw(bars, name: "chat-bars", folder: folder)
        }
    }

    private static func draw(_ view: some View, name: String, folder: URL) {
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
        }
    }
}
#endif
