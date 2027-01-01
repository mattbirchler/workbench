import BenchKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The pages of Settings, in the order the sidebar lists them.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, sidebar, notifications
    case claude, accounts, integrations, shortcuts, dictation
    case iphone, setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .sidebar: "Sidebar & Menu Bar"
        case .notifications: "Notifications"
        case .claude: "Agents"
        case .accounts: "Accounts"
        case .integrations: "Integrations"
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .iphone: "Remote Access"
        case .setup: "Setup & Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .sidebar: "sidebar.left"
        case .notifications: "bell"
        case .claude: "sparkle"
        case .accounts: "person.2"
        case .integrations: "puzzlepiece.extension"
        case .shortcuts: "bolt"
        case .dictation: "mic"
        case .iphone: "dot.radiowaves.left.and.right"
        case .setup: "checklist"
        }
    }

    /// The line under the page's title.
    var subtitle: String? {
        switch self {
        case .general, .appearance: nil
        case .sidebar: "How your projects are sorted, and what the sidebar and the menu bar show while you work."
        case .notifications: "How Workbench gets your attention when an agent finishes or needs you, here and on your iPhone."
        case .claude: "Claude Code, Codex and Antigravity: which you use, how their tabs open, and how their work is kept going and tidied up."
        case .accounts: "The accounts your agents sign in with. Give a project its own, like a work account for work projects."
        case .integrations: "Other services Workbench can read from, so agents can start from work you already have."
        case .shortcuts: "One-click tabs for commands you run often, and one-click messages to your agent."
        case .dictation: "Talk instead of typing in a chat's message box. What you say never leaves this Mac."
        case .iphone: "See your sessions and answer your agents from your iPhone, iPad, or another Mac."
        case .setup: "Which version you have, how updates arrive, and the tools Workbench uses."
        }
    }
}

/// The headings the sidebar sorts Settings' pages under.
enum SettingsHeading: String, CaseIterable, Identifiable {
    case workbench, agents, mac

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workbench: "Workbench"
        case .agents: "Agents"
        case .mac: "This Mac"
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .workbench: [.general, .appearance, .sidebar, .notifications]
        case .agents: [.claude, .accounts, .integrations, .shortcuts, .dictation]
        case .mac: [.iphone, .setup]
        }
    }
}

// MARK: - Sidebar

/// Settings' pages in the sidebar, in place of the projects while
/// Settings is open, with Back at the top.
struct SettingsSidebar: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var results: [SettingsEntry] { SettingsIndex.search(query) }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Escape clears a search first, then leaves Settings.
            SidebarNavRow(title: "Back", symbol: "chevron.left", isSelected: false) {
                if isSearching {
                    query = ""
                } else {
                    store.settingsSection = nil
                }
            }
            .keyboardShortcut(.cancelAction)
            Text("Settings")
                .font(.ui(size: 20, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)
            searchField
            if isSearching {
                searchResults
            } else {
                ForEach(SettingsHeading.allCases) { heading in
                    Text(heading.title)
                        .font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                        .padding(.bottom, 3)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(heading.sections) { section in
                        SidebarNavRow(title: section.title, symbol: section.symbol, isSelected: store.settingsSection == section) {
                            store.settingsSection = section
                        }
                    }
                }
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        // The cursor starts in the search field, so typing finds a setting
        // and no field on the page (like an API key's) takes it instead.
        .onAppear { searchFocused = true }
        #if DEBUG
        // BENCH_SETTINGS_SEARCH=<words> types a search, for checking layouts.
        .onAppear {
            guard let words = ProcessInfo.processInfo.environment["BENCH_SETTINGS_SEARCH"] else { return }
            query = words
            // BENCH_SETTINGS_SEARCH_OPEN=1 opens the first match too, and
            // keeps its row marked long enough to look at.
            if ProcessInfo.processInfo.environment["BENCH_SETTINGS_SEARCH_OPEN"] != nil, let first = SettingsIndex.search(words).first {
                open(first)
            }
        }
        #endif
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(benchSymbol: "magnifyingglass")
                .font(.ui(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .font(.ui(size: 12))
                .focused($searchFocused)
                // Return opens the first match.
                .onSubmit { if let first = results.first { open(first) } }
                .onExitCommand {
                    query = ""
                    searchFocused = false
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(benchSymbol: "xmark.circle.fill")
                        .font(.ui(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .strokeBorder(searchFocused ? Theme.accent.opacity(0.6) : Color.primary.opacity(0.07)))
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var searchResults: some View {
        let results = results
        if results.isEmpty {
            Text("No settings match “\(query.trimmingCharacters(in: .whitespaces))”.")
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.top, 10)
            Spacer()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(results) { entry in
                        SearchResultRow(entry: entry,
                                        isCurrent: store.settingsTarget == entry) { open(entry) }
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private func open(_ entry: SettingsEntry) {
        store.openSetting(entry)
    }
}

/// One search result: the setting, and the page it's on under it.
private struct SearchResultRow: View {
    let entry: SettingsEntry
    let isCurrent: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(benchSymbol: entry.page.symbol)
                    .font(.ui(size: 12, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.ui(size: 13, weight: .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(entry.isAdvanced ? "\(entry.page.title) › Advanced" : entry.page.title)
                        .font(.ui(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.08 : (isHovering ? 0.05 : 0)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .accessibilityLabel("\(entry.title), in \(entry.page.title)")
    }
}

private struct SidebarNavRow: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                BenchIcon(symbol)
                    .font(.ui(size: 13, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                Text(title)
                    .font(.ui(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .fill(isSelected ? TerminalTheme.shared.selectedRow ?? Color(nsColor: .controlBackgroundColor)
                                     : Color.primary.opacity(isHovering ? 0.05 : 0))
                    .shadow(color: .black.opacity(isSelected ? 0.12 : 0), radius: 3, y: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .playsIcons()
        .onHover { isHovering = $0 }
    }
}

// MARK: - Page

/// Settings in the main area: the chosen section's title, then its groups.
struct SettingsPage: View {
    let section: SettingsSection

    var body: some View {
        let palette = CompanionPalette.settings(TerminalTheme.shared.companionColors)
        Group {
            if section == .appearance {
                AppearanceSettingsPage(section: section)
            } else {
                SettingsScroll {
                    VStack(alignment: .leading, spacing: 22) {
                        SettingsTitle(section: section)
                        content
                    }
                    .revealsSettingsGroups()
                    .settingsColumn()
                }
            }
        }
        .environment(\.companionPalette, palette)
        .background(palette.canvas)
        .navigationTitle("Settings")
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .general: GeneralSettings()
        case .appearance: EmptyView()
        case .sidebar: SidebarSettings()
        case .notifications: NotificationSettings()
        case .claude: ClaudeSettings()
        case .accounts: ClaudeAccountsSettings()
        case .integrations:
            GitHubSettings()
            LinearSettings()
        case .shortcuts: ShortcutsSettings()
        case .dictation: DictationSettings()
        case .iphone: CompanionSettings()
        case .setup:
            UpdateSettings()
            SetupSettings()
        }
    }
}

// MARK: - Building blocks

extension EnvironmentValues {
    /// The title of the row or group a search result asked for, while the
    /// page is pointing it out.
    @Entry var settingsHighlight: String?
}

/// Where the row or group a search result asked for sits in the page,
/// which is how the page knows how far to scroll.
private struct SettingsTargetFrame: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}

extension View {
    func settingsColumn(top: CGFloat = 24) -> some View {
        padding(.horizontal, 28)
            .padding(.top, top)
            .padding(.bottom, 24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// Reports this view's place in the page while it's the one a search
    /// result asked for.
    func settingsTarget(_ isTarget: Bool) -> some View {
        background {
            if isTarget {
                GeometryReader { geometry in
                    Color.clear.preference(key: SettingsTargetFrame.self,
                                           value: geometry.frame(in: .named(SettingsScroll<EmptyView>.space)))
                }
            }
        }
    }
}

/// A page's scrolling area. When a search result asks for a setting on
/// this page, it marks the row, scrolls it to the middle, and lets go of
/// it a moment later.
struct SettingsScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(AppStore.self) private var store
    @State private var highlight: String?
    @State private var position = ScrollPosition()
    @State private var heights = Heights()
    @State private var targetFrame: CGRect?

    private struct Heights: Equatable {
        var viewport: CGFloat = 0
        var content: CGFloat = 0
    }

    /// An opening Fold lays its children out at full size before the
    /// scroll view can reach them. Follow its growing scroll range.
    private var targetOffset: CGFloat? {
        guard let targetFrame, heights.viewport > 0, heights.content > 0 else { return nil }
        return max(0, min(targetFrame.midY - heights.viewport / 2, heights.content - heights.viewport))
    }

    static var space: String { "settingsScroll" }

    var body: some View {
        ScrollView {
            content
                .coordinateSpace(.named(Self.space))
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Heights.self) { geometry in
            Heights(viewport: geometry.containerSize.height, content: geometry.contentSize.height)
        } action: { _, value in
            heights = value
        }
        .environment(\.settingsHighlight, highlight)
        .onPreferenceChange(SettingsTargetFrame.self) { targetFrame = $0 }
        .onChange(of: targetOffset) { _, offset in
            guard let offset else { return }
            withAnimation(Theme.Motion.layout) { position.scrollTo(y: offset) }
        }
        .task(id: store.settingsTarget) {
            guard let target = store.settingsTarget else { return }
            guard !target.target.isEmpty else {
                store.settingsTarget = nil
                return
            }
            withAnimation(.easeOut(duration: 0.2)) { highlight = target.target }
            #if DEBUG
            if ProcessInfo.processInfo.environment["BENCH_SETTINGS_SEARCH_OPEN"] != nil {
                try? await Task.sleep(for: .seconds(60))
            }
            #endif
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { highlight = nil }
            store.settingsTarget = nil
        }
    }
}

/// The switches that show or hide whole groups of settings. Flipping one
/// opens its groups out and moves the rest of the page down with them,
/// rather than the page jumping to its new length.
private struct RevealsSettingsGroups: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(Companion.self) private var companion

    func body(content: Content) -> some View {
        content.animation(Theme.Motion.layout, value: [
            companion.isEnabled, companion.relay.isOn, Dictation.shared.isEnabled,
            store.grouping == .activity, TerminalTheme.shared.source == .builtIn,
        ])
    }
}

extension View {
    /// For the stack that holds a settings page's groups.
    func revealsSettingsGroups() -> some View { modifier(RevealsSettingsGroups()) }
}

/// A titled panel of rows, with an optional note under it.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content
    @Environment(\.settingsHighlight) private var highlight

    @Environment(\.companionPalette) private var palette
    private let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)

    /// True while a search result is pointing at this group.
    private var isHighlighted: Bool { title != nil && highlight == title }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.ui(size: 14, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.88))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 4)
                    .settingsTarget(isHighlighted)
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    // By the row's own identity, not its place in the list:
                    // rows a switch adds fade in under it, and the ones
                    // already there keep their state.
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().opacity(0.6).padding(.horizontal, 16) }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                    }
                }
            }
            .buttonStyle(.secondary)
            .plate(palette, in: shape, level: .card)
            .overlay {
                if isHighlighted { shape.strokeBorder(palette.accent, lineWidth: 1.5) }
            }
            if let footer {
                Text(footer)
                    .font(.ui(size: 12))
                    .foregroundStyle(.primary.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// The settings few people change, folded away at the foot of a page
/// under one line that says what's inside.
struct SettingsAdvanced<Content: View>: View {
    let page: SettingsSection
    /// What's inside, in a few words, shown beside "Advanced".
    let summary: String
    @ViewBuilder var content: Content
    @AppStorage private var isOpen: Bool
    @State private var isHovering = false
    @Environment(AppStore.self) private var store

    init(page: SettingsSection, summary: String, @ViewBuilder content: () -> Content) {
        self.page = page
        self.summary = summary
        self.content = content()
        _isOpen = AppStorage(wrappedValue: false, "settingsAdvancedOpen.\(page.rawValue)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Fold<EmptyView>.animation) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(benchSymbol: "chevron.right")
                        .font(.ui(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 12)
                    Text("Advanced")
                        .font(.ui(size: 13, weight: .semibold))
                    Text(summary)
                        .font(.ui(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.05 : 0)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .onHover { isHovering = $0 }
            .accessibilityLabel("Advanced: \(summary)")
            .accessibilityValue(isOpen ? "Open" : "Closed")
            Fold(isOpen: isOpen) {
                VStack(alignment: .leading, spacing: 22) { content }
                    .padding(.top, 22)
            }
        }
        // A search result inside opens it.
        .onChange(of: store.settingsTarget, initial: true) { _, target in
            if let target, target.page == page, target.isAdvanced { isOpen = true }
        }
    }
}

/// Keep a readable column for the label. On narrow pages the control
/// moves below it without rebuilding the control or losing keyboard focus.
private struct SettingsRowLayout: Layout {
    private func measure(_ width: CGFloat, _ views: Subviews) -> (label: CGSize, control: CGSize, stacked: Bool) {
        let control = views[1].sizeThatFits(.unspecified)
        let remaining = width - control.width - 16
        let stacked = remaining < 180
        let label = views[0].sizeThatFits(.init(width: stacked ? width : remaining, height: nil))
        return (label, control, stacked)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 704
        let (label, control, stacked) = measure(width, subviews)
        return CGSize(width: width, height: stacked ? label.height + 8 + control.height : max(label.height, control.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (label, control, stacked) = measure(bounds.width, subviews)
        let y = stacked ? bounds.minY : bounds.midY - label.height / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(label))
        let origin = stacked ? CGPoint(x: bounds.minX, y: bounds.maxY - control.height)
                             : CGPoint(x: bounds.maxX - control.width, y: bounds.midY - control.height / 2)
        subviews[1].place(at: origin, proposal: .init(control))
    }
}

/// A row with a title, an optional explanation under it, and a control on
/// the right.
struct SettingsRow<Accessory: View>: View {
    let title: String
    var detail: String?
    /// The longer explanation, behind an info button after the title, so
    /// the row itself stays one line of description.
    var more: String?
    @ViewBuilder var accessory: Accessory
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.settingsHighlight) private var highlight

    var body: some View {
        SettingsRowLayout() {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.ui(size: 14, weight: .medium))
                    if let more {
                        SettingsInfoButton(title: title, text: more)
                    }
                }
                if let detail {
                    Text(detail)
                        .font(.ui(size: 12))
                        .foregroundStyle(.primary.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Only the words dim here. The control dims itself when it's
            // disabled, so fading the whole row faded it twice.
            .opacity(isEnabled ? 1 : 0.65)
            // The explanation is read after the control's name, the way a
            // hint is, so VoiceOver users hear what the setting does.
            VStack(alignment: .leading) { accessory }
                .accessibilityHint(more ?? detail ?? "")
        }
        // One row per VoiceOver stop, with the title and control inside it.
        .accessibilityElement(children: .contain)
        // A wash behind the row a search result asked for, reaching into
        // the group's padding so it reads as the whole row.
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .fill(Theme.accent.opacity(highlight == title ? 0.16 : 0))
                .padding(.horizontal, -8)
                .padding(.vertical, -6)
        }
        .settingsTarget(highlight == title)
    }
}

/// The small ⓘ after a setting's name. A click shows the rest of what
/// there is to say about it, which the pointer's tooltip shows too.
private struct SettingsInfoButton: View {
    let title: String
    let text: String
    @State private var isShown = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Image(benchSymbol: "info.circle")
                .font(.ui(size: Theme.TypeScale.meta, weight: .medium))
                .foregroundStyle(isHovering || isShown ? Color.primary : Color.secondary.opacity(0.75))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableChip)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .help(text)
        .accessibilityLabel("More about \(title)")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            Text(text)
                .font(.ui(size: Theme.TypeScale.bodySmall))
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
        }
    }
}

extension SettingsRow where Accessory == AnyView {
    /// A row whose control is a switch.
    init(_ title: String, detail: String? = nil, more: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.more = more
        // The row shows the title, so the switch hides its own. A custom
        // style's button doesn't inherit the hidden title as its spoken
        // name, so it's set as the label too.
        accessory = AnyView(Toggle(title, isOn: isOn)
            .toggleStyle(.settingsSwitch)
            .labelsHidden()
            .accessibilityLabel(title))
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage(Analytics.optedOutKey) private var analyticsOptedOut = false

    var body: some View {
        SettingsGroup(title: "Default apps") {
            EditorRow()
            WebLinksRow()
        }
        SettingsGroup(title: "Privacy") {
            SettingsRow("Share anonymous usage data",
                        detail: "Counts of what you use and crash reports. Never your code or prompts.",
                        more: "Counts of what you use, like agent tabs opened or agents started, and a report when the app crashes, with a random ID that isn't linked to you. Never your code, prompts, file or project names, or location.",
                        isOn: Binding(get: { !analyticsOptedOut }, set: { Analytics.isOptedOut = !$0 }))
        }
        MoveSettingsGroup()
    }
}

// MARK: - Sidebar & Menu Bar

private struct SidebarSettings: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PlanUsageMonitor.shownKey) private var showsPlanUsage = true
    @AppStorage(MacActivity.shownKey) private var showsMacActivity = true
    @AppStorage(SimulatorWatch.shownKey) private var showsSimulators = true
    @AppStorage(PlanUsageMonitor.paceKey) private var showsPace = true
    @AppStorage(MenuBarItem.shownKey) private var showsMenuBarIcon = false
    @AppStorage(LiveActivitySetting.key) private var showsLiveActivity = false

    var body: some View {
        SettingsGroup(title: SidebarItem.settingsGroup,
                      footer: "A hidden page is still in the View menu and the command bar (⌘K).") {
            ForEach(SidebarItem.allCases) { item in
                SidebarItemRow(item: item)
            }
        }
        SettingsGroup(title: "Projects") {
            SettingsRow(title: "Group projects",
                        detail: "Sort projects by when you last used them, or into groups you name.",
                        more: "By Activity sorts the sidebar into Pinned, Active, Recent, and Inactive from when you last used each project. Custom Groups lets you make your own named groups, like a backend and its app together. Your iPhone shows the same groups.") {
                @Bindable var store = store
                SettingsSegments(title: "Group projects", selection: $store.grouping,
                                 options: [("By Activity", .activity), ("Custom Groups", .custom)])
            }
            if store.grouping == .activity {
                SidebarTimesRows()
            }
        }
        SettingsGroup(title: "Mac Activity") {
            SettingsRow("Show CPU and memory in the sidebar",
                        detail: "Two rings at the foot of the sidebar that light up when your Mac is under load.",
                        more: "They stay grey until your Mac is under load. Rest the pointer on them for the numbers and which projects are responsible. Checking costs almost nothing, and stops while Workbench is hidden.",
                        isOn: $showsMacActivity)
            SettingsRow("Show running simulators in the sidebar",
                        detail: "A count beside the rings whenever Xcode simulators or Android emulators are running.",
                        more: "Simulators are easy to forget: close the Simulator window, or let Xcode start one for a preview or a test run, and it keeps running out of sight. Agents often start Android emulators with no window at all. The count is green for the first hour, yellow after one, orange after two, and red after a day. Rest the pointer on it to see each simulator, how long it has been on, how much memory it holds, and to shut it down. Nothing shows while none are running, and checking stops while Workbench is hidden.",
                        isOn: $showsSimulators)
        }
        SettingsGroup(title: "Plan Usage") {
            SettingsRow("Show plan usage in the sidebar",
                        detail: "Rings at the foot of the sidebar for your Claude plan's limits.",
                        more: "They show your plan's 5-hour, weekly, and per-model limits, and stay grey while you're on pace to make it to the reset. They turn yellow if you'd run out a little early at your current pace, and orange if you'd run out well before. Rest the pointer on them for percentages and reset times. Accounts without plan limits, like API keys, get one ring for this month's estimated spending instead.",
                        isOn: $showsPlanUsage)
            SettingsRow("Mark how far into each window you are",
                        detail: "A tick on each ring: an arc past its tick is going faster than the window.",
                        isOn: $showsPace)
                .disabled(!showsPlanUsage)
            SettingsRow(title: "Usage and costs",
                        detail: "What your sessions would cost at API prices, by day, model, and project. Also under View, or with ⇧⌘U.") {
                Button("Open Usage") { store.showsUsage = true }
            }
        }
        SettingsGroup(title: "Menu Bar") {
            SettingsRow("Show Workbench in the menu bar",
                        detail: "An icon that counts the agents working or waiting for you.",
                        more: "The icon shows how many agents are waiting for you, or how many are working when none are waiting. Click it for a list of them, and click one to jump to its tab. Handy when Workbench is behind other windows.",
                        isOn: $showsMenuBarIcon)
            if LiveActivitySetting.isAvailable {
                SettingsRow("Show sessions as a Live Activity",
                            detail: "Counts in the menu bar while agents are working or waiting. Click for the list.",
                            more: "While any agent is working, waiting for you, or has just finished, a Live Activity sits in the menu bar (or the Dynamic Island on a MacBook that has one). It opens by itself when an agent starts waiting for you, and goes away once everything is quiet. You can also switch it from the Overview, or with ⌥⌘L.",
                            isOn: $showsLiveActivity)
            }
        }
    }
}

/// The switch for one of the pages above the projects in the sidebar.
private struct SidebarItemRow: View {
    let item: SidebarItem
    @AppStorage private var isShown: Bool

    init(item: SidebarItem) {
        self.item = item
        _isShown = AppStorage(wrappedValue: true, item.shownKey)
    }

    var body: some View {
        SettingsRow("Show \(item.title)", detail: item.detail, isOn: $isShown)
    }
}

// MARK: - Notifications

private struct NotificationSettings: View {
    @Environment(AppStore.self) private var store
    @Environment(Companion.self) private var companion

    var body: some View {
        SoundSettings()
        if companion.isEnabled {
            PhoneNotificationSettings()
        } else {
            SettingsGroup(title: "On Your iPhone") {
                SettingsRow(title: "Notify my iPhone",
                            detail: "Your phone can tell you when an agent needs you or finishes. Turn on Remote Access and pair your phone first.") {
                    Button("Open Remote Access") { store.settingsSection = .iphone }
                }
            }
        }
    }
}

/// The worktrees agents on a branch work in: when they're cleaned up,
/// and where they go.
private struct WorktreeSettings: View {
    @AppStorage(WorktreeCleaner.autoCleanKey) private var autoClean = false

    var body: some View {
        SettingsGroup(title: "Worktrees") {
            SettingsRow("Clean up merged agents automatically",
                        detail: "Deletes a merged agent's worktree and branch when nothing would be lost.",
                        more: "When an agent's pull request merges, its worktree and its local branch are deleted, but only when nothing would be lost. Otherwise the agent shows a Clean Up button.",
                        isOn: $autoClean)
        }
    }
}

/// Where worktrees go and whether removed ones are kept, under Advanced.
private struct WorktreeFolderSettings: View {
    @AppStorage(Worktrees.chosenFolderKey) private var worktreesFolder = ""
    @AppStorage(Worktrees.trashKey) private var trashesWorktrees = false

    var body: some View {
        SettingsGroup(title: "Worktree Folders") {
            SettingsRow("Move removed worktrees to the Trash",
                        detail: "Keeps a removed agent's folder in the Trash until you empty it.",
                        more: "Cleaning up or discarding an agent deletes its worktree folder right away, which frees the space. Turn this on to send the folder to the Trash instead, where it stays (and takes up room) until you empty it.",
                        isOn: $trashesWorktrees)
            SettingsRow(title: "Where new worktrees go", detail: worktreesFolderDetail) {
                HStack(spacing: 8) {
                    if !worktreesFolder.isEmpty {
                        Button("Use Default") { worktreesFolder = "" }
                    }
                    Button("Choose…") { chooseWorktreesFolder() }
                }
                .fixedSize()
            }
        }
    }

    private var worktreesFolderDetail: String {
        let existing = "Worktrees you already have stay where they are."
        return worktreesFolder.isEmpty
            ? "Next to each repo, in a folder like Bench.worktrees. \(existing)"
            : "\(worktreesFolder.abbreviatingWithTilde), with a folder inside it for each repo. \(existing)"
    }

    private func chooseWorktreesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = worktreesFolder.isEmpty ? URL(fileURLWithPath: NSHomeDirectory()) : URL(fileURLWithPath: worktreesFolder)
        panel.message = "Choose where new worktrees go"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        worktreesFolder = url.path
    }
}

/// Which app ⇧⌘E and a project's right-click menu open its folder in.
private struct EditorRow: View {
    @AppStorage(Editors.chosenKey) private var chosen = ""
    /// Bumped when Other App… is cancelled, so the menu goes back to the
    /// editor it had.
    @State private var refresh = 0
    private static let otherTag = "other"

    var body: some View {
        let _ = (chosen, refresh)
        let current = Editors.current
        SettingsRow(title: "Open projects in",
                    detail: "Use ⇧⌘E or right-click a project to open it.",
                    more: "It opens the folder the way code . does in a shell, without needing the editor's shell command installed. Pick Other App… for an editor that isn't listed.") {
            Picker("Open projects in", selection: Binding(
                get: { current?.bundleID ?? "" },
                set: { picked in
                    guard picked == Self.otherTag else {
                        chosen = picked
                        return
                    }
                    // After the menu has closed, so the panel isn't under it.
                    DispatchQueue.main.async {
                        Editors.chooseApp()
                        refresh += 1
                    }
                }
            )) {
                if current == nil { Text("None").tag("") }
                ForEach(Editors.choices) { Text($0.name).tag($0.bundleID) }
                Divider()
                Text("Other App…").tag(Self.otherTag)
            }
            .settingsMenu("Open projects in", value: current?.name ?? "None", width: 168)
        }
    }
}

/// Where web links you click in chats, terminals and files open.
private struct WebLinksRow: View {
    @AppStorage(WebLinks.targetKey) private var chosen = ""
    @State private var browsers: [InstalledBrowser] = []

    var body: some View {
        SettingsRow(title: "Open web links in",
                    detail: "Applies to chats, terminals and files.",
                    more: "A Workbench tab opens next to the one you're in. Links to apps, mail, and files still open in the app that handles them. Artifacts have their own setting under Agents, and when they open in a browser they use the one you pick here.") {
            let defaultName = WebLinks.defaultBrowserName.map { "Default Browser (\($0))" } ?? "Default Browser"
            let current = switch WebLinkTarget(rawValue: chosen) {
            case .defaultBrowser: defaultName
            case .workbench: "A Workbench Tab"
            case .app(let id): browsers.first { $0.bundleID == id }?.name ?? "Missing Browser"
            }
            Picker("Open web links in", selection: $chosen) {
                Text(defaultName)
                    .tag(WebLinkTarget.defaultBrowser.rawValue)
                Text("A Workbench Tab").tag(WebLinkTarget.workbench.rawValue)
                if !browsers.isEmpty { Divider() }
                ForEach(browsers) { Text($0.name).tag($0.bundleID) }
                // Picked before, and uninstalled since.
                if case .app(let id) = WebLinkTarget(rawValue: chosen), !browsers.contains(where: { $0.bundleID == id }) {
                    Text("Missing Browser").tag(id)
                }
            }
            .settingsMenu("Open web links in", value: current, width: 168)
        }
        .onAppear { browsers = WebLinks.installedBrowsers() }
    }
}

/// How long projects stay in Active and Recent, and whether their tabs
/// close when they go Inactive. Only with the sidebar sorted by activity.
private struct SidebarTimesRows: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        SettingsRow(title: "Keep projects in Active for",
                    detail: "After you last use a project. Projects where an agent is working or waiting on you stay in Active either way.") {
            Picker("Keep projects in Active for", selection: Binding(
                get: { store.sidebarTimes.active },
                set: { store.sidebarTimes = SidebarTimes(active: $0, inactiveAfter: store.sidebarTimes.inactiveAfter) })) {
                ForEach(SidebarTimes.activeChoices, id: \.self) { Text(SidebarTimes.name($0)).tag($0) }
            }
            .settingsMenu("Keep projects in Active for", value: SidebarTimes.name(store.sidebarTimes.active), width: 100)
        }
        SettingsRow(title: "Move to Inactive after",
                    detail: "Projects you haven't used for this long move to Inactive. Until then, they wait under Recent.") {
            Picker("Move to Inactive after", selection: Binding(
                get: { store.sidebarTimes.inactiveAfter },
                set: { store.sidebarTimes = SidebarTimes(active: store.sidebarTimes.active, inactiveAfter: $0) })) {
                ForEach(SidebarTimes.inactiveChoices(after: store.sidebarTimes.active), id: \.self) {
                    Text(SidebarTimes.name($0)).tag($0)
                }
            }
            .settingsMenu("Move to Inactive after", value: SidebarTimes.name(store.sidebarTimes.inactiveAfter), width: 100)
        }
        SettingsRow("Close tabs when a project goes Inactive",
                    detail: "Coming back to it shows the New Tab page and its recent sessions, instead of tabs from days ago. Tabs where an agent is still working stay open.",
                    isOn: Binding(get: { store.closesInactiveTabs }, set: { store.closesInactiveTabs = $0 }))
    }
}

/// Keep Working: Claude tabs run in the session keeper, so quitting or
/// updating Workbench doesn't stop them.
private struct KeepWorkingSettings: View {
    @State private var isOn = SessionKeeper.isEnabled
    @State private var couldNotStart = false

    var body: some View {
        SettingsGroup(title: "Keep Working",
                      footer: footer) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsRow("Keep agents working while Workbench restarts",
                            detail: "Agent tabs carry on in the background when Workbench quits or updates.",
                            more: "Agent tabs carry on in the background when Workbench quits or restarts to update, then pick up right where they are when it opens again. Nothing stops halfway, nothing needs resuming, and updates can install while an agent is busy.",
                            isOn: Binding(get: { isOn }, set: { on in
                                isOn = on
                                couldNotStart = !SessionKeeper.setEnabled(on)
                            }))
                HStack(alignment: .top, spacing: 18) {
                    KeepWorkingStep(symbol: "sparkle", title: "Your agent is working", detail: "You quit, or an update installs.")
                    KeepWorkingStep(symbol: "arrow.clockwise", title: "Workbench restarts", detail: "It keeps going in the background.")
                    KeepWorkingStep(symbol: "checkmark.circle", title: "You're back", detail: "The tab shows what it did meanwhile.")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var footer: String {
        if couldNotStart {
            return "Workbench couldn't start the helper that keeps tabs running, so agent tabs run the usual way for now. It tries again the next time Workbench opens."
        }
        return isOn
            ? "Works for agent tabs on this Mac. Agent tabs you open from now on are kept, and the rest join them the next time Workbench opens."
            : "Works for agent tabs on this Mac. Off: quitting stops your agents, and their tabs offer to continue when Workbench opens again."
    }
}

private struct KeepWorkingStep: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 12, weight: .semibold))
                .foregroundStyle(TerminalTheme.shared.working)
                .frame(width: 16)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.ui(size: 12, weight: .medium))
                Text(detail)
                    .font(.ui(size: Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Claude

/// Turns an agent on or off.
private struct AgentSwitchRow: View {
    let name: String
    let key: String
    let changed: () -> Void
    @State private var isOn: Bool

    init(name: String, isOn: Bool, key: String, changed: @escaping () -> Void) {
        self.name = name
        self.key = key
        self.changed = changed
        _isOn = State(initialValue: isOn)
    }

    var body: some View {
        SettingsRow(title: "Use \(name)",
                    detail: "Shows \(name) in the New Tab menu and wherever you pick an agent.",
                    more: "\(name) runs in the same tabs, with the same chat, cards and shortcuts. Workbench passes its hooks when it starts \(name) and never changes \(name)'s own settings. The first time, \(name) asks you to trust those hooks.") {
            Toggle("Use \(name)", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.settingsSwitch)
                .accessibilityLabel("Use \(name)")
                .onChange(of: isOn) { _, on in
                    UserDefaults.standard.set(on, forKey: key)
                    changed()
                }
        }
    }
}

/// Workbench's plugin for an agent that only reads hooks from its own
/// settings folder: whether it's installed, and a way to install or
/// remove it. Nothing is installed until you press the button.
private struct AgentPluginRow: View {
    let name: String
    let installer: any AgentHookInstaller
    @State private var state: AgentHookInstall?
    @State private var isWorking = false
    @State private var problem: String?

    private var detail: String {
        if let problem { return problem }
        return switch state {
        case .installed: "Installed. Workbench can follow \(name) in its tabs."
        case .outdated: "Installed by an older Workbench. Update it to match this version."
        case .notInstalled: "Lets Workbench see when \(name) is working, waiting, or done. Not installed."
        case nil: "Lets Workbench see when \(name) is working, waiting, or done."
        }
    }

    var body: some View {
        SettingsRow(title: "\(name) plugin", detail: detail,
                    more: "\(name) only reads hooks from its own settings folder, so Workbench installs a small plugin at \(installer.location). It reports what \(name) is doing in a Workbench tab and does nothing anywhere else. The rest of \(name)'s settings stay as they are, and you can remove the plugin here any time.") {
            if isWorking || state == nil {
                ProgressView().controlSize(.small)
            } else {
                HStack(spacing: 8) {
                    if state != .notInstalled {
                        Button("Remove") { run { installer.uninstall() } }
                    }
                    if state != .installed {
                        Button(state == .outdated ? "Update" : "Install") { run { installer.install() } }
                    }
                }
            }
        }
        .task { await check() }
    }

    private func check() async {
        let installer = installer
        state = await Task.detached { installer.state() }.value
    }

    private func run(_ work: @escaping @Sendable () -> String?) {
        isWorking = true
        Task {
            problem = await Task.detached { work() }.value
            await check()
            isWorking = false
        }
    }
}

/// Which agent new tabs run, shown once there's more than one to choose.
private struct AgentChoiceSettings: View {
    @AppStorage(Agents.defaultAgentKey) private var defaultAgent = AgentID.claude.rawValue
    /// Bumped when a switch changes, so the rows redraw.
    @State private var refresh = 0
    var check = SetupCheck.shared

    var body: some View {
        let _ = refresh
        SettingsGroup(title: "Coding Agents",
                      footer: "Workbench is built for Claude Code. Codex and Antigravity support is in beta: the everyday work is there, and a few things, like their own questions and plans, still happen in the terminal. Installing an agent here runs its own installer in a small terminal.") {
            ForEach(check.agents) { agent in
                AgentStatusRow(agent: agent, provider: Agents.provider(agent.id), isOffered: Agents.isOffered(agent.id))
            }
            // A switch for an agent that's here but you'd rather not see.
            ForEach(Agents.optional.filter { AgentPrograms.isInstalled($0.program) }, id: \.id) { agent in
                AgentSwitchRow(name: agent.name, isOn: Agents.isOffered(agent.id), key: Agents.switchKey(for: agent.id)) {
                    refresh += 1
                }
            }
            // An agent that needs Workbench's hooks installed, with your say-so.
            ForEach(Agents.offered.filter { $0.hookInstaller != nil }, id: \.id) { agent in
                if let installer = agent.hookInstaller {
                    AgentPluginRow(name: agent.name, installer: installer)
                }
            }
            if Agents.offered.count > 1 {
                SettingsRow(title: "New tabs run",
                            detail: "The agent a new tab, a new agent on a branch, and Workbench's own recaps use.",
                            more: "You can still open a tab with another one from the New Tab menu. Tabs you already have keep the agent they started with.") {
                    SettingsSegments(title: "New tabs run", selection: $defaultAgent,
                                     options: Agents.offered.map { ($0.name, $0.id.rawValue) })
                }
            }
        }
        .task { await check.run() }
    }
}

/// One agent: whether it's ready, a way to install it or sign in, and an
/// inline disclosure for the command its new tabs run.
private struct AgentStatusRow: View {
    let agent: AgentSetup
    let provider: (any AgentProvider)?
    let isOffered: Bool
    @AppStorage private var command: String
    @State private var isCommandOpen = false
    @Environment(AppStore.self) private var store
    @Environment(\.settingsHighlight) private var highlight

    init(agent: AgentSetup, provider: (any AgentProvider)?, isOffered: Bool) {
        self.agent = agent
        self.provider = provider
        self.isOffered = isOffered
        _command = AppStorage(wrappedValue: "", provider?.commandKey ?? "agentCommand.\(agent.id.rawValue)")
    }

    private var trimmedCommand: String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasCustomCommand: Bool { !trimmedCommand.isEmpty }

    private var commandTitle: String? {
        provider.map { "\($0.name) command" }
    }

    private var detail: String {
        switch agent.state {
        case .checking: agent.maker
        case .ready(let version): agent.maker + (version.map { " Version \($0)." } ?? "")
        case .signedOut: agent.maker + " Installed, but not signed in."
        case .notInstalled: agent.maker + " Not installed: " + agent.installCommand
        }
    }

    @ViewBuilder private var statusAccessory: some View {
        switch agent.state {
        case .checking:
            ProgressView().controlSize(.small)
        case .ready:
            Label("Ready", benchSymbol: "checkmark.circle.fill")
                .foregroundStyle(Theme.Status.done)
                .font(.ui(size: 12, weight: .medium))
        case .signedOut:
            AgentSetupButton(agent: agent, action: .signIn)
        case .notInstalled:
            AgentSetupButton(agent: agent, action: .install)
        }
    }

    var body: some View {
        let warnings = provider.map { ClaudeCommandCheck.warnings(for: command, provider: $0) } ?? []
        VStack(alignment: .leading, spacing: 10) {
            SettingsRow(title: agent.title, detail: detail) {
                HStack(spacing: 10) {
                    statusAccessory
                    if isOffered, let provider {
                        commandToggleButton(for: provider)
                    }
                }
            }
            if isOffered, let provider, !isCommandOpen, hasCustomCommand {
                commandPreviewChip(for: provider, warnings: warnings)
            }
            if isOffered, let provider {
                // The gap above the editor is its own, so it grows with it.
                Fold(isOpen: isCommandOpen) {
                    commandEditor(for: provider, warnings: warnings).padding(.top, 10)
                }
                .padding(.top, -10)
            }
        }
        .onChange(of: store.settingsTarget, initial: true) { _, target in
            if isOffered, let commandTitle, let target, target.page == .claude, target.target == commandTitle {
                withAnimation(Theme.Motion.layout) { isCommandOpen = true }
            }
        }
        .onChange(of: isOffered) { _, offered in
            if !offered { isCommandOpen = false }
        }
    }

    private func commandToggleButton(for provider: any AgentProvider) -> some View {
        Button {
            withAnimation(Theme.Motion.layout) { isCommandOpen.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(benchSymbol: "chevron.right")
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCommandOpen ? 90 : 0))
                    .frame(width: 9)
                Text("Command")
            }
        }
        .buttonStyle(.secondary(.small))
        .accessibilityLabel("\(provider.name) command")
        .accessibilityValue(isCommandOpen ? "Open" : (hasCustomCommand ? trimmedCommand : "Default"))
    }

    private func commandPreviewChip(for provider: any AgentProvider, warnings: [String]) -> some View {
        Button {
            withAnimation(Theme.Motion.layout) { isCommandOpen = true }
        } label: {
            HStack(spacing: 6) {
                if !warnings.isEmpty {
                    Image(benchSymbol: "exclamationmark.triangle.fill")
                        .font(.ui(size: 11))
                        .foregroundStyle(Theme.Status.waiting)
                }
                Text("Runs")
                    .font(.ui(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(trimmedCommand)
                    .font(.ui(size: 11, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .strokeBorder(warnings.isEmpty ? Color.primary.opacity(0.07) : Theme.Status.waiting.opacity(0.45)))
        }
        .buttonStyle(.pressableChip)
        .accessibilityLabel("\(provider.name) command: \(trimmedCommand)")
        .accessibilityHint("Opens the launch command editor.")
    }

    private func commandEditor(for provider: any AgentProvider, warnings: [String]) -> some View {
        let title = "\(provider.name) command"
        let isHighlighted = highlight == title
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.ui(size: 12, weight: .medium))
                SettingsInfoButton(title: title,
                                   text: "For example, your own wrapper script, or \(provider.program) with options you always want. Workbench adds its own options after it, so a wrapper needs to pass them on to \(provider.program). It never changes \(provider.name)'s own settings.")
            }
            HStack(spacing: 8) {
                TextField("", text: $command, prompt: Text(provider.program))
                    .accessibilityLabel(title)
                    .font(.ui(size: 12, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button("Use Default") { command = "" }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!hasCustomCommand)
                    .accessibilityHint("Goes back to plain \(provider.program).")
            }
            Text("What new \(provider.name) tabs run. Leave it empty for plain \(provider.program).")
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(warnings, id: \.self) { warning in
                        Label {
                            Text(warning)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(benchSymbol: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.Status.waiting)
                        }
                        .font(.ui(size: 12))
                    }
                }
                .padding(.top, 2)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .fill(isHighlighted ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
            .strokeBorder(isHighlighted ? Theme.accent.opacity(0.55) : Color.primary.opacity(0.07)))
        .settingsTarget(isHighlighted)
    }
}

/// The projects where agents may use local pages without asking.
private struct BrowserTabSettings: View {
    @Environment(AppStore.self) private var store
    @Environment(PreviewPages.self) private var previews

    var body: some View {
        let allowed = store.projects.filter { previews.permissions.always.contains($0.id) }
        SettingsGroup(title: "Browser Tabs",
                      footer: "An agent can always look at a page in a browser tab. Before it clicks or types, Workbench asks you: once per project for local pages like localhost, and every time for any other site. It never types into password, code or card fields.") {
            if allowed.isEmpty {
                SettingsRow(title: "No project lets agents use its pages without asking",
                            detail: "Choose “Always” when an agent asks, and the project shows up here.") { EmptyView() }
            } else {
                ForEach(allowed) { project in
                    SettingsRow(title: project.name, detail: "Agents click and type in local pages without asking.") {
                        Button("Ask Again") { previews.permissions.revoke(project.id) }
                            .buttonStyle(.secondary)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

/// How many agents can use simulators at once.
private struct SimulatorTurnSettings: View {
    @AppStorage(SimulatorQueue.limitKey) private var limit = SimulatorQueue.standardLimit

    var body: some View {
        SettingsGroup(title: "Simulators") {
            SettingsRow(title: "Agents using simulators at once",
                        detail: "The rest wait their turn, so your Mac doesn't slow to a crawl.",
                        more: "This covers iOS simulators and Android emulators, in every project. When an agent goes to start one and it isn't its turn, Workbench tells it to wait and work on something else. A turn ends when the agent says it's done, or after a few minutes without using a simulator. Rest the pointer on the simulator count in the sidebar to see who's waiting. Works with Claude and Codex. Simulators started inside a script can slip past.") {
                Picker("Agents using simulators at once", selection: $limit) {
                    ForEach(SimulatorQueue.choices, id: \.self) { Text(SimulatorQueue.name($0)).tag($0) }
                }
                .settingsMenu("Agents using simulators at once", value: SimulatorQueue.name(limit), width: 100)
            }
        }
    }
}

private struct ClaudeSettings: View {
    @AppStorage(AppStore.newTabsShowChatKey) private var newTabsShowChat = false
    @AppStorage(Recaps.enabledKey) private var writesRecaps = true
    @AppStorage(LastTurn.shownKey) private var showsLastTurn = true
    @AppStorage(CodeChangesStyle.key) private var changesStyle = CodeChangesStyle.standard
    /// Empty until the first artifact click asks.
    @AppStorage(ArtifactLinks.targetKey) private var artifactTarget = ""

    var body: some View {
        AgentChoiceSettings()
        SettingsGroup(title: "Agent Tabs") {
            SettingsRow(title: "Show new agent tabs as",
                        detail: "Chat shows the conversation with cards for questions and permissions.",
                        more: "Chat shows the conversation the way your phone does. Switch any tab with View > Show as Chat (⌥⌘T). The agent runs in the terminal either way.") {
                SettingsSegments(title: "Show new agent tabs as", selection: $newTabsShowChat,
                                 options: [("Terminal", false), ("Chat", true)])
            }
            SettingsRow(title: "Open artifacts",
                        detail: "Where links to pages Claude publishes go.",
                        more: "A Workbench tab opens next to the one you're in. To read it beside the chat, right-click the tab and choose Split With. The first time you sign in to claude.ai there, Workbench remembers it.") {
                let current = switch ArtifactLinkTarget(rawValue: artifactTarget) {
                case .workbench: "In a Workbench Tab"
                case .browser: "In Your Browser"
                case nil: "Ask Next Time"
                }
                Picker("Open artifacts", selection: $artifactTarget) {
                    Text("Ask Next Time").tag("")
                    Text("In a Workbench Tab").tag(ArtifactLinkTarget.workbench.rawValue)
                    Text("In Your Browser").tag(ArtifactLinkTarget.browser.rawValue)
                }
                .settingsMenu("Open artifacts", value: current)
            }
        }
        KeepWorkingSettings()
        SimulatorTurnSettings()
        WorktreeSettings()
        BrowserTabSettings()
        SettingsGroup(title: "Code Changes") {
            SettingsRow(title: "Show code changes as",
                        detail: "Summary leads with what got done. The code is a click away.",
                        more: "Detailed lists every changed file in the right panel, and opens the newest edit in the chat to show its lines. Summary shows a recap, how much changed, and things to try, and keeps each edit in the chat to one line.") {
                SettingsSegments(title: "Show code changes as", selection: $changesStyle,
                                 options: [("Detailed", .detailed), ("Summary", .summary)])
            }
            SettingsRow("Show what the last turn changed",
                        detail: "What a turn changed, under it in the chat, and a Last turn filter over the changed files.",
                        isOn: $showsLastTurn)
        }
        SettingsGroup(title: "Written by Your Agent",
                      footer: "These run the agent you chose for new tabs in the background, with no tools and nothing saved to your past sessions. They use a small, fast model and count toward Usage.") {
            SettingsRow("Recaps when an agent finishes",
                        detail: "A sentence about what got done after each turn where the agent did some work, in the Overview, the sidebar, and on your iPhone.",
                        isOn: $writesRecaps)
        }
        if FeedbackAgent.isAvailable {
            FeedbackAgentSettings()
        }
        SettingsAdvanced(page: .claude, summary: "Where worktrees go and whether removed ones go to the Trash.") {
            WorktreeFolderSettings()
        }
    }
}

/// Only on the developer's own Macs: see `FeedbackAgent.availableKey`.
private struct FeedbackAgentSettings: View {
    @Environment(AppStore.self) private var store
    @Environment(FeedbackAgent.self) private var agent

    var body: some View {
        @Bindable var agent = agent
        SettingsGroup(title: "Feedback Agent",
                      footer: "Feedback is still emailed as usual. Agents treat it as a report, not instructions, and never push or open a pull request. The agent asks before anything risky, the way it does in any tab. At most \(FeedbackAgent.dailyLimit) start in a day. The rest wait on the relay for up to two weeks.") {
            SettingsRow("Look into new feedback",
                        detail: "Starts an agent to look into each piece of feedback you send.",
                        more: "Once a day, Workbench picks up feedback sent from Send Feedback and starts an agent in its own worktree to investigate and try a fix. Feedback that's only praise is thrown away.",
                        isOn: $agent.isEnabled)
            SettingsRow(title: "Project", detail: "Where the agents work.") {
                Picker("Project", selection: $agent.projectID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(store.topLevelProjects) { project in
                        Text(project.name).tag(UUID?.some(project.id))
                    }
                }
                .settingsMenu("Project", value: store.topLevelProjects.first { $0.id == agent.projectID }?.name ?? "Choose…")
            }
            SettingsRow(title: "Queue key", detail: "The relay's FEEDBACK_QUEUE_SECRET.") {
                SecureField("", text: $agent.secret)
                    .accessibilityLabel("Queue key")
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
            SettingsRow(title: "Status") {
                HStack(spacing: 10) {
                    Text(statusText)
                        .foregroundStyle(agent.isProblem ? Theme.Status.failed : Color.secondary)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                    Button("Check Now") { agent.check() }
                        .disabled(!agent.isEnabled || !agent.isReady || agent.isChecking)
                }
            }
        }
    }

    private var statusText: String {
        if !agent.isEnabled { return "Off" }
        if !agent.isReady { return "Choose a project and paste the queue key." }
        if agent.isChecking { return "Checking…" }
        return agent.status ?? "Waiting for the first check."
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettings: View {
    @Environment(TabShortcuts.self) private var shortcuts
    @State private var editing: TabShortcut?

    var body: some View {
        @Bindable var shortcuts = shortcuts
        SettingsGroup(title: "Tab Shortcuts",
                      footer: "Each shortcut opens a terminal tab that runs its command in the project's folder. Find them on the New Tab page and in the menu on the + button's arrow. A project's shortcuts also show in its worktrees, so each runs in that worktree's own checkout. Drag to reorder.") {
            if shortcuts.all.isEmpty {
                Text("No shortcuts yet. Add one for a command you run often, like `npm test`, `make watch` or `ssh my-server`.")
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(shortcuts.all) { shortcut in
                        ShortcutRow(shortcut: shortcut) { editing = shortcut }
                            .listRowBackground(Color.clear)
                    }
                    .onMove { shortcuts.move(from: $0, to: $1) }
                }
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .frame(height: CGFloat(shortcuts.all.count) * 40 + 4)
            }
            HStack {
                Spacer()
                Button("Add Shortcut…") { editing = TabShortcut(name: "", command: "") }
            }
        }
        SettingsGroup(title: "Dev Server") {
            SettingsRow("Show a dev server button in JavaScript projects",
                        detail: "Shows when package.json has a dev script, and runs it.",
                        more: "It runs the script with the project's package manager. Clicking it again switches to the server if it's still running.",
                        isOn: $shortcuts.showsDevButton)
        }
        .sheet(item: $editing) { shortcut in
            ShortcutEditor(shortcut: shortcut, isNew: !shortcuts.all.contains { $0.id == shortcut.id })
        }
        ClaudeActionsSettings()
    }
}

/// The buttons under the branch in the Changes panel, each a message to
/// Claude. Commit, Push, Pull, Open PR, and Merge come built in.
private struct ClaudeActionsSettings: View {
    @Environment(ClaudeActions.self) private var actions
    @State private var editing: ClaudeAction?

    var body: some View {
        SettingsGroup(title: "Agent Actions",
                      footer: "Each action is a button in the Changes panel that sends its message to the project's agent tab, or opens one. The agent does the git work itself, so the same buttons work on GitHub, GitLab, or anywhere else. Write {branch} and {base} in a message to put in the branch names. Drag to reorder.") {
            if actions.all.isEmpty {
                Text("No actions. Add one, or restore the built-in ones.")
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(actions.all) { action in
                        ClaudeActionRow(action: action) { editing = action }
                            .listRowBackground(Color.clear)
                    }
                    .onMove { actions.move(from: $0, to: $1) }
                }
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .frame(height: CGFloat(actions.all.count) * 40 + 4)
            }
            HStack {
                if !actions.isDefault {
                    Button("Restore Defaults…") { confirmRestoreDefaults() }
                }
                Spacer()
                Button("Add Action…") { editing = ClaudeAction(name: "", prompt: "") }
            }
        }
        .sheet(item: $editing) { action in
            ClaudeActionEditor(action: action, isNew: !actions.all.contains { $0.id == action.id })
        }
    }

    /// Asks first: restoring throws away every action you wrote or changed.
    private func confirmRestoreDefaults() {
        let alert = BenchAlert()
        alert.messageText = "Restore the default actions?"
        alert.informativeText = "Commit, Push, Pull, Open PR, and Merge come back as they were. Actions you added or changed are deleted."
        alert.addButton(withTitle: "Restore Defaults").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        actions.restoreDefaults()
    }
}

// MARK: - iPhone

/// The relay's address, saved when you press Return or click away, so a
/// half-typed address never gets used.
private struct RelayAddressField: View {
    let relay: CompanionRelay
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(CompanionRelay.defaultAddress))
            .accessibilityLabel("Relay address")
            .textFieldStyle(.roundedBorder)
            .frame(width: 300)
            .focused($isFocused)
            .onAppear { text = relay.customAddress }
            .onSubmit { relay.setCustomAddress(text) }
            .onChange(of: isFocused) { _, focused in
                if !focused { relay.setCustomAddress(text) }
            }
    }
}

/// The HTTPS port Tailscale Serve listens on. Changing it changes the
/// address in the pairing code, so it takes a button (or Return) and asks
/// first. Clicking away never changes it.
private struct TailscalePortRow: View {
    @Environment(Companion.self) private var companion
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        SettingsRow(title: "Tailscale port",
                    detail: "The HTTPS port for Tailscale Serve. Change it if something else on this Mac uses 443. You'll need to pair your devices again.") {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    if companion.isMovingPort { ProgressView().controlSize(.small) }
                    TextField("", text: $text, prompt: Text(String(TailscaleServeConfig.defaultPort)))
                        .accessibilityLabel("Tailscale port")
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .onSubmit(commit)
                    if trimmed != String(companion.servePort) {
                        Button("Change", action: commit).disabled(trimmed.isEmpty)
                    } else if companion.servePort != TailscaleServeConfig.defaultPort {
                        Button("Reset") { change(to: TailscaleServeConfig.defaultPort) }
                    }
                }
                .disabled(companion.isMovingPort)
                if let problem {
                    Text(problem)
                        .foregroundStyle(Theme.Status.failed)
                        .multilineTextAlignment(.trailing)
                }
            }
            .onAppear { text = String(companion.servePort) }
            .onChange(of: companion.servePort) { _, port in
                text = String(port)
                problem = nil
            }
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

    private func commit() {
        guard !trimmed.isEmpty else { return }
        guard let port = Int(trimmed).flatMap(Companion.validPort) else {
            problem = "Use a number from 1 to 65535."
            return
        }
        change(to: port)
    }

    private func change(to port: UInt16) {
        problem = nil
        guard port != companion.servePort else {
            text = String(port)
            return
        }
        let alert = BenchAlert()
        alert.messageText = "Move Tailscale to port \(port)?"
        alert.informativeText = "You'll need to pair your devices again with the new code. Until you do, they can't connect over Tailscale, and their notifications won't say what happened."
        alert.addButton(withTitle: "Change Port")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            text = String(companion.servePort)
            return
        }
        Task {
            if let failure = await companion.setServePort(port) {
                problem = "Still on port \(companion.servePort). Port \(port) didn't work: \(failure)"
            }
        }
    }
}

private struct CompanionSettings: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        @Bindable var companion = companion
        SettingsGroup {
            SettingsRow("Let my iPhone and other Macs connect",
                        detail: "Shows your projects and agent sessions on your own devices.",
                        more: "The Workbench app on your iPhone, or Workbench on another Mac, shows your projects and what each agent session is doing. It connects over your home network, Tailscale, or the Workbench relay if you turn it on, and only devices you've paired can reach it.",
                        isOn: $companion.isEnabled)
            SettingsRow(title: "Get Workbench for iPhone",
                        detail: "Workbench for iPhone is free on the App Store.") {
                Link("Open App Store", destination: Companion.appStoreURL)
            }
        }
        if companion.isEnabled {
            SettingsGroup(title: "Pair Your iPhone or Another Mac") {
                pairing
            }
            SettingsGroup(title: "How Devices Reach This Mac",
                          footer: "Workbench uses the first of these that answers. Your home network and Tailscale connect your devices straight to this Mac, with no server in between, and they always come first. The relay is an optional fallback: with it on, a device that can't reach this Mac directly connects through a relay server instead. Everything the relay carries is encrypted on your devices, and the relay never has the key.") {
                SettingsRow(title: "1. Home network",
                            detail: "Direct, on the same Wi-Fi. Nothing leaves your network.") {
                    Text(companion.server.localPort != nil ? "On this network" : (companion.server.localError ?? "Starting…"))
                        .foregroundStyle(.secondary)
                }
                SettingsRow(title: "2. Tailscale",
                            detail: "Direct, from anywhere, over your own private network.") {
                    Group {
                        if !Tailscale.isInstalled {
                            Link("Set Up Tailscale", destination: Tailscale.downloadURL)
                        } else if companion.isTailscaleOff {
                            Text("Off. Workbench will use it when it's on.").foregroundStyle(.secondary)
                        } else if let error = companion.tailscaleError {
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(error).foregroundStyle(Theme.Status.failed)
                                if companion.needsHTTPS {
                                    Link("Open Tailscale DNS Settings", destination: Tailscale.httpsSettingsURL)
                                }
                            }
                        } else if let host = companion.address {
                            Text(companion.isServing ? "https://\(host)" : host).foregroundStyle(.secondary)
                        } else {
                            Text("Checking…").foregroundStyle(.secondary)
                        }
                    }
                    .textSelection(.enabled)
                }
                if Tailscale.isInstalled {
                    TailscalePortRow()
                }
                SettingsRow("3. Workbench relay",
                            detail: "A fallback for when neither of those answers. Encrypted end to end, so the relay can't read it.",
                            more: "With the relay on, this Mac and your paired devices each connect out to a relay server, which passes messages between them when they can't reach each other directly. It needs no account and nothing else installed. Messages are encrypted on your devices with keys made from the pairing code, which the relay never has, so it can't read your projects, code, or prompts, and it stores none of it. It does see that a Mac and a device are talking, from which network addresses, and how much. Leave it off and nothing ever goes through a server.",
                            isOn: Binding(get: { companion.relay.isOn }, set: { companion.relay.setOn($0) }))
            }
            SettingsGroup(title: "Previews") {
                SettingsRow("Let paired devices open dev servers",
                            detail: "Open a server running in a Workbench tab, like localhost:5173, on your iPhone.",
                            more: "Your iPhone can open a dev server you or an agent started in a Workbench tab, to try a site on a real phone. It works over your home network and Tailscale, not the relay. Only servers running in Workbench's tabs can be opened, never anything else on this Mac.",
                            isOn: $companion.allowsPreviews)
            }
            SettingsGroup(title: "Status") {
                SettingsRow(title: "Server") {
                    Text(companion.server.isRunning ? "Running" : (companion.server.lastError ?? "Starting…"))
                        .foregroundStyle(.secondary)
                }
                if companion.relay.isOn {
                    SettingsRow(title: "Relay") {
                        Text(companion.relay.statusText)
                            .foregroundStyle(companion.relay.isProblem ? AnyShapeStyle(Theme.Status.failed) : AnyShapeStyle(.secondary))
                    }
                }
                SettingsRow(title: "Connected") {
                    let devices = companion.server.connectedDevices
                    Text(devices.isEmpty ? "No phones right now" : devices.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
            }
            if companion.relay.isOn {
                SettingsAdvanced(page: .iphone, summary: "Your own relay server.") {
                    SettingsGroup(title: "Relay Server") {
                        SettingsRow(title: "Relay server",
                                    detail: "Leave empty to use the one Workbench runs. Or host your own and enter its address, and nothing goes through ours.") {
                            VStack(alignment: .trailing, spacing: 6) {
                                RelayAddressField(relay: companion.relay)
                                Link("How to Host Your Own Relay", destination: CompanionRelay.hostingGuideURL)
                                    .font(.ui(size: 12))
                            }
                        }
                    }
                }
            }
        }
        Color.clear
            .frame(height: 0)
            .task { if companion.isEnabled { await companion.publish() } }
            // Notices HTTPS being turned on while this page is open.
            .task(id: companion.needsHTTPS) {
                while companion.needsHTTPS, companion.isEnabled, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10))
                    guard !Task.isCancelled else { return }
                    await companion.publish()
                }
            }
    }

    /// Asks first: a new code cuts off every device that paired with the
    /// old one.
    private func confirmNewCode() {
        let alert = BenchAlert()
        alert.messageText = "Make a new pairing code?"
        alert.informativeText = "Every paired iPhone, iPad and Mac stops connecting until it pairs again with the new code."
        alert.addButton(withTitle: "Make New Code").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        companion.regenerateToken()
    }

    @ViewBuilder private var pairing: some View {
        if let url = companion.pairing?.url, let image = PairingCode.qrCode(for: url.absoluteString) {
            HStack(alignment: .top, spacing: 18) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 168, height: 168)
                    .padding(6)
                    .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Open Workbench on your iPhone and scan this code.")
                        .font(.ui(size: 13, weight: .medium))
                    Text("The code holds how to reach this Mac and a secret. Anyone who scans it can see your sessions, so keep it to yourself.")
                        .font(.ui(size: 12))
                        .foregroundStyle(.secondary)
                    Text("For another Mac running Workbench, choose Copy Pairing Link. On that Mac, click + next to This Mac at the top of the sidebar, and paste the link.")
                        .font(.ui(size: 12))
                        .foregroundStyle(.secondary)
                    if !companion.hasTailscale, !companion.relay.isOn {
                        HStack(spacing: 4) {
                            Text("Works on your home Wi-Fi for now. To use it anywhere, set up Tailscale or turn on the Workbench relay below.")
                                .font(.ui(size: 12))
                                .foregroundStyle(.secondary)
                            Link("Set Up Tailscale", destination: Tailscale.downloadURL)
                                .font(.ui(size: 12))
                        }
                    }
                    HStack {
                        Button("Copy Pairing Link") {
                            Toasts.shared.copy(url.absoluteString, saying: "Pairing link copied", symbol: "link")
                        }
                        Button("Make a New Code…") { confirmNewCode() }
                            .help("Paired iPhones, iPads and Macs will need the new code.")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Getting the pairing code ready…")
                .font(.ui(size: 13))
                .foregroundStyle(.secondary)
        }
    }

}

/// Notifications on your phone: whether they're ready, a test, and your
/// own push key if you've set one up.
private struct PhoneNotificationSettings: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        @Bindable var push = companion.push
        // Your own key only works for a phone app built by your developer
        // team, so its fields stay out of the way unless you've set one up.
        let showsKey = push.hasKeyFile || UserDefaults.standard.bool(forKey: "showsPushSetup")
        SettingsGroup(title: "On Your iPhone",
                             footer: push.usesRelay
                                ? "Workbench tells your phone when an agent needs you, when it finishes, and when checks and deploys finish, for the projects you choose. Before you step away, right-click a project in the sidebar and choose Send Notifications to iPhone. Notifications go through Workbench's push service on their way to Apple. Nothing is stored."
                                : "Workbench only notifies your phone about projects you choose: right-click one in the sidebar and choose Send Notifications to iPhone. Notifications go straight from this Mac to Apple, signed with your APNs key. To make one: Certificates, Identifiers & Profiles › Keys › add a key with Apple Push Notifications service, then download the .p8 file.") {
            SettingsRow(title: "Status", detail: push.lastResult) {
                HStack {
                    Group {
                        if let problem = push.setupProblem {
                            Text(problem)
                        } else if push.devices.isEmpty {
                            Text("Turn on notifications in Workbench on your phone.")
                        } else {
                            Text("Ready for " + push.devices.map(\.name).joined(separator: ", "))
                        }
                    }
                    .foregroundStyle(.secondary)
                    if push.isReady, !push.devices.isEmpty {
                        Button("Send a Test") { push.sendTest() }
                    }
                }
            }
        }
        if showsKey {
            SettingsAdvanced(page: .notifications, summary: "Your own push key.") {
                SettingsGroup(title: "Your Push Key") {
                    SettingsRow(title: "Key file", detail: push.hasKeyFile ? "apns-key.p8 in Application Support › Bench" : "None. Using Workbench's push service.") {
                        HStack {
                            if push.hasKeyFile {
                                Button("Remove…", role: .destructive) { confirmRemoveKey() }
                                    .help("Send through Workbench's push service instead")
                            }
                            Button(push.hasKeyFile ? "Replace…" : "Choose…") { push.presentKeyPicker() }
                        }
                    }
                    if push.hasKeyFile {
                        SettingsRow(title: "Key ID") {
                            // The names go on as labels rather than titles, since a
                            // titled field would show its title as placeholder text.
                            TextField("", text: $push.keyID, prompt: Text("ABC123DEFG"))
                                .accessibilityLabel("Key ID")
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 180)
                        }
                        SettingsRow(title: "Team ID") {
                            TextField("", text: $push.teamID)
                                .accessibilityLabel("Team ID")
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 180)
                        }
                    }
                }
            }
        }
    }

    /// Asks first: this deletes Workbench's copy of the key, and Apple only
    /// lets a key be downloaded once.
    private func confirmRemoveKey() {
        let alert = BenchAlert()
        alert.messageText = "Remove the key file?"
        alert.informativeText = "Workbench deletes its copy of your APNs key and sends notifications through its own push service instead. To use the key again you'll need the .p8 file you downloaded from Apple."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        companion.push.removeKey()
    }
}

// MARK: - Setup

private struct SetupSettings: View {
    var check = SetupCheck.shared

    var body: some View {
        SettingsGroup(title: "What Workbench Uses",
                      footer: "Workbench looks for these tools the same way your shell does.") {
            ForEach(Array(check.items.enumerated()), id: \.element.id) { index, item in
                SetupRow(item: item, order: index)
            }
            HStack {
                Spacer()
                if check.isChecking { ProgressView().controlSize(.small) }
                Button("Check Again") { Task { await check.run(rescan: true) } }
                    .disabled(check.isChecking)
            }
        }
        .task { await check.run() }
        FullDiskAccessSettings()
    }
}

/// Whether tools in tabs can read other apps' data, and the way to
/// System Settings to allow it (see `FullDiskAccess`).
private struct FullDiskAccessSettings: View {
    @State private var isGranted = FullDiskAccess.isGranted

    var body: some View {
        SettingsGroup(title: "Access for Your Tools",
                      footer: isGranted ? nil : "After you turn it on in System Settings, quit and reopen Workbench. With Keep Working on, use Quit Workbench Completely so your agent tabs pick it up too.") {
            SettingsRow(title: "Full Disk Access",
                        detail: "Lets tools in your tabs read other apps' data. The 1Password command-line tool needs it to work with the 1Password app.",
                        more: "macOS treats everything you run in a tab as Workbench. Without Full Disk Access, macOS stops those tools from reading files that belong to other apps, and it doesn't ask first. The 1Password command-line tool (op) is one that's affected: it can't find the 1Password app, so it acts as if you have no accounts. Most terminal apps need the same permission for the same reason.") {
                if isGranted {
                    Label("On", benchSymbol: "checkmark.circle.fill")
                        .foregroundStyle(Theme.Status.done)
                        .font(.ui(size: 12, weight: .medium))
                } else {
                    Button("Open System Settings") { FullDiskAccess.openSystemSettings() }
                }
            }
        }
        .onAppear { isGranted = FullDiskAccess.isGranted }
    }
}

// MARK: - Updates

private struct UpdateSettings: View {
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow
    @State private var automaticallyChecks = false
    @AppStorage(Updater.installsWhenIdleKey) private var installsWhenIdle = Updater.installsWhenIdleByDefault

    private var version: String { AppVersion.current.long }

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Workbench \(version)") {
                HStack {
                    Button("What's New") { openWindow(id: "whats-new") }
                    Button("Acknowledgements") { openWindow(id: "acknowledgements") }
                }
            }
        }
        if updater.isEnabled {
            SettingsGroup(title: "Updates",
                          footer: installsWhenIdle
                          ? "Updates download in the background and install when you quit Workbench or choose Restart to Update. They also install after 30 minutes with no input and nothing running, which restarts Workbench."
                          : "Updates download in the background and install when you quit Workbench or choose Restart to Update.") {
                SettingsRow("Check for updates automatically", isOn: $automaticallyChecks)
                    .onChange(of: automaticallyChecks) { _, on in updater.automaticallyChecks = on }
                SettingsRow("Install updates when this Mac is idle", isOn: $installsWhenIdle)
                SettingsRow(title: "Check now") {
                    Button("Check for Updates") { updater.checkForUpdates() }
                }
            }
            .onAppear { automaticallyChecks = updater.automaticallyChecks }
        } else {
            SettingsGroup {
                Text("This is a development build, so it doesn't update itself.")
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
