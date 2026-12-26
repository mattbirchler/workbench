import BenchKit
import SwiftUI
import WebKit

extension CompanionShortcut {
    /// Whether it's likely to start a server worth previewing: the dev
    /// server button, or a command that sounds like one.
    var looksLikeServer: Bool {
        if id == "dev" { return true }
        let words = command.lowercased()
        return ["dev", "serve", "start", "preview", "watch", "http.server", "vite", "next"].contains { words.contains($0) }
    }
}

extension CompanionClient {
    /// Starts a shortcut's server for a preview. A shortcut whose tab is
    /// still open after its server stopped counts as running on the Mac,
    /// which won't start it twice, so that tab is closed first.
    func startServer(projectID: UUID, shortcut: CompanionShortcut) {
        guard shortcut.isRunning else {
            runShortcut(projectID: projectID, shortcutID: shortcut.id)
            return
        }
        stopShortcut(projectID: projectID, shortcutID: shortcut.id)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            runShortcut(projectID: projectID, shortcutID: shortcut.id)
        }
    }
}

/// A dev server on the Mac, opened on this phone.
struct PreviewRoute: Hashable {
    var projectID: UUID
    /// The Mac's port. Nil while waiting for `shortcutID`'s server to start.
    var port: Int?
    /// A shortcut that was just run, whose first port is the one to open.
    var shortcutID: String?
    /// Where to start on the server, like "/settings". Empty is the top.
    var path = ""
    /// Where it was opened from, for analytics: menu, project, details,
    /// link or run.
    var from = "menu"

    init(projectID: UUID, port: Int?, shortcutID: String? = nil, path: String = "", from: String = "menu") {
        self.projectID = projectID
        self.port = port
        self.shortcutID = shortcutID
        self.path = path
        self.from = shortcutID != nil && port == nil ? "run" : from
    }

    /// A link to a server on the Mac, like http://localhost:5173/about in
    /// the chat: the agent there means the Mac's localhost.
    init?(link url: URL, projectID: UUID) {
        guard let link = PreviewLink(url) else { return nil }
        self.init(projectID: projectID, port: link.port, path: link.path, from: "link")
    }

}

/// A browser for one of the Mac's dev servers, like the Mac's preview tab:
/// back, forward, reload, and where you are. The page comes through
/// `PreviewProxy`, so it loads at the same `localhost` address it has on
/// the Mac.
struct PreviewScreen: View {
    @Environment(CompanionClient.self) private var client
    @Environment(PreviewProxy.self) private var proxy
    @Environment(\.scenePhase) private var scenePhase
    let route: PreviewRoute

    @State private var page = WebPage(configuration: PreviewScreen.configuration)
    /// The Mac's port: the route's, or the shortcut's once it's listening.
    @State private var port: Int?
    /// The address the page was first loaded at, once the proxy is ready.
    @State private var home: URL?
    @State private var problem: String?
    /// The shortcut that runs this server, when one does, to run it again.
    @State private var shortcutID: String?
    /// The server was seen running in the project's tabs since it loaded.
    @State private var wasRunning = false
    @State private var isGoingToPath = false
    @State private var typedPath = ""
    @State private var gaveUpWaiting = false
    /// Waiting for a server that was restarted: its old port doesn't count
    /// until it has been seen gone.
    @State private var waitsForRestart = false

    private var project: CompanionProject? { client.snapshot?.projects.first { $0.id == route.projectID } }
    private var shortcut: CompanionShortcut? {
        guard let id = shortcutID ?? route.shortcutID else { return nil }
        return project?.shortcuts?.first { $0.id == id }
    }
    /// Whether the server is listening on the Mac, as far as the phone
    /// knows. True when the Mac doesn't say.
    private var isRunning: Bool {
        guard let port, let servers = project?.servers else { return true }
        return servers.contains { $0.port == port }
    }
    private var portText: String { port.map { "localhost:\(String($0))" } ?? "localhost" }

    var body: some View {
        Group {
            if client.previewNeedsDirectPath {
                EmptyStateScaffold(title: "Preview needs a direct connection",
                                   message: "Previews work over your home network or Tailscale. Right now Workbench reaches your Mac through the relay.",
                                   symbol: "safari")
            } else if let problem {
                EmptyStateScaffold(title: "Can't open \(portText)", message: problem, symbol: "safari")
            } else if port == nil {
                if gaveUpWaiting {
                    EmptyStateScaffold(title: "\(shortcut?.name ?? "The server") didn't start a server",
                                       message: "It's running on your Mac but isn't listening on a port yet. Check its tab there.",
                                       symbol: "safari")
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Starting \(shortcut?.name ?? "the server")…")
                            .font(.subheadline)
                            .foregroundStyle(PhoneTheme.inkMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if home == nil {
                LoadingState()
            } else {
                WebView(page)
                    .webViewBackForwardNavigationGestures(.enabled)
                    .webViewMagnificationGestures(.enabled)
                    // Kept between the bars rather than under them, so the
                    // bars' controls sit on the app's colors, not the page's.
                    .clipped()
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if wasRunning, !isRunning { stoppedBar }
                    }
            }
        }
        .background(PhoneTheme.canvas)
        // The page's title over where it is, like a browser's address bar.
        .navigationTitle(page.title.isEmpty ? portText : page.title)
        .navigationSubtitle(addressText)
        .navigationBarTitleDisplayMode(.inline)
        // Solid bars in the app's colors: a page is usually light, and the
        // title is drawn for the app's theme, which may be dark.
        .toolbarBackground(PhoneTheme.canvas, for: .navigationBar, .bottomBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar, .bottomBar)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) { controls }
        }
        .alert("Go to Path", isPresented: $isGoingToPath) {
            TextField("/settings", text: $typedPath)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Go") { go(to: typedPath) }
        } message: {
            Text("A page on \(portText).")
        }
        .onAppear {
            if port == nil { port = route.port }
            if shortcutID == nil {
                shortcutID = route.shortcutID
                waitsForRestart = route.port == nil && shortcut?.isRunning == true
            }
        }
        // Waits for a shortcut that was just run to start listening.
        .onChange(of: shortcut?.ports, initial: true) { _, ports in
            guard port == nil else { return }
            if waitsForRestart {
                if ports?.isEmpty != false { waitsForRestart = false }
                return
            }
            if let first = ports?.first { port = first }
        }
        .task(id: route.shortcutID) {
            guard route.port == nil else { return }
            try? await Task.sleep(for: .seconds(60))
            if port == nil { gaveUpWaiting = true }
        }
        // Keyed on the port too: a shortcut's port arrives after the screen
        // opens, while `isRunning` (true without a port) doesn't change.
        .onChange(of: RunningKey(port: port, running: isRunning), initial: true) { _, key in
            guard key.running, port != nil else { return }
            if wasRunning == false, home != nil {
                // Back after stopping: the page is stale.
                _ = page.reload()
            }
            wasRunning = true
            // Remember which shortcut runs it, so Run Again works after
            // its ports are gone.
            if shortcutID == nil, let port {
                shortcutID = project?.shortcuts?.first { $0.ports.contains(port) }?.id
            }
        }
        .task(id: "\(client.canPreview) \(port ?? 0)") { await start() }
        // The connection dropped and came back, or the app was away: the
        // streams were lost, and iOS may have taken the listener too.
        .onChange(of: client.status) { old, new in
            if new == .connected, old != .connected { Task { await resume() } }
        }
        .onChange(of: scenePhase) { old, new in
            if new == .active, old == .background { Task { await resume() } }
        }
    }

    private struct RunningKey: Equatable { var port: Int?; var running: Bool }

    /// Pages that ask for viewport-fit=cover are laid out under the bars
    /// and expected to stay clear of them with env(safe-area-inset-*),
    /// which most don't do for bars like these: headers and edges ended up
    /// under the bars, out of reach of scrolling. The bars here are solid,
    /// so the page is shown as if it hadn't asked, between them.
    static var configuration: WebPage.Configuration {
        var configuration = WebPage.Configuration()
        let script = """
        (() => {
          const fix = () => document.querySelectorAll('meta[name="viewport"]').forEach(meta => {
            const content = meta.getAttribute('content') || '';
            const fixed = content.replace(/,?\\s*viewport-fit\\s*=\\s*cover/gi, '');
            if (fixed !== content) meta.setAttribute('content', fixed);
          });
          fix();
          new MutationObserver(fix).observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ['content'] });
        })();
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        return configuration
    }

    /// Shown when the server stops while you're looking at it.
    private var stoppedBar: some View {
        HStack(spacing: 12) {
            Text("The server on \(portText) stopped.")
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let shortcut, client.canRunShortcuts {
                Button("Run Again") {
                    wasRunning = false
                    client.startServer(projectID: route.projectID, shortcut: shortcut)
                }
                .buttonStyle(.borderedProminent)
                .tint(PhoneTheme.accent)
                .foregroundStyle(PhoneTheme.onAccent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(PhoneTheme.surface)
    }

    /// The page's address as the Mac knows it: localhost and the Mac's
    /// port, whatever local port it came through.
    private var addressText: String {
        guard let port, let url = page.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return portText
        }
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath)
            + (parts.percentEncodedQuery.map { "?\($0)" } ?? "")
        return "localhost:\(String(port))\(path == "/" ? "" : path)"
    }

    @ViewBuilder
    private var controls: some View {
        Button("Back", systemImage: "chevron.backward") {
            if let item = page.backForwardList.backList.last { _ = page.load(item) }
        }
        .disabled(page.backForwardList.backList.last == nil)
        Button("Forward", systemImage: "chevron.forward") {
            if let item = page.backForwardList.forwardList.first { _ = page.load(item) }
        }
        .disabled(page.backForwardList.forwardList.first == nil)
        Spacer()
        if page.isLoading {
            Button("Stop", systemImage: "xmark") { page.stopLoading() }
        } else {
            Button("Reload", systemImage: "arrow.clockwise") { _ = page.reload() }
                .disabled(home == nil)
        }
        Spacer()
        Menu("More", systemImage: "ellipsis") {
            Button("Go to Path…", systemImage: "arrow.turn.down.right") {
                typedPath = page.url.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "" } ?? ""
                isGoingToPath = true
            }
            Button("Copy Address", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = "http://\(addressText)"
            }
            Button("Home", systemImage: "house") {
                if let home { _ = page.load(URLRequest(url: home)) }
            }
        }
        .disabled(home == nil)
    }

    private func start() async {
        guard client.canPreview, home == nil, let port else { return }
        do {
            let url = try await proxy.address(for: port)
            home = url
            problem = nil
            _ = page.load(URLRequest(url: address(route.path, on: url)))
            Analytics.capture(.previewOpened, ["from": route.from, "path": client.path == .tailscale ? "tailscale" : "local"])
        } catch {
            problem = "Workbench couldn't listen for the page on this \(Device.name): \(error.localizedDescription)"
        }
    }

    /// After the connection or the app comes back: makes sure the listener
    /// is still there (on a new port if it had to move), then loads the
    /// page again.
    private func resume() async {
        guard client.canPreview, let port, let home else { return }
        guard let url = try? await proxy.address(for: port) else { return }
        if url == home {
            _ = page.reload()
        } else {
            self.home = url
            let path = page.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedPath } ?? ""
            _ = page.load(URLRequest(url: address(path, on: url)))
        }
    }

    private func go(to path: String) {
        guard let home else { return }
        _ = page.load(URLRequest(url: address(path, on: home)))
    }

    /// A path on the local address.
    private func address(_ path: String, on base: URL) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != "/" else { return base }
        let full = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        return URL(string: full, relativeTo: base)?.absoluteURL ?? base
    }
}
