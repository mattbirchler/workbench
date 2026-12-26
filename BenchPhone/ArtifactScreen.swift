import BenchKit
import SwiftUI
import WebKit

/// One of a project's artifact tabs, as a place on the phone's stack.
struct ArtifactTabRoute: Hashable {
    var projectID: UUID
    var tabID: UUID
}

/// A page from the Artifacts list, whether or not it's open in a tab.
struct ArtifactRoute: Hashable {
    var projectID: UUID
    var url: String
    var title: String
}

extension CompanionClient {
    /// The project's artifact tabs, when this Mac can also send the pages.
    func artifactTabs(in project: CompanionProject) -> [CompanionArtifactTab] {
        canOpenArtifactPages ? project.artifactTabs ?? [] : []
    }
}

/// An artifact opened from the list, on a screen of its own.
struct ArtifactScreen: View {
    @Environment(CompanionClient.self) private var client
    let route: ArtifactRoute

    private var tab: CompanionArtifactTab? {
        client.snapshot?.projects.first { $0.id == route.projectID }?.artifactTabs?.first { $0.url == route.url }
    }
    private var link: ArtifactLink? { client.artifacts[route.projectID]?.first { $0.url == route.url } }
    private var title: String { tab?.title ?? link?.title ?? route.title }

    var body: some View {
        ArtifactPageView(projectID: route.projectID, url: route.url, title: title,
                         revision: tab?.revision ?? link.map { "\($0.updated.timeIntervalSince1970)" } ?? "")
            .navigationTitle(title)
            .navigationSubtitle(link?.agentName.map { "by \($0)" } ?? "")
            .navigationBarTitleDisplayMode(.inline)
            // With no tab on the Mac to say when the page changes, the list does.
            .task(id: tab == nil && client.status == .connected) {
                while !Task.isCancelled, tab == nil, client.status == .connected {
                    client.loadArtifacts(projectID: route.projectID)
                    try? await Task.sleep(for: .seconds(5))
                }
            }
    }
}

/// A page an agent made on the Mac, shown here. It's one file with
/// everything in it, so the Mac sends the whole thing, over any
/// connection, and again each time the agent saves it.
struct ArtifactPageView: View {
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let projectID: UUID
    let url: String
    let title: String
    /// Changes when the file does.
    let revision: String

    @State private var page: WebPage?
    /// The first load is done. Until then the web view is blank, which is
    /// a white flash in dark mode.
    @State private var isReady = false

    private var content: ArtifactPage? { client.artifactPage(projectID: projectID, url: url) }

    /// The address the page believes it's at. A name that can't exist on
    /// the internet, one per project, so a page can keep things in
    /// localStorage and can't see another project's.
    private var base: URL {
        let name = URL(string: url)?.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "page"
        return URL(string: "https://\(projectID.uuidString.lowercased()).artifact.invalid/\(name)")!
    }

    var body: some View {
        ZStack {
            if let page, isReady {
                WebView(page)
                    .webViewMagnificationGestures(.enabled)
                    .webViewBackForwardNavigationGestures(.disabled)
                    // Down to the screen's edge, so the page's color doesn't
                    // stop short of it. It can still scroll clear.
                    .ignoresSafeArea(edges: .bottom)
            } else if let problem = content?.problem {
                EmptyStateScaffold(title: "Can't open \(title)", message: problem, symbol: "doc.richtext")
            } else {
                LoadingState()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PhoneTheme.canvas)
        .task(id: "\(revision) \(client.status == .connected)") {
            guard client.status == .connected, content?.html == nil || content?.revision != revision else { return }
            client.loadArtifactPage(projectID: projectID, url: url)
        }
        .task(id: content?.html) {
            if let html = content?.html { await show(html) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await recover() } }
        }
    }

    /// Loads the page, or its new version at the same spot, so watching a
    /// long one being written doesn't mean finding your place again.
    private func show(_ html: String) async {
        let page = page ?? makePage()
        let isFirst = self.page == nil
        self.page = page
        let place = isFirst ? nil : (try? await page.callJavaScript("return [window.scrollX, window.scrollY]")) as? [Double]
        do {
            for try await _ in page.load(html: html, baseURL: base) {}
        } catch {
            // A newer version cut this one short, or a script in it
            // failed to load: what's there is still worth showing.
        }
        if let place, place.count == 2, place != [0, 0] {
            _ = try? await page.callJavaScript("window.scrollTo(x, y)", arguments: ["x": place[0], "y": place[1]])
        }
        guard !Task.isCancelled else { return }
        isReady = true
        if isFirst { Analytics.capture(.artifactOpened, ["in": "phone"]) }
    }

    /// iOS can take a web page's memory back while the app is away, which
    /// leaves it blank. Only then is it loaded again, since that loses
    /// whatever you'd done in it.
    private func recover() async {
        guard isReady, let page, let html = content?.html else { return }
        let address = try? await page.callJavaScript("return location.href") as? String
        if address?.hasPrefix(base.absoluteString) != true { await show(html) }
    }

    private func makePage() -> WebPage {
        let links = ArtifactLinkDecider(base: base) { [projectID, navigator, client, openURL] url in
            if client.canPreview, let route = PreviewRoute(link: url, projectID: projectID) {
                navigator.push(route)
            } else {
                openURL(url)
            }
        }
        return WebPage(configuration: PreviewScreen.configuration, navigationDecider: links)
    }
}

/// Keeps an artifact's own page in place: a tapped link to anywhere else
/// opens outside it, since there's no way back in here.
private struct ArtifactLinkDecider: WebPage.NavigationDeciding {
    let base: URL
    let open: (URL) -> Void

    mutating func decidePolicy(for action: WebPage.NavigationAction,
                               preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        // Embedded frames go where they like.
        if let target = action.target, !target.isMainFrame { return .allow }
        if action.target != nil, url.host() == base.host(), url.path() == base.path() { return .allow }
        if action.navigationType == .linkActivated, url.host() != base.host(),
           ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            open(url)
        }
        return .cancel
    }
}
