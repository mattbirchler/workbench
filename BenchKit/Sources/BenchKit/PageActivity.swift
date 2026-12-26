import Foundation

/// An agent and a browser tab on the Mac: the agent is clicking and typing
/// in the tab, or it's waiting to be told it may. Sent to paired devices,
/// so they can show it in the agent's conversation, answer the question
/// and stop the agent.
public struct PageActivity: Codable, Identifiable, Equatable, Sendable {
    /// The browser tab.
    public var id: UUID
    /// The agent's own tab, whose conversation shows this. Nil when the
    /// command came from somewhere Workbench didn't start.
    public var agentTab: UUID?
    /// "Claude", "Codex".
    public var agent: String
    /// "localhost:5173", "example.com".
    public var site: String
    public var projectName: String
    /// What it's doing, like "Clicking “Add to list”". Nil while it asks.
    public var step: String?
    /// True while it waits to be told it may use the tab.
    public var asks: Bool
    /// Whether "always for this project" is on offer: only for local pages.
    public var offersAlways: Bool

    public init(id: UUID, agentTab: UUID?, agent: String, site: String, projectName: String,
                step: String? = nil, asks: Bool = false, offersAlways: Bool = false) {
        self.id = id
        self.agentTab = agentTab
        self.agent = agent
        self.site = site
        self.projectName = projectName
        self.step = step
        self.asks = asks
        self.offersAlways = offersAlways
    }

    /// The card's title.
    public var title: String {
        asks ? "\(agent) wants to use a browser tab" : "\(agent) is using a browser tab"
    }

    /// Under the title while it asks: what saying yes means.
    public var explanation: String {
        offersAlways
            ? "It can look at the page, click and type."
            : "It can look at the page, click and type. This isn't a local page, so it may be signed in as you, and a page can hold text written to steer an agent."
    }
}

/// An answer to an agent asking to use a browser tab.
public enum PageAnswer: String, Codable, Sendable {
    case deny, once, always
}
