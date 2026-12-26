import AppKit
import BenchKit
import SwiftUI

/// What the right sidebar shows below the checklist.
enum InspectorMode: String {
    case changes, files, artifacts
}

/// The switch at the top of the right sidebar: plain text tabs with the
/// open one underlined, like the tabs over the main view. A folder without
/// git has no changes, so it only gets Files and Artifacts.
struct InspectorModePicker: View {
    @Binding var mode: InspectorMode
    var artifactCount: Int
    var hasChanges = true
    /// Files with uncommitted changes, shown beside Changes.
    var changeCount = 0
    @Environment(\.inspectorPickerFit) private var fit
    @AppStorage(CodeChangesStyle.key) private var changesStyle = CodeChangesStyle.standard

    var body: some View {
        HStack(spacing: 0) {
            if hasChanges {
                // The summary says how much changed itself.
                if changesStyle == .summary {
                    tab(.changes, "Summary", symbol: "doc.text", count: 0)
                } else {
                    tab(.changes, "Changes", symbol: "plusminus", count: changeCount)
                }
            }
            tab(.files, "Files", symbol: "folder", count: 0)
            tab(.artifacts, "Artifacts", symbol: "doc.richtext", count: artifactCount)
        }
        // Only sideways: the tabs fill the band's row top to bottom, so the
        // underline sits on the line under the band, as it does under the
        // main view's tabs.
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private func tab(_ value: InspectorMode, _ title: String, symbol: String, count: Int) -> some View {
        InspectorTab(title: title, symbol: symbol, count: fit == .full ? count : 0,
                     iconOnly: fit == .icons, isSelected: mode == value) { mode = value }
    }
}

/// One of the right sidebar's tabs: its name (or icon when the panel is
/// narrow), an optional count, and the accent line under the open one.
private struct InspectorTab: View {
    let title: String
    let symbol: String
    let count: Int
    let iconOnly: Bool
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 4) {
                if iconOnly {
                    Image(benchSymbol: symbol)
                        .font(.ui(size: Theme.TypeScale.bodySmall))
                } else {
                    SteadyWeightText(text: title, size: Theme.TypeScale.bodySmall, weight: isSelected ? .semibold : .regular)
                }
                if count > 0 {
                    Text(verbatim: "\(count)")
                        .font(.ui(size: Theme.TypeScale.meta))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .rolls(with: count)
                }
            }
            .foregroundStyle(isSelected ? Color.primary : isHovering ? Color.primary.opacity(0.85) : Color.secondary)
            .padding(.horizontal, InspectorTab.sidePadding)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { TabUnderline(isOpen: isSelected) }
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .help(title)
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Room at each end of a tab. With the band's inset, the first tab's
    /// text starts on the same 12pt edge as the panel's content.
    static let sidePadding: CGFloat = 8
}

/// How much the right panel's switch shows, from most to least room.
enum InspectorPickerFit { case full, noCounts, icons }

extension EnvironmentValues {
    @Entry var inspectorPickerFit = InspectorPickerFit.full
}

/// The right panel's part of the window's top band: its switch, then Send
/// Feedback and the button that hides the panel.
struct InspectorBand<Picker: View>: View {
    @ViewBuilder let picker: Picker

    var body: some View {
        WindowBand {
            // Send Feedback always stays, since the app is in beta and
            // feedback matters. A narrow panel shrinks the switch instead:
            // first it drops the Artifacts count, then it shows icons.
            ViewThatFits(in: .horizontal) {
                row(.full)
                row(.noCounts)
                row(.icons)
            }
        }
        .padding(.leading, 12 - InspectorTab.sidePadding)
        .padding(.trailing, 8)
    }

    private func row(_ fit: InspectorPickerFit) -> some View {
        HStack(spacing: 4) {
            picker.environment(\.inspectorPickerFit, fit)
            Spacer(minLength: 4)
            WindowTrailingButtons()
        }
    }
}

/// The pages made for a project, newest first, split into today and
/// earlier: Claude's published ones and the files agents made here. Click one to open it where you chose artifacts
/// should open; pointing at one offers both places by name. Local servers
/// running in the project's tabs are listed above the pages.
struct ArtifactsPanel: View {
    let links: [ArtifactLink]?
    /// False for a project on another Mac, whose pages only open in the
    /// browser.
    var opensInTabs = true
    /// The servers running in this project's tabs. Only a project on this
    /// Mac has any.
    var servers: [LocalServer] = []
    var projectID: UUID?
    var stopServers: ([ListeningPort]) -> Void = { _ in }

    var body: some View {
        if !servers.isEmpty {
            list
        } else if let links {
            if links.isEmpty {
                EmptyStateScaffold(title: "No Artifacts Yet",
                                   message: "Pages your agents make for this project, like dashboards and mockups, show up here. So do local servers running in its tabs.",
                                   size: .compact) {
                    ArtifactsEmptyIllustration(appeared: $0)
                }
                .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
            } else {
                list
            }
        } else {
            ProgressView().controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if !servers.isEmpty, let projectID {
                    HStack(alignment: .lastTextBaseline) {
                        header("Local Servers")
                        Spacer(minLength: 4)
                        if servers.count > 1 {
                            Button("Stop All") { stopServers(servers.map(\.port)) }
                                .buttonStyle(.borderless)
                                .font(.ui(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 14)
                                .help("Stop every server in this project")
                        }
                    }
                    ForEach(servers) { server in
                        ServerRow(server: server, projectID: projectID) { stopServers([server.port]) }
                    }
                }
                let links = links ?? []
                let today = links.filter { Calendar.current.isDateInToday($0.updated) }
                let earlier = links.filter { !Calendar.current.isDateInToday($0.updated) }
                if !today.isEmpty {
                    header("Today")
                    ForEach(today) { ArtifactRow(link: $0, opensInTabs: opensInTabs) }
                }
                if !earlier.isEmpty {
                    header("Earlier")
                    ForEach(earlier) { ArtifactRow(link: $0, opensInTabs: opensInTabs) }
                }
            }
            .padding(.bottom, 10)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.ui(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            // In line with the rows' icons.
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 3)
    }
}

/// A server running in one of the project's tabs. Click it to preview it
/// in a Workbench tab; pointing at it offers the browser and Stop too.
struct ServerRow: View {
    @Environment(AppStore.self) private var store
    let server: LocalServer
    let projectID: UUID
    let stop: () -> Void
    @State private var isHovering = false

    private var url: URL { server.port.url }

    /// The preview tab already showing this server, in the project on screen.
    private var openTab: TabRecord? {
        store.project(projectID)?.tabs.first { tab in
            guard tab.kind == .preview, let open = tab.pageURL ?? tab.previewURL else { return false }
            return open.port == server.port.port && (open.host().map(BrowserAddress.isLocal) ?? false)
        }
    }

    var body: some View {
        Button(action: openInTab) {
            HStack(alignment: .top, spacing: 10) {
                Image(benchSymbol: "antenna.radiowaves.left.and.right")
                    .font(.ui(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Status.done)
                    .frame(width: 28, height: 28)
                    .background(Theme.Status.done.opacity(0.15), in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "localhost:\(server.port.port)")
                        .font(.ui(size: Theme.TypeScale.ui, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    // The actions take this line's place, like an artifact's.
                    ZStack(alignment: .leading) {
                        Text(server.tabTitle.map { "Running in “\($0)”" } ?? "Running")
                            .font(.ui(size: Theme.TypeScale.meta))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .opacity(isHovering ? 0 : 1)
                        if isHovering { actions }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .inspectorRow(isSelected: openTab != nil, isHovering: isHovering)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(openTab != nil ? "Go to this server's tab" : "Preview \(url.absoluteString) in a Workbench tab")
        .contextMenu {
            Button("Open in Workbench Tab", action: openInTab)
            Button("Open in Browser", action: openInBrowser)
            Button("Copy Link", action: copy)
            Divider()
            Button("Stop Server", action: stop)
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actionRow(browser: "Open in Browser")
            actionRow(browser: "Browser")
        }
        .buttonStyle(.borderless)
        .font(.ui(size: 11, weight: .medium))
        .foregroundStyle(Theme.accent)
    }

    private func actionRow(browser: String) -> some View {
        HStack(spacing: 5) {
            Button(openTab != nil ? "Go to Tab" : "Open in Tab", action: openInTab)
                .help(openTab != nil ? "Go to this server's tab" : "Preview in a Workbench tab")
            Text("·").foregroundStyle(.tertiary)
            Button(browser, action: openInBrowser)
                .help("Open in your browser")
            Text("·").foregroundStyle(.tertiary)
            Button("Stop", action: stop)
                .help("Stop this server")
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func openInTab() { store.openPreview(url, in: projectID) }

    private func openInBrowser() { WebLinks.openInBrowser(url) }

    private func copy() {
        Toasts.shared.copy(url.absoluteString, saying: "Link copied", symbol: "link")
    }
}

struct ArtifactRow: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.companionPalette) private var palette
    @Environment(AppStore.self) private var store
    @AppStorage(ArtifactLinks.targetKey) private var target = ""
    @Environment(\.projectWindowID) private var windowID
    let link: ArtifactLink
    let opensInTabs: Bool
    @State private var isHovering = false

    /// The tab this page is open in, in the project on screen.
    private var openTab: TabRecord? {
        guard opensInTabs, let url = URL(string: link.url) else { return nil }
        return (windowID.flatMap(store.project) ?? store.selectedProject)?.tabs.first { $0.kind == .preview && ($0.pageURL ?? $0.previewURL) == url }
    }

    /// A file on another Mac can't open from here.
    private var opens: Bool { opensInTabs || !link.isLocal }

    /// Where a click on the row goes, in words.
    private var clickHelp: String {
        if openTab != nil { return "Go to this page's tab" }
        if link.isLocal { return opensInTabs ? "Open in a Workbench tab" : "This page is a file on that Mac, so it opens there" }
        guard opensInTabs else { return "Open in your browser" }
        switch ArtifactLinkTarget(rawValue: target) {
        case .workbench: return "Open in a Workbench tab"
        case .browser: return "Open in your browser"
        case nil: return "Open this page. The first time, Workbench asks where"
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                Image(benchSymbol: link.symbol)
                    .font(.ui(size: 12, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 28, height: 28)
                    .background(palette.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(link.title)
                        .font(.ui(size: Theme.TypeScale.ui, weight: .semibold))
                        .lineLimit(1)
                    // The actions take the date's line, across the row's
                    // whole width so they can tell how much room there is.
                    ZStack(alignment: .leading) {
                        Text(when)
                            .font(.ui(size: Theme.TypeScale.meta))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .opacity(isHovering ? 0 : 1)
                        if isHovering { actions }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let session = link.sessionTitle {
                        Text("From “\(session)”")
                            .font(.ui(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            // Room inside the fill on every side. The row style adds the
            // inset outside it, the same as the Changes and Files rows.
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            // The page that's open in a tab here is marked, like the file
            // a diff tab is showing.
            .inspectorRow(isSelected: openTab != nil, isHovering: isHovering)
        }
        .buttonStyle(.pressable)
        .disabled(!opens)
        .onHover { isHovering = $0 && opens }
        .help(clickHelp)
        .contextMenu {
            if opens {
                if opensInTabs { Button("Open in Workbench Tab", action: openInTab) }
                Button("Open in Browser", action: openInBrowser)
                if link.isLocal {
                    Button("Show in Finder", action: showInFinder)
                    Button("Copy Path", action: copy)
                } else {
                    Button("Copy Link", action: copy)
                }
            }
        }
    }

    /// Each place the page can go, by name, so a click is never a guess.
    /// A narrower panel gets shorter names.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actionRow(tab: "Open in Tab", browser: "Open in Browser", copy: "Copy Link")
            actionRow(tab: "Open in Tab", browser: "Browser", copy: "Copy Link")
            // The panel at its narrowest still says "Open in".
            actionRow(tab: "Open in Tab", browser: "Browser", copy: "Copy")
        }
        .buttonStyle(.borderless)
        .font(.ui(size: 11, weight: .medium))
        .foregroundStyle(palette.accent)
    }

    private func actionRow(tab: String, browser: String, copy copyTitle: String) -> some View {
        HStack(spacing: 5) {
            if opensInTabs {
                Button(openTab != nil ? "Go to Tab" : tab, action: openInTab)
                    .help(openTab != nil ? "Go to this page's tab" : "Open in a Workbench tab")
                separator
            }
            Button(browser, action: openInBrowser)
                .help("Open in your browser")
            separator
            if link.isLocal {
                Button("Finder", action: showInFinder)
                    .help("Show the file in Finder")
            } else {
                Button(copyTitle, action: copy)
                    .help("Copy this page's link")
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var separator: some View {
        Text("·").foregroundStyle(.tertiary)
    }

    private var when: String {
        let time = Calendar.current.isDateInToday(link.updated)
            ? link.updated.formatted(.relative(presentation: .named))
            : link.updated.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        if let version = link.version, version > 1 { return "\(time) · version \(version)" }
        if let agent = link.agentName { return "\(time) · by \(agent)" }
        return time
    }

    /// The row itself: the page's tab if it has one, or else wherever you
    /// chose artifacts should open.
    private func open() {
        // A page on this Mac opens in a tab, where it updates as it's written.
        if openTab != nil || link.isLocal {
            openInTab()
        } else if let url = URL(string: link.url) {
            openURL(url)
        }
    }

    private func openInTab() {
        if let url = URL(string: link.url) { ArtifactLinks.openInWorkbench(url) }
    }

    private func openInBrowser() {
        if let url = URL(string: link.url) { WebLinks.openInBrowser(url) }
    }

    private func copy() {
        if link.isLocal, let url = URL(string: link.url) {
            Toasts.shared.copy(url.path, saying: "Path copied", symbol: "doc.on.doc")
        } else {
            Toasts.shared.copy(link.url, saying: "Link copied", symbol: "link")
        }
    }

    private func showInFinder() {
        if let url = URL(string: link.url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
