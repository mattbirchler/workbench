import Foundation

/// Gets a session out of the panels an agent opens over its message box.
/// Claude Code answers some commands (`/usage`, `/mcp`, `/config`) with a
/// panel only its terminal shows. From another device that looks like
/// nothing happened, and the next message goes to the panel instead of
/// the agent. So a panel that's in the way is closed before a message is
/// typed, and one a message opened is closed and explained.
///
/// Only for messages from another device's chat. On the machine itself
/// the terminal is right there, and keys typed in another Mac's view of
/// the terminal don't come through here.
@MainActor
public struct TerminalPanels {
    private let driver: any AgentTerminalDriver
    private let screen: () -> String?
    /// True while the agent is asking something. Escape would answer it.
    private let isAsking: () -> Bool
    private let press: (AgentKey) -> Void

    public init(driver: any AgentTerminalDriver, screen: @escaping () -> String?,
                isAsking: @escaping () -> Bool, press: @escaping (AgentKey) -> Void) {
        self.driver = driver
        self.screen = screen
        self.isAsking = isAsking
        self.press = press
    }

    /// The name of the panel that's open, or nil.
    public var open: String? { isAsking() ? nil : driver.openPanel(in: screen()) }

    /// Closes what's open. Some panels take more than one Escape, like
    /// Claude Code's settings, where the first leaves the search box. The
    /// screen is checked before each, so none reaches the agent itself.
    /// False when a panel is still there.
    public func close() async -> Bool {
        for _ in 0..<3 {
            guard open != nil else { return true }
            press(.escape)
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(100))
                if open == nil { return true }
            }
        }
        return open == nil
    }

    /// Clears the way for a message. Returns why it can't be typed.
    public func makeWay(agent: String) async -> String? {
        guard let name = open, await !close() else { return nil }
        return "\u{201C}\(name)\u{201D} is open in \(agent)'s terminal, and Workbench couldn't close it. Close it there, then send this again."
    }

    /// Watches what a command just sent does. If it opens a panel, closes
    /// it and returns what to tell whoever sent it. Looks for about four
    /// seconds.
    public func problem(after command: String, looks: Int = 20) async -> String? {
        // Counted rather than timed, so a busy moment can't use it all up.
        // Seen twice in a row, so a half-drawn screen doesn't count.
        var seen: String?
        for _ in 0..<looks {
            try? await Task.sleep(for: .milliseconds(200))
            let now = open
            if let now, now == seen {
                return await close()
                    ? "/\(command) opens a panel in the terminal, which the chat can't show. Workbench closed it, so you can keep chatting. To use it, run it in the terminal."
                    : "/\(command) opened a panel in the terminal, which the chat can't show, and Workbench couldn't close it. Close it there to keep chatting."
            }
            seen = now
        }
        return nil
    }
}

extension SlashCommand {
    /// The command a message runs, like "usage" for `/usage`. Nil for
    /// anything else, including a path like `/Users/you`.
    public static func name(inMessage text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("/") else { return nil }
        let name = text.dropFirst().prefix { !$0.isWhitespace }
        return name.isEmpty || name.contains("/") ? nil : String(name)
    }
}
