import Foundation

/// One thing Settings' search can find: a row, or a group of them.
struct SettingsEntry: Identifiable, Hashable {
    let page: SettingsSection
    /// What the result says. For most entries it's also the row's or the
    /// group's title on the page, which is how the page finds it.
    let title: String
    /// Other words people might type for it.
    var keywords = ""
    /// The title to scroll to when it isn't `title`. Empty opens the page
    /// at the top.
    var anchor: String?
    /// Folded into the page's Advanced section, which opens for it.
    var isAdvanced = false

    var id: String { page.rawValue + "/" + title }

    /// The row or group the page scrolls to and marks.
    var target: String { anchor ?? title }
}

/// Every setting by name, for the search field at the top of Settings.
///
/// The titles are written out here because the pages are views, with
/// nothing to ask for their rows. A title that drifts from its row still
/// opens the right page: it just doesn't scroll to the row. When you add,
/// rename or move a setting, change it here too.
enum SettingsIndex {
    static let entries: [SettingsEntry] = [
        // General
        .init(page: .general, title: "Open projects in", keywords: "editor xcode vs code cursor zed app"),
        .init(page: .general, title: "Open web links in", keywords: "browser safari chrome firefox arc default links tab url"),
        .init(page: .general, title: "Share anonymous usage data", keywords: "privacy analytics crash reports telemetry"),
        .init(page: .general, title: "Export Settings", keywords: "move another mac backup transfer save"),
        .init(page: .general, title: "Import Settings", keywords: "move another mac restore transfer"),

        // Appearance
        .init(page: .appearance, title: "Appearance", keywords: "light dark mode colors"),
        .init(page: .appearance, title: "Theme", keywords: "colors terminal ghostty palette"),
        .init(page: .appearance, title: "Focused pane", keywords: "ring split color accent"),
        .init(page: .appearance, title: "Animations", keywords: "motion reduce calm still sparkle energy battery"),
        .init(page: .appearance, title: "App Icon", keywords: "dock"),
        .init(page: .appearance, title: "Text size", keywords: "font bigger smaller zoom interface chat"),
        .init(page: .appearance, title: "Font", keywords: "chat typeface messages"),
        .init(page: .appearance, title: "Code font", keywords: "monospace typeface"),

        // Sidebar & Menu Bar
        SidebarItem.settingsEntry,
        .init(page: .sidebar, title: "Group projects", keywords: "sort activity custom groups pinned"),
        .init(page: .sidebar, title: "Keep projects in Active for", keywords: "recent sort time"),
        .init(page: .sidebar, title: "Move to Inactive after", keywords: "recent sort time"),
        .init(page: .sidebar, title: "Close tabs when a project goes Inactive", keywords: "memory tidy"),
        .init(page: .sidebar, title: "Show CPU and memory in the sidebar", keywords: "mac activity rings load meters"),
        .init(page: .sidebar, title: "Show running simulators in the sidebar", keywords: "xcode ios simulator count android emulator"),
        .init(page: .sidebar, title: "Show plan usage in the sidebar", keywords: "claude limits rings weekly 5-hour meters"),
        .init(page: .sidebar, title: "Mark how far into each window you are", keywords: "pace tick plan usage"),
        .init(page: .sidebar, title: "Usage and costs", keywords: "tokens spend price api money"),
        .init(page: .sidebar, title: "Show Workbench in the menu bar", keywords: "icon status item"),
        .init(page: .sidebar, title: "Show sessions as a Live Activity", keywords: "menu bar dynamic island"),

        // Notifications
        .init(page: .notifications, title: "Play a sound when an agent finishes or needs you", keywords: "sounds chime alert audio"),
        .init(page: .notifications, title: "Notifications on your iPhone", keywords: "push phone alerts test", anchor: "On Your iPhone"),
        .init(page: .notifications, title: "Your push key", keywords: "apns p8 key id team id", anchor: "Your Push Key", isAdvanced: true),

        // Agents
        .init(page: .claude, title: "Coding Agents", keywords: "claude code codex antigravity agy install sign in version"),
        .init(page: .claude, title: "Use Codex", keywords: "openai agent switch"),
        .init(page: .claude, title: "Use Antigravity", keywords: "google gemini agy agent switch"),
        .init(page: .claude, title: "New tabs run", keywords: "default agent claude codex antigravity"),
        .init(page: .claude, title: "Claude command", keywords: "default launch startup session wrapper script flags permission mode custom"),
        .init(page: .claude, title: "Codex command", keywords: "default launch startup session wrapper script flags custom"),
        .init(page: .claude, title: "Antigravity command", keywords: "agy default launch startup session wrapper script flags custom"),
        .init(page: .claude, title: "Show new agent tabs as", keywords: "chat terminal view"),
        .init(page: .claude, title: "Open artifacts", keywords: "links browser tab pages claude.ai"),
        .init(page: .claude, title: "Browser Tabs", keywords: "agent page web click type permission allow always ask localhost site"),
        .init(page: .claude, title: "Keep agents working while Workbench restarts", keywords: "keep working quit update background sessions"),
        .init(page: .claude, title: "Agents using simulators at once", keywords: "ios android emulator queue wait turns limit slow performance"),
        .init(page: .claude, title: "Clean up merged agents automatically", keywords: "worktree branch delete merged"),
        .init(page: .claude, title: "Show code changes as", keywords: "summary detailed diff files lines hide code panel"),
        .init(page: .claude, title: "Show what the last turn changed", keywords: "files diff review chat"),
        .init(page: .claude, title: "Recaps when an agent finishes", keywords: "summary written background"),
        .init(page: .claude, title: "Move removed worktrees to the Trash", keywords: "delete folder keep", isAdvanced: true),
        .init(page: .claude, title: "Where new worktrees go", keywords: "folder location path", isAdvanced: true),

        // Accounts
        .init(page: .accounts, title: "Claude accounts", keywords: "sign in add account work personal plan", anchor: "Claude Code"),
        .init(page: .accounts, title: "Codex accounts", keywords: "sign in add account openai", anchor: "Codex"),
        .init(page: .accounts, title: "Accounts for each project", keywords: "work personal per project", anchor: "Projects"),
        .init(page: .accounts, title: "Look for accounts on this Mac", keywords: "claude_config_dir scan find", isAdvanced: true),
        .init(page: .accounts, title: "Add a folder yourself", keywords: "claude_config_dir account", isAdvanced: true),

        // Integrations
        .init(page: .integrations, title: "GitHub", keywords: "gh cli issues pull requests prs review connect sign in"),
        .init(page: .integrations, title: "Linear", keywords: "api key tickets issues connect"),

        // Shortcuts
        .init(page: .shortcuts, title: "Tab Shortcuts", keywords: "commands terminal npm make ssh new tab"),
        .init(page: .shortcuts, title: "Show a dev server button in JavaScript projects", keywords: "npm run dev package.json"),
        .init(page: .shortcuts, title: "Agent Actions", keywords: "commit push pull open pr merge buttons changes panel message"),

        // Dictation
        .init(page: .dictation, title: "Dictate messages", keywords: "voice speech talk microphone"),
        .init(page: .dictation, title: "Key to hold", keywords: "dictation push to talk hotkey"),
        .init(page: .dictation, title: "Speech model", keywords: "parakeet download dictation"),
        .init(page: .dictation, title: "Fix technical terms", keywords: "dictation cleanup apple intelligence"),

        // Remote Access
        .init(page: .iphone, title: "Let my iPhone and other Macs connect", keywords: "remote phone ipad companion"),
        .init(page: .iphone, title: "Get Workbench for iPhone", keywords: "app store download"),
        .init(page: .iphone, title: "Pair Your iPhone or Another Mac", keywords: "qr code pairing link scan"),
        .init(page: .iphone, title: "1. Home network", keywords: "wifi local lan"),
        .init(page: .iphone, title: "2. Tailscale", keywords: "vpn anywhere https"),
        .init(page: .iphone, title: "Tailscale port", keywords: "serve https 443 8443 listen custom"),
        .init(page: .iphone, title: "3. Workbench relay", keywords: "server fallback encrypted"),
        .init(page: .iphone, title: "Let paired devices open dev servers", keywords: "preview localhost browser port website"),
        .init(page: .iphone, title: "Connected devices", keywords: "status server running", anchor: "Status"),
        .init(page: .iphone, title: "Relay server", keywords: "self host own address", isAdvanced: true),

        // Setup & Updates
        .init(page: .setup, title: "What's New", keywords: "version release notes acknowledgements about", anchor: ""),
        .init(page: .setup, title: "Check for updates automatically", keywords: "update"),
        .init(page: .setup, title: "Install updates when this Mac is idle", keywords: "update restart"),
        .init(page: .setup, title: "Check now", keywords: "check for updates"),
        .init(page: .setup, title: "What Workbench Uses", keywords: "tools git gh github install setup check"),
        .init(page: .setup, title: "Full Disk Access", keywords: "permission 1password op privacy security"),
    ]

    /// The entries that have every word of `query` somewhere in their
    /// title, their page's name or their keywords: titles that start with
    /// what was typed first, then other titles, then the rest.
    static func search(_ query: String) -> [SettingsEntry] {
        let words = fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")
        var ranked: [(rank: Int, order: Int, entry: SettingsEntry)] = []
        for (order, entry) in entries.enumerated() {
            let title = fold(entry.title)
            let all = title + " " + fold(entry.page.title) + " " + fold(entry.keywords)
            guard words.allSatisfy(all.contains) else { continue }
            let rank: Int
            if title.hasPrefix(whole) {
                rank = 0
            } else if title.split(separator: " ").contains(where: { $0.hasPrefix(words[0]) }), words.allSatisfy(title.contains) {
                rank = 1
            } else if words.allSatisfy(title.contains) {
                rank = 2
            } else {
                rank = 3
            }
            ranked.append((rank, order, entry))
        }
        return ranked.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map(\.entry)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
