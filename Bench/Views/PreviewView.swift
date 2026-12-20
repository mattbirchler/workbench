import Observation
import SwiftUI
import BenchKit
import WebKit

/// Keeps one web page per browser tab, so switching tabs doesn't reload it
/// or lose its scroll position and history.
@Observable
final class PreviewPages {
    /// A request to put the cursor in a tab's address field. The count
    /// makes each one new, so asking twice works twice.
    struct AddressFocus: Equatable {
        var tab: UUID
        var count: Int
    }

    private var pages: [UUID: WebPage] = [:]
    private var zooms: [UUID: Double] = [:]
    /// For tabs on an HTML file on this Mac: the file as the page has it,
    /// so the tab can reload when the file changes, even while it was out
    /// of sight.
    @ObservationIgnored private var edits: [UUID: LocalPageEdits] = [:]
    @ObservationIgnored private var consoles: [UUID: PageConsole] = [:]
    /// Which agent is clicking and typing in each tab, for the tab's bar.
    let driving = PageDriving()
    /// Whether agents may click and type in each tab, and the question
    /// asked when that isn't settled.
    let permissions = PagePermissions()
    private(set) var addressFocus: AddressFocus?
    /// Opens a page a link asked for in a tab of its own, after the tab
    /// the link was in. Set at launch.
    @ObservationIgnored var openInNewTab: ((URL, UUID) -> Void)?

    func page(for tabID: UUID, url: URL?) -> WebPage {
        if let page = pages[tabID] { return page }
        // What the page logs and throws is kept, for `bench page console`.
        var configuration = WebPage.Configuration()
        let console = PageConsole()
        console.attach(to: &configuration)
        consoles[tabID] = console
        // Clicking or typing in the page yourself takes it back from an agent.
        PageInputWatcher { [weak self] in self?.driving.takeOver(tabID) }.attach(to: &configuration)
        let page = WebPage(configuration: configuration, navigationDecider: BrowserNavigation { [weak self] url in
            self?.openInNewTab?(url, tabID)
        })
        // Inspect Element in the page's menu: these are often dev servers.
        page.isInspectable = true
        if let url { page.load(URLRequest(url: url)) }
        pages[tabID] = page
        return page
    }

    /// Which view has each tab's page in it now (see `HeldWebView`).
    private var holders: [UUID: UUID] = [:]

    func holder(of tabID: UUID) -> UUID? { holders[tabID] }

    /// Takes a tab's page for a view, if no other view has it.
    func hold(_ tabID: UUID, for view: UUID) {
        if holders[tabID] == nil { holders[tabID] = view }
    }

    /// Lets a tab's page go, once the view that had it is gone.
    func letGo(_ tabID: UUID, from view: UUID) {
        if holders[tabID] == view { holders[tabID] = nil }
    }

    /// A tab's page, if the tab has been on screen to make one.
    func existing(_ tabID: UUID) -> WebPage? { pages[tabID] }

    /// What a tab's page has logged, once the tab has a page.
    func console(for tabID: UUID) -> PageConsole? { consoles[tabID] }

    /// The address a tab's page is on now, after any links followed.
    func currentURL(for tabID: UUID) -> URL? { pages[tabID]?.url }

    func focusAddress(of tabID: UUID) {
        addressFocus = AddressFocus(tab: tabID, count: (addressFocus?.count ?? 0) + 1)
    }

    func prune(keeping tabIDs: Set<UUID>) {
        for id in pages.keys where !tabIDs.contains(id) {
            pages[id]?.stopLoading()
            pages[id] = nil
            consoles[id] = nil
            driving.forget(id)
            permissions.forget(id)
            zooms[id] = nil
            holders[id] = nil
            edits[id] = nil
        }
    }

    // MARK: Local pages

    /// A tab started loading a page: when it's an HTML file on this Mac,
    /// the file as it is now is what the page will show.
    func noteLoading(_ tabID: UUID, url: URL?) {
        guard let file = LocalPageEdits.file(for: url) else {
            edits[tabID] = nil
            return
        }
        if edits[tabID]?.file == file {
            edits[tabID]?.load(FileStamp(file))
        } else {
            edits[tabID] = LocalPageEdits(file: file, loaded: FileStamp(file))
        }
    }

    /// One look at a tab's file. True when the page should reload now.
    func lookForEdits(_ tabID: UUID, file: URL) -> Bool {
        var tracked = edits[tabID].flatMap { $0.file == file ? $0 : nil } ?? LocalPageEdits(file: file, loaded: FileStamp(file))
        let reload = tracked.look(FileStamp(file))
        edits[tabID] = tracked
        return reload
    }

    // MARK: Zoom

    static let zoomSteps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    func zoom(of tabID: UUID) -> Double { zooms[tabID] ?? 1 }

    func canZoom(_ tabID: UUID, by steps: Int) -> Bool {
        let index = Self.zoomSteps.firstIndex(of: zoom(of: tabID)) ?? 5
        return Self.zoomSteps.indices.contains(index + steps)
    }

    /// One step bigger or smaller.
    func zoom(_ tabID: UUID, by steps: Int) {
        guard canZoom(tabID, by: steps) else { return }
        let index = Self.zoomSteps.firstIndex(of: zoom(of: tabID)) ?? 5
        zooms[tabID] = Self.zoomSteps[index + steps]
        applyZoom(tabID)
    }

    func resetZoom(_ tabID: UUID) {
        zooms[tabID] = nil
        applyZoom(tabID)
    }

    /// Sets the page's size. A new page starts at its own size, so this
    /// runs again each time the tab goes somewhere.
    func applyZoom(_ tabID: UUID) {
        guard let page = pages[tabID], page.url != nil else { return }
        let level = zoom(of: tabID)
        Task {
            _ = try? await page.callJavaScript("document.documentElement.style.zoom = level",
                                               arguments: ["level": level == 1 ? "" : String(level)])
        }
    }
}

extension WebPage {
    var canGoBack: Bool { !backForwardList.backList.isEmpty }
    var canGoForward: Bool { !backForwardList.forwardList.isEmpty }

    func goBack() {
        if let item = backForwardList.backList.last { load(item) }
    }

    func goForward() {
        if let item = backForwardList.forwardList.first { load(item) }
    }
}

/// Where a browser tab's links go: pages stay in the tab, a link that
/// asks for a new window gets a new tab, and anything that isn't a web
/// page (mail, another app's links) goes to the app that handles it.
private struct BrowserNavigation: WebPage.NavigationDeciding {
    private static let pageSchemes: Set<String> = ["http", "https", "file", "about", "blob", "data", "javascript"]
    let openInNewTab: (URL) -> Void

    mutating func decidePolicy(for action: WebPage.NavigationAction,
                               preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        if let scheme = url.scheme?.lowercased(), !Self.pageSchemes.contains(scheme) {
            NSWorkspace.shared.open(url)
            return .cancel
        }
        // No frame to load into: target="_blank", or a script's window.open.
        if action.target == nil {
            openInNewTab(url)
            return .cancel
        }
        return .allow
    }
}

/// A browser tab: one of Claude's published pages, a local dev server, or
/// any site you type in.
struct PreviewView: View {
    let page: WebPage
    /// Where the tab started, for the Home button. nil for a tab opened
    /// empty, which has nowhere to go back to.
    let home: URL?
    let tabID: UUID
    let projectID: UUID

    @Environment(AppStore.self) private var store
    @Environment(PreviewPages.self) private var previews
    /// The field's text: the short form at rest, the whole address while
    /// you're editing it.
    @State private var address = ""
    /// Where the tab was just sent, shown until the page gets there.
    @State private var destination: URL?
    /// The last page you asked for, if it didn't load, and why.
    @State private var failure: (url: URL, reason: String)?
    /// Counts the pages asked for, so a late failure of an earlier one
    /// isn't taken for the latest.
    @State private var loads = 0
    @State private var finding = false
    /// True while the address is a text field. At rest it's a label, so
    /// the field can't pick up the keys just by being the only one around.
    @State private var editingAddress = false
    @FocusState private var addressFocused: Bool

    private var currentURL: URL? { destination ?? failure?.url ?? page.url }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            DrivingBar(driving: previews.driving, tabID: tabID)
            content
                .overlay(alignment: .top) {
                    if let request = previews.permissions.asking[tabID] {
                        PagePermissionCard(request: request) { answer in
                            previews.permissions.answer(tabID, answer, project: store.rootID(of: projectID))
                        }
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
        }
        .animation(Theme.Motion.state, value: previews.permissions.asking[tabID])
        .animation(Theme.Motion.state, value: previews.driving.drivers[tabID]?.name)
        .animation(Theme.Motion.state, value: previews.driving.tookOver[tabID])
        .onAppear {
            address = shortAddress
            // An empty tab is waiting for an address.
            if currentURL == nil { editAddress() }
        }
        .onChange(of: previews.addressFocus) { _, request in
            if request?.tab == tabID { editAddress() }
        }
        .onChange(of: addressFocused) { _, focused in
            if !focused { stopEditing() }
        }
        .onChange(of: page.url) { _, url in
            if url != nil { destination = nil }
            if !editingAddress { address = shortAddress }
            noteWhereThePageIs()
            if previews.zoom(of: tabID) != 1 { previews.applyZoom(tabID) }
        }
        .onChange(of: page.title) { noteWhereThePageIs() }
        .onChange(of: page.isLoading) { _, loading in
            if loading { previews.noteLoading(tabID, url: page.url) }
            // Going anywhere else, by a link or Back, leaves a failure behind.
            if loading, destination == nil { failure = nil }
            if !loading, previews.zoom(of: tabID) != 1 { previews.applyZoom(tabID) }
        }
        // A page an agent is writing updates as the file changes.
        .task(id: LocalPageEdits.file(for: page.url)) {
            guard let file = LocalPageEdits.file(for: page.url) else { return }
            await followEdits(to: file)
        }
    }

    // MARK: Live reload

    /// How often an HTML file on this Mac is looked at while its tab is
    /// on screen. A change shows after two looks.
    static let editLookInterval: Duration = .milliseconds(250)

    /// Reloads the page each time its file changes and then holds still,
    /// for as long as the tab is on screen and on that file.
    private func followEdits(to file: URL) async {
        while !Task.isCancelled {
            await Attention.shared.untilOnScreen()
            if !page.isLoading, failure == nil, previews.lookForEdits(tabID, file: file) {
                await reloadKeepingPlace()
            }
            try? await Task.sleep(for: Self.editLookInterval)
        }
    }

    /// Reloads the page and scrolls back to where it was, so watching a
    /// long page being written doesn't mean finding your place again.
    private func reloadKeepingPlace() async {
        let place = (try? await page.callJavaScript("return [window.scrollX, window.scrollY]")) as? [Double]
        do {
            for try await _ in page.reload() {}
        } catch {
            return
        }
        guard let place, place.count == 2, place != [0, 0] else { return }
        _ = try? await page.callJavaScript("window.scrollTo(x, y)", arguments: ["x": place[0], "y": place[1]])
    }

    // MARK: Page

    @ViewBuilder private var content: some View {
        if let failure {
            message(symbol: "wifi.exclamationmark", title: "This page didn't open", detail: failure.reason) {
                Button("Try Again") { load(failure.url) }
            }
        } else if currentURL == nil {
            message(symbol: "globe", title: "Search or enter an address",
                    detail: "Type a site, a search, or just a port number for a server on this Mac.") { EmptyView() }
        } else {
            HeldWebView(page: page, tabID: tabID) {
                $0.webViewBackForwardNavigationGestures(.enabled)
                    .findNavigator(isPresented: $finding)
                    .replaceDisabled()
            }
        }
    }

    private func message(symbol: String, title: String, detail: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 8) {
            Image(benchSymbol: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)
            Text(title)
                .font(.ui(size: 15, weight: .semibold))
            Text(detail)
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            action()
                .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header

    private var toolbar: some View {
        HStack(spacing: 4) {
            button("chevron.left", help: "Back (⌘[)", disabled: !page.canGoBack) { page.goBack() }
            button("chevron.right", help: "Forward", disabled: !page.canGoForward) { page.goForward() }
            // One button that changes its mark, so a quick local page
            // doesn't make the control blink out and back.
            button(page.isLoading ? "xmark" : "arrow.clockwise", help: page.isLoading ? "Stop" : "Reload (⌘R)",
                   disabled: !page.isLoading && currentURL == nil) {
                if page.isLoading { page.stopLoading() } else { reload() }
            }
            .contentTransition(.symbolEffect(.replace))
            .animation(Theme.Motion.state, value: page.isLoading)
            // ⌘R only ever reloads, and only once the page has loaded, as
            // before: it's its own unseen button, so it never means Stop.
            .background {
                if !page.isLoading {
                    Button("Reload", action: reload)
                        .keyboardShortcut("r")
                        .disabled(currentURL == nil)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }

            addressField
                .padding(.horizontal, 4)

            if let home {
                button("house", help: "Back to \(BrowserAddress.display(home))", disabled: currentURL == home) { load(home) }
            }
            button("safari", help: "Open in your browser", disabled: currentURL == nil) {
                if let url = currentURL { WebLinks.openInBrowser(url) }
            }
        }
        .padding(.horizontal, 8)
        // The same height as the file and diff headers beside it.
        .frame(height: Theme.Layout.paneHeader)
        // Along the header's bottom edge, clear of the address.
        .overlay(alignment: .bottom) { progressLine }
        .background { findShortcut }
    }

    private var addressField: some View {
        ZStack {
            if editingAddress {
                TextField("Search or enter address", text: $address)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 12))
                    .focused($addressFocused)
                    .onSubmit(go)
                    .onExitCommand(perform: stopEditing)
                    .onAppear(perform: focusAddress)
            } else {
                // The site and its lock; a click turns it into the field.
                HStack(spacing: 5) {
                    if let mark = securityMark {
                        Image(benchSymbol: mark.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(mark.warns ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
                            .help(mark.help)
                    }
                    Text(address.isEmpty ? "Search or enter address" : address)
                        .font(.ui(size: 12))
                        .foregroundStyle(address.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Color.primary.opacity(editingAddress ? 0.04 : 0.06)))
        .overlay {
            if editingAddress {
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !editingAddress { editAddress() } }
        .accessibilityAddTraits(editingAddress ? [] : .isButton)
        .accessibilityLabel(editingAddress ? "Address" : "Address, \(address)")
    }

    /// How far the page has loaded, as a thin line that fades when done.
    private var progressLine: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(Theme.accent)
                .frame(width: proxy.size.width * max(0.08, page.estimatedProgress))
                // Forward only. A load starts at a tenth, and the line is
                // put there at once: easing back to it from the last
                // page's full width made the line run backwards first.
                .animation(page.estimatedProgress > 0.11 ? .easeOut(duration: 0.2) : nil, value: page.estimatedProgress)
        }
        .frame(height: 2)
        .opacity(page.isLoading ? 1 : 0)
        .animation(.easeOut(duration: page.isLoading ? 0 : 0.3), value: page.isLoading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// ⌘F while the tab is on screen. Out of sight: the bar it opens is
    /// the control.
    private var findShortcut: some View {
        Button("Find on Page") { finding = true }
            .keyboardShortcut("f")
            .disabled(currentURL == nil || failure != nil)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    private func reload() {
        if let failure { load(failure.url) } else { page.reload() }
    }

    private func button(_ symbol: String, help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 12, weight: .medium))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(help)
    }

    // MARK: Address

    /// What the field shows at rest: the page's name for one of Claude's
    /// pages (its address is an id), the site for anything else.
    private var shortAddress: String {
        guard let url = currentURL else { return "" }
        return artifactTitle(url) ?? BrowserAddress.display(url)
    }

    /// A lock for an encrypted page, a warning for one that isn't. Local
    /// servers get neither: plain http is normal there.
    private var securityMark: (symbol: String, help: String, warns: Bool)? {
        guard destination == nil, let url = page.url, let host = url.host(), !BrowserAddress.isLocal(host: host) else { return nil }
        if url.scheme == "https", page.hasOnlySecureContent {
            return ("lock.fill", "Your connection to \(host) is encrypted", false)
        }
        guard url.scheme == "http" || url.scheme == "https" else { return nil }
        return ("exclamationmark.triangle.fill", "Not secure: parts of this page aren't encrypted", true)
    }

    private func artifactTitle(_ url: URL) -> String? {
        guard ArtifactLinks.isArtifact(url), let project = store.project(projectID) else { return nil }
        return ArtifactLibrary.shared.links(for: project).first { $0.url == url.absoluteString }?.title
    }

    /// Turns the address into a field holding the whole address, selected
    /// and ready to type over.
    private func editAddress() {
        if editingAddress {
            focusAddress()
        } else {
            address = currentURL?.absoluteString ?? ""
            editingAddress = true
        }
    }

    /// Back to the label, with whatever was typed thrown away.
    private func stopEditing() {
        editingAddress = false
        address = shortAddress
    }

    /// Gives the field the keys and selects what's in it, once it's there.
    private func focusAddress() {
        addressFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard editingAddress, let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            editor.selectAll(nil)
        }
    }

    /// Loads what was typed.
    private func go() {
        guard let url = BrowserAddress.url(from: address) else { return }
        load(url)
        stopEditing()
    }

    private func load(_ url: URL?) {
        guard let url else { return }
        destination = url
        failure = nil
        loads += 1
        let load = loads
        Task {
            do {
                for try await _ in page.load(URLRequest(url: url)) {}
            } catch {
                // Going somewhere else before this one finished isn't a failure.
                var cause = error
                if case WebPage.NavigationError.failedProvisionalNavigation(let underlying) = error { cause = underlying }
                let code = (cause as NSError).code
                guard load == loads, code != NSURLErrorCancelled, code != 102 else { return }
                failure = (url, cause.localizedDescription)
                destination = nil
                if !editingAddress { address = shortAddress }
            }
        }
    }

    /// Keeps the tab's name and saved address in step with the page.
    private func noteWhereThePageIs() {
        guard let url = page.url else { return }
        let title = artifactTitle(url) ?? (page.title.isEmpty ? BrowserAddress.display(url) : page.title)
        store.notePage(url: url, title: title, tab: tabID, in: projectID)
    }
}

/// Across the top of a browser tab's page while an agent is clicking and
/// typing in it: who, what it's doing, and two ways to make it stop. After
/// you take the tab back, it says so until you give it back.
struct DrivingBar: View {
    let driving: PageDriving
    let tabID: UUID

    var body: some View {
        if let driver = driving.drivers[tabID] {
            bar {
                Circle()
                    .fill(Theme.Status.working)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("\(driver.name) is using this tab")
                    .font(.ui(size: 12, weight: .semibold))
                Text(driver.step)
                    .font(.ui(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.state, value: driver.step)
                Spacer(minLength: 8)
                Button("Take Over") { driving.takeOver(tabID) }
                    .buttonStyle(.secondary)
                    .controlSize(.small)
                    .help("\(driver.name) stops clicking and typing here. The page stays as it is.")
                Button("Stop") { driving.stop(tabID) }
                    .buttonStyle(.secondary)
                    .controlSize(.small)
                    .help("Interrupt \(driver.name), as Escape does")
            }
        } else if let name = driving.tookOver[tabID] {
            bar {
                Text("You took over this tab")
                    .font(.ui(size: 12, weight: .semibold))
                Text("\(name) won't click or type here until you give it back.")
                    .font(.ui(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Give Back") { driving.giveBack(tabID) }
                    .buttonStyle(.secondary)
                    .controlSize(.small)
            }
        }
    }

    private func bar(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Theme.Status.working.opacity(0.10))
            Divider()
        }
        .transition(.opacity)
    }
}

/// Asks whether an agent may click and type in this browser tab.
struct PagePermissionCard: View {
    let request: PagePermissions.Request
    let answer: (PagePermissions.Answer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(request.agent) wants to use this browser tab")
                    .font(.ui(size: 13, weight: .semibold))
                Text(request.site)
                    .font(.ui(size: 12).monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(request.offersAlways
                 ? "It can look at the page, click and type. You can take over at any time."
                 : "It can look at the page, click and type. This isn't a local page, so it may be signed in as you, and a page can hold text written to steer an agent. You can take over at any time.")
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Deny") { answer(.deny) }
                    .buttonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                if request.offersAlways {
                    Button("Always for \(request.projectName)") { answer(.always) }
                        .buttonStyle(.secondary)
                }
                Button("Allow Once") { answer(.once) }
                    .buttonStyle(.prominent)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 400)
        .background(TerminalTheme.shared.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Fill.hairline))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.agent) wants to use this browser tab")
    }
}

extension PreviewPages {
    /// What agents are doing in browser tabs, for their own conversations
    /// and for paired devices: a question first, else who's using the tab.
    var activity: [PageActivity] {
        var list = permissions.asking.map { tab, request in
            PageActivity(id: tab, agentTab: request.agentTab, agent: request.agent, site: request.site,
                         projectName: request.projectName, asks: true, offersAlways: request.offersAlways)
        }
        for (tab, driver) in driving.drivers where permissions.asking[tab] == nil {
            list.append(PageActivity(id: tab, agentTab: driver.agentTab, agent: driver.name, site: driver.site, projectName: "", step: driver.step))
        }
        return list.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// An answer from a conversation or a paired device.
    func answer(_ tab: UUID, _ answer: PageAnswer) {
        guard let request = permissions.asking[tab] else { return }
        permissions.answer(tab, answer == .always ? .always : answer == .once ? .once : .deny, project: request.projectID)
    }
}

/// A tab's page in a web view, one view at a time.
///
/// A page can be in only one web view, and WebKit stops the app when a
/// second is made for it while the first still stands. That can happen
/// whenever the tab's place in the window changes: split or unsplit, or
/// its project moved to another window, where the new window's views are
/// made before the old one's are taken down. So each view asks for the
/// page, and waits its turn: the web view is made only once the view
/// that had the page has really gone, which the marker beside it reports.
private struct HeldWebView<Content: View>: View {
    @Environment(PreviewPages.self) private var previews
    let page: WebPage
    let tabID: UUID
    @ViewBuilder let modified: (WebView) -> Content
    @State private var id = UUID()

    var body: some View {
        let holder = previews.holder(of: tabID)
        ZStack {
            if holder == id { modified(WebView(page)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // There from the start, so a view taken down between asking for
        // the page and showing it still lets the page go.
        .background(GoneMarker { [previews, tabID, id] in previews.letGo(tabID, from: id) })
        .onAppear { previews.hold(tabID, for: id) }
        .onChange(of: holder) { _, holder in
            if holder == nil { previews.hold(tabID, for: id) }
        }
    }
}

/// Says when the views it sits among have been taken down. They go
/// together, in one pass, so the word is sent after that pass is over.
private struct GoneMarker: NSViewRepresentable {
    let gone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(gone: gone) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        let gone = coordinator.gone
        DispatchQueue.main.async { gone() }
    }

    final class Coordinator {
        let gone: () -> Void
        init(gone: @escaping () -> Void) { self.gone = gone }
    }
}
