import BenchKit
import SwiftUI

@main
struct NextApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var router = Router()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    init() {
        let environment = ProcessInfo.processInfo.environment
        let model = AppModel(demo: environment["BENCH_DEMO"] == "1")
        _model = State(initialValue: model)
        AppDelegate.model = model
        GlanceActions.answer = { macID, session, request, allow in
            guard let mac = model.mac(macID) else { return }
            mac.perform(.answer(sessionID: session, requestID: request, allow: allow), chat: session)
            await NotificationActions.deliver(mac)
            GlanceFeed.update(model, force: true)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(router)
                .environment(lock)
                .environment(\.companionPalette, model.appearance.palette)
                .tint(model.appearance.palette.accent)
                .preferredColorScheme(model.appearance.colorScheme)
                .onOpenURL { url in router.open(url: url) }
                .task {
                    AppDelegate.router = router
                    #if DEBUG
                    switch ProcessInfo.processInfo.environment["BENCH_TAB"] {
                    case "today", "overview": router.path = [.overview]
                    case "settings": router.path = [.settings]
                    case "search": router.path = [.search]
                    case "home": router.path = []
                    default: break
                    }
                    if let name = ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"] {
                        try? await Task.sleep(for: .milliseconds(800))
                        for mac in model.macs {
                            if let project = mac.snapshot.projects.first(where: { $0.name == name }) {
                                router.select(.project(mac: mac.id, id: project.id))
                            }
                        }
                    }
                    if let link = ProcessInfo.processInfo.environment["BENCH_OPEN_URL"].flatMap(URL.init(string:)) {
                        try? await Task.sleep(for: .milliseconds(800))
                        router.open(url: link)
                    }
                    if let pair = ProcessInfo.processInfo.environment["BENCH_PAIR_URL"].flatMap(URL.init(string:)), !model.isPaired {
                        _ = try? await model.pair(pair)
                    }
                    #endif
                }
        }
        .commands { AppCommands(model: model, router: router) }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active:
                model.becameActive()
                lock.becameActive()
                GlanceFeed.update(model, force: true)
            case .background:
                GlanceFeed.update(model, force: true)
                model.resignedActive()
                lock.wentToBackground()
            default:
                break
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock
    @Environment(\.companionPalette) private var palette

    var body: some View {
        ZStack {
            if model.isPaired {
                AppShell()
            } else {
                WelcomeView()
            }
            if lock.isCovered {
                LockCover()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: lock.isCovered)
        .animation(.default, value: model.isPaired)
        .onChange(of: GlanceFeed.signature(model), initial: true) { GlanceFeed.update(model) }
    }
}

/// The Mac's window, on a phone or a tablet. On an iPad the sidebar of
/// projects stays at the side with the open project beside it. On an
/// iPhone the sidebar is the first screen and a project opens on top.
struct AppShell: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var router = router
        Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    HomeView()
                        .environment(\.sidebarShowsSelection, true)
                        .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
                } detail: {
                    NavigationStack(path: detailPath) {
                        Group {
                            if let root = router.path.first {
                                RouteView(route: root).id(root)
                            } else {
                                OverviewView()
                            }
                        }
                        .routes()
                    }
                }
            } else {
                NavigationStack(path: $router.path) {
                    HomeView().routes()
                }
            }
        }
        .sheet(item: $router.brainDump) { BrainDumpSheet(request: $0) }
        .sheet(item: $router.newAgent) { request in
            if let mac = model.mac(request.mac) { NewAgentSheet(mac: mac, projectID: request.project) }
        }
        .sheet(item: $router.tickets) { request in
            if let mac = model.mac(request.mac) {
                NavigationStack { TicketsScreen(mac: mac) { router.tickets = nil } }
            }
        }
    }

    /// Beside the sidebar, the first screen is the column's own and the
    /// rest are pushed onto it.
    private var detailPath: Binding<[Route]> {
        Binding {
            Array(router.path.dropFirst())
        } set: { tail in
            router.path = Array(router.path.prefix(1)) + tail
        }
    }
}

/// The Mac's menu commands that make sense here, for a keyboard.
struct AppCommands: Commands {
    let model: AppModel
    let router: Router

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Claude Tab") {
                if let (mac, project) = current { mac.perform(.newClaudeTab(projectID: project, prompt: nil)) }
            }
            .keyboardShortcut("t", modifiers: .command)
            Button("New Agent on a Branch…") {
                if let (mac, project) = current {
                    let home = mac.project(project)?.parentID ?? project
                    router.newAgent = .init(mac: mac.id, project: home)
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Brain Dump") { router.brainDump = .init() }
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("Go") {
            Button("Overview") { router.select(.overview) }.keyboardShortcut("0", modifiers: .command)
            Button("Next Session That Needs You") { openNextWaiting() }.keyboardShortcut("j", modifiers: .command)
            Button("Search") { router.open(.search) }.keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Settings") { router.open(.settings) }.keyboardShortcut(",", modifiers: .command)
            Divider()
            ForEach(Array(projects.prefix(9).enumerated()), id: \.element.1.id) { index, entry in
                Button(entry.1.name) { router.select(.project(mac: entry.0.id, id: entry.1.id)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
    }

    /// The sidebar's projects, top to bottom, as the Mac numbers them.
    private var projects: [(MacState, CompanionProject)] {
        model.macs.flatMap { mac in mac.snapshot.topLevel.filter { $0.section != .inactive }.map { (mac, $0) } }
    }

    /// The project that's open, for the commands that act on it.
    private var current: (MacState, UUID)? {
        for route in router.path.reversed() {
            switch route {
            case .project(let macID, let id):
                if let mac = model.mac(macID) { return (mac, id) }
            case .session(let macID, let id):
                if let mac = model.mac(macID), let (_, project) = mac.session(id) { return (mac, project.id) }
            default:
                continue
            }
        }
        return nil
    }

    private func openNextWaiting() {
        let waiting = model.allSessions.filter { $0.session.activity == .waiting || $0.session.activity == .attention }
        guard !waiting.isEmpty else { return }
        var after = 0
        if case .session(_, let id) = router.path.first, let index = waiting.firstIndex(where: { $0.id == id }) { after = index + 1 }
        let next = waiting[after % waiting.count]
        router.select(.session(mac: next.mac, id: next.id))
    }
}

extension View {
    /// Every pushed screen.
    func routes() -> some View {
        navigationDestination(for: Route.self) { route in
            // A new identity per route, so one session's state never
            // carries over to the next.
            RouteView(route: route).id(route)
        }
    }
}

struct RouteView: View {
    let route: Route
    @Environment(AppModel.self) private var model

    var body: some View {
        switch route {
        case .project(let mac, let id): macView(mac) { ProjectScreen(mac: $0, projectID: id) }
        case .session(let mac, let id):
            macView(mac) { mac in
                if let (_, project) = mac.session(id) {
                    ProjectScreen(mac: mac, projectID: project.id, opening: id)
                } else {
                    EmptyMessage(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "This tab is closed",
                                 detail: "It was closed on the Mac. Its conversation is in Past Sessions.")
                }
            }
        case .changes(let mac, let project): macView(mac) { InspectorScreen(mac: $0, projectID: project, tab: .changes) }
        case .diff(let mac, let project, let change): macView(mac) { DiffScreen(mac: $0, projectID: project, change: change) }
        case .commit(let mac, let project, let hash): macView(mac) { CommitScreen(mac: $0, projectID: project, hash: hash) }
        case .files(let mac, let project): macView(mac) { InspectorScreen(mac: $0, projectID: project, tab: .files) }
        case .file(let mac, let project, let path): macView(mac) { FileScreen(mac: $0, projectID: project, path: path) }
        case .artifacts(let mac, let project): macView(mac) { InspectorScreen(mac: $0, projectID: project, tab: .artifacts) }
        case .pastSessions(let mac, let project): macView(mac) { PastSessionsScreen(mac: $0, projectID: project) }
        case .mac(let id): macView(id) { MacSettingsScreen(mac: $0) }
        case .overview: OverviewView()
        case .settings: SettingsView()
        case .search: SearchView()
        }
    }

    @ViewBuilder
    private func macView<Content: View>(_ id: String, @ViewBuilder content: (MacState) -> Content) -> some View {
        if let mac = model.mac(id) {
            content(mac)
        } else {
            EmptyMessage(symbol: "desktopcomputer.trianglebadge.exclamationmark", title: "That Mac isn't paired",
                         detail: "Pair it again in Settings to see this.")
        }
    }
}
