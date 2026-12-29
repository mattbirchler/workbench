import BenchKit
import SwiftUI

@main
struct BenchPhoneApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var pairing: PairingStore
    @State private var client: CompanionClient
    @State private var navigator = Navigator()
    @State private var activities = ActivityManager()
    @State private var queue = QueueStore()
    /// Opens the Mac's dev servers here (see PreviewProxy).
    @State private var previews: PreviewProxy
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // First, so a crash anywhere in launch is reported next time.
        Analytics.start()
        let client = CompanionClient(deviceName: UIDevice.current.name,
                                     features: [CompanionFeature.alerts, CompanionFeature.automations, CompanionFeature.pages, CompanionFeature.turnTimes, CompanionFeature.results, CompanionFeature.interrupt, CompanionFeature.theme, CompanionFeature.queue, CompanionFeature.editQueue, CompanionFeature.agents, CompanionFeature.sendNow, CompanionFeature.placement, CompanionFeature.planUsage, CompanionFeature.artifacts, CompanionFeature.artifactPages, CompanionFeature.day, CompanionFeature.slashCommands, CompanionFeature.notificationPrefs, CompanionFeature.usage, CompanionFeature.imagePreviews, CompanionFeature.paging, CompanionFeature.sendTasks, CompanionFeature.linearTickets, CompanionFeature.agentLifecycle, CompanionFeature.shortcuts, CompanionFeature.branchControls, CompanionFeature.dashboard, CompanionFeature.codeReview, CompanionFeature.keepalive, CompanionFeature.commands, CompanionFeature.sideQuestions, CompanionFeature.relay, CompanionFeature.previews, CompanionFeature.fileParts])
        // The notification extension opens sealed notifications.
        client.opensSealedNotifications = true
        // Keeps each Mac's last project list, for when it's asleep.
        client.snapshotCache = .standard
        let pairing = PairingStore()
        _pairing = State(initialValue: pairing)
        Analytics.launched(["paired_macs": pairing.macs.count])
        client.onSend = { PhoneAnalytics.log($0) }
        // The Mac says where its room on the relay is, so a pairing made
        // before it turned the relay on doesn't need scanning again.
        client.onRelayChange = { host, relay in pairing.setRelay(relay, for: host) }
        client.willUpdateProjects = { WorktreeFlourishes.shared.note(from: $0, to: $1) }
        _client = State(initialValue: client)
        _previews = State(initialValue: PreviewProxy(client: client))
        AppDelegate.client = client
        // Here rather than when the first screen appears: a button on a
        // notification can start the app with no screen at all.
        AppDelegate.pairing = pairing
        #if DEBUG
        // The chat timing log to a file too, where a simulator's can be read.
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            ChatTiming.start(file: documents.appendingPathComponent("chat-timing.log"),
                             version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let path = ProcessInfo.processInfo.environment["BENCH_TRANSCRIPT_SAMPLE"] {
                    // Screenshots: render a transcript file straight from disk.
                    TranscriptPreview(path: path)
                } else if let mode = ProcessInfo.processInfo.environment["BENCH_CHECKLIST_SAMPLE"] {
                    // Screenshots: the checklist bar, folded or ("open") open.
                    ChecklistPreview(expanded: mode == "open")
                } else if let kind = ProcessInfo.processInfo.environment["BENCH_SURFACE_SAMPLE"] {
                    // Screenshots: the Lock Screen dashboard, drawn in the app.
                    SurfacePreview(kind: kind)
                } else if ProcessInfo.processInfo.environment["BENCH_MARKDOWN_SAMPLE"] != nil {
                    // Screenshots: render the Markdown sample on its own.
                    ScrollView { MarkdownText(text: MarkdownText.sample).padding(16) }.background(PhoneTheme.canvas)
                } else if pairing.info != nil || pairing.isDemo {
                    ProjectsView()
                } else {
                    PairView()
                }
                #else
                if pairing.info != nil || pairing.isDemo {
                    ProjectsView()
                } else {
                    PairView()
                }
                #endif
            }
            // Pairing took: the list is about to take the pair screen's place.
            .sensoryFeedback(.success, trigger: pairing.info != nil) { old, new in !old && new }
            .environment(pairing)
            .environment(client)
            .environment(navigator)
            .environment(activities)
            .environment(queue)
            .environment(previews)
            .tint(PhoneTheme.accent)
            .environment(\.companionPalette, PhoneTheme.palette)
            .preferredColorScheme(MacTheme.shared.colorScheme)
            .background(AppearanceSweep())
            #if DEBUG
            // BENCH_FLIP_THEME=<seconds> swaps the Mac's theme for one of
            // the other kind that long after launch.
            .task {
                guard let seconds = ProcessInfo.processInfo.environment["BENCH_FLIP_THEME"].flatMap(Double.init) else { return }
                try? await Task.sleep(for: .seconds(seconds))
                MacTheme.shared.flipForTesting()
            }
            #endif
            // The Mac's terminal colors, when it shares them. A Mac that
            // doesn't (older, or not matching a theme) puts the phone's own
            // colors back.
            .onChange(of: client.theme) { _, theme in
                if client.macFeatures.contains(CompanionFeature.theme) { MacTheme.shared.update(theme) }
            }
            .onChange(of: client.macFeatures) { _, features in
                if client.status == .connected, !features.contains(CompanionFeature.theme) { MacTheme.shared.update(nil) }
            }
            .onAppear {
                AppDelegate.navigator = navigator
                AppDelegate.pairing = pairing
                activities.client = client
                activities.start()
            }
            .onChange(of: client.status) { _, status in
                if status == .connected { activities.resendTokens() }
            }
            .onChange(of: client.path) { _, path in
                if let path { Analytics.connectionPath("\(path)") }
            }
            // Back where you left off, once the Mac's projects are in.
            .onChange(of: client.snapshot != nil && !client.isShowingSaved, initial: true) { _, live in
                guard live, let snapshot = client.snapshot,
                      ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"] == nil,
                      ProcessInfo.processInfo.environment["BENCH_OPEN_SCREEN"] == nil else { return }
                navigator.restore(in: snapshot)
            }
            .onChange(of: client.started?.sessionID) { _, _ in
                if let started = client.started {
                    navigator.open(projectID: started.projectID, sessionID: started.sessionID)
                    client.clearStarted()
                }
            }
            #if DEBUG
            // Turned in code, the safe area at the top doesn't update and the
            // status bar overlaps the bars, so screenshots go without it.
            .statusBarHidden(ProcessInfo.processInfo.environment["BENCH_LANDSCAPE"] != nil)
            .onAppear {
                // For screenshots: BENCH_LANDSCAPE=1 turns the app sideways,
                // since the simulator can't be rotated from the command line.
                // iPadOS only allows it in a build with UIRequiresFullScreen.
                guard ProcessInfo.processInfo.environment["BENCH_LANDSCAPE"] != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                    scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { print("BENCH_LANDSCAPE: \($0)") }
                }
            }
            .onChange(of: client.snapshot?.projects.count) { _, _ in
                #if DEBUG
                // For screenshots: BENCH_SEND_TASKS_SAMPLE opens Brain Dump with samples.
                if ProcessInfo.processInfo.environment["BENCH_SEND_TASKS_SAMPLE"] != nil { navigator.showsSendTasks = true }
                #endif
                // For screenshots: BENCH_OPEN_PROJECT=<name> opens that project's session.
                guard navigator.path.isEmpty, let name = ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"],
                      let project = client.snapshot?.projects.first(where: { $0.name == name }) else { return }
                navigator.open(projectID: project.id, sessionID: project.sessions.first?.id)
                // BENCH_OPEN_SCREEN=changes|diff|commit|agent|files|past goes one screen
                // further, files:<folder> opens that folder, file:<path>
                // opens that file, preview:<port> previews that port, and
                // runpreview:<shortcut> runs a shortcut and previews it.
                let screen = ProcessInfo.processInfo.environment["BENCH_OPEN_SCREEN"] ?? ""
                switch screen {
                case "changes", "diff", "commit": navigator.push(ChangesRoute(projectID: project.id))
                case "agent": navigator.push(NewAgentRoute(projectID: project.id))
                case "files": navigator.push(FilesRoute(projectID: project.id))
                case "past": navigator.push(PastSessionsRoute(projectID: project.id))
                case "details":
                    if let session = project.sessions.first { navigator.push(SessionDetailsRoute(projectID: project.id, sessionID: session.id)) }
                case _ where screen.hasPrefix("files:"):
                    navigator.push(FilesRoute(projectID: project.id, folder: String(screen.dropFirst(6))))
                case _ where screen.hasPrefix("file:"):
                    navigator.push(FileRoute(projectID: project.id, path: String(screen.dropFirst(5))))
                case _ where screen.hasPrefix("preview:"):
                    // preview:<port> or preview:<port>/<path>
                    let rest = screen.dropFirst(8)
                    let port = Int(rest.prefix { $0.isNumber })
                    let path = String(rest.drop { $0.isNumber })
                    if let port { navigator.push(PreviewRoute(projectID: project.id, port: port, path: path)) }
                case _ where screen.hasPrefix("runpreview:"):
                    // Runs that shortcut on the Mac, then previews its port.
                    let id = String(screen.dropFirst(11))
                    navigator.push(PreviewRoute(projectID: project.id, port: nil, shortcutID: id))
                    // Sent once connected: this can run off the saved snapshot.
                    Task {
                        while client.status != .connected { try? await Task.sleep(for: .milliseconds(200)) }
                        if let shortcut = client.snapshot?.projects.first(where: { $0.id == project.id })?.shortcuts?.first(where: { $0.id == id }) {
                            client.startServer(projectID: project.id, shortcut: shortcut)
                        }
                    }
                default: break
                }
            }
            .onChange(of: "\(client.changes.count) \(navigator.path.count)") { _, _ in
                // With BENCH_OPEN_SCREEN=diff, opens a changed file once the list loads
                // and Changes is open (the demo has its list before then),
                // preferring one with removed lines.
                // BENCH_OPEN_SCREEN=commit opens the first commit the same way.
                if ProcessInfo.processInfo.environment["BENCH_OPEN_SCREEN"] == "commit",
                   navigator.path.count == 2, let name = ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"],
                   let project = client.snapshot?.projects.first(where: { $0.name == name }),
                   let commit = client.changes[project.id]?.commits.first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        navigator.push(CommitRoute(projectID: project.id, hash: commit.hash, shortHash: commit.shortHash))
                    }
                    return
                }
                // BENCH_OPEN_SCREEN=inspector-diff opens a changed file as
                // the iPad's inspector does, in the middle pane.
                if ProcessInfo.processInfo.environment["BENCH_OPEN_SCREEN"] == "inspector-diff",
                   let name = ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"],
                   let project = client.snapshot?.projects.first(where: { $0.name == name }),
                   navigator.selected == project.id, navigator.detailPath.isEmpty,
                   let changes = client.changes[project.id],
                   let file = (changes.staged + changes.unstaged + changes.againstBase).first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { navigator.show(.diff(DiffRoute(projectID: project.id, change: file))) }
                    return
                }
                guard ProcessInfo.processInfo.environment["BENCH_OPEN_SCREEN"] == "diff",
                      navigator.path.count == 2, let name = ProcessInfo.processInfo.environment["BENCH_OPEN_PROJECT"],
                      let project = client.snapshot?.projects.first(where: { $0.name == name }),
                      let changes = client.changes[project.id],
                      case let files = changes.staged + changes.unstaged + changes.againstBase,
                      let file = files.first(where: { $0.deletions > 0 }) ?? files.first else { return }
                // A beat after Changes opens: the iPad's stack drops a second
                // screen pushed while the first is still sliding in.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    navigator.push(DiffRoute(projectID: project.id, change: file))
                }
            }
            #endif
            .onChange(of: navigator.pendingURL) { _, url in
                if let url {
                    UIApplication.shared.open(url)
                    navigator.pendingURL = nil
                }
            }
            .onChange(of: client.lastUpdate) { _, _ in WidgetFeed.update(from: client) }
            .onChange(of: pairing.info, initial: true) { _, info in
                if info == nil, !pairing.isDemo { WidgetFeed.clear() }
                queue.use(info)
                if let info { client.connect(info) } else if !pairing.isDemo { client.disconnect() }
            }
            .onChange(of: pairing.isDemo, initial: true) { _, demo in
                if demo {
                    navigator.reset()
                    client.startDemo()
                } else if let info = pairing.info {
                    client.connect(info)
                } else {
                    client.disconnect()
                }
            }
            .onChange(of: client.macName) { _, name in
                // So the switcher can call each Mac by its name.
                if let name, let host = client.host { pairing.remember(name: name, for: host) }
            }
            .onChange(of: scenePhase) { _, phase in
                // iOS drops the socket in the background anyway; reconnect
                // cleanly when we're back.
                switch phase {
                case .active:
                    if let info = pairing.info { client.connect(info) }
                    // Sends prompts that didn't go out, and checks on the rest.
                    Task { await queue.refresh() }
                case .background:
                    // Before the connection closes, so the widgets start
                    // from what you just saw.
                    WidgetFeed.update(from: client, force: true)
                    if !pairing.isDemo { client.disconnect() }
                default: break
                }
            }
        }
        .commands { PhoneCommands(client: client, navigator: navigator) }
    }
}
