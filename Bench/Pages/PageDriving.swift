import Foundation
import Observation
import WebKit

/// Who's using each browser tab: an agent that's clicking and typing in
/// it, or you after taking it back. The tab's bar shows this.
@MainActor
@Observable
final class PageDriving {
    struct Driver: Equatable {
        /// The agent's own tab, to tell agents apart and to stop it.
        var agentTab: UUID?
        /// "Claude", "Codex".
        var name: String
        /// What it's doing: "Clicking “Add to shopping list”".
        var step: String
        /// "localhost:5173".
        var site = ""
        var at: Date
    }

    /// How long the bar stays after an agent's last step, in seconds.
    static let lease: TimeInterval = 12

    /// The agent using each browser tab, by the browser tab's id.
    private(set) var drivers: [UUID: Driver] = [:]
    /// Browser tabs you took back, and the name of the agent you took each
    /// from. No agent clicks or types in one until you give it back.
    private(set) var tookOver: [UUID: String] = [:]
    /// Interrupts an agent, as Escape does. Set at launch.
    @ObservationIgnored var interrupt: ((UUID) -> Void)?
    /// Called when who's using a tab changes, so paired devices hear.
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored private var expiry: [UUID: Task<Void, Never>] = [:]

    /// Notes that an agent is about to act in a tab. Returns why it can't,
    /// when you've taken the tab back or another agent has it.
    func begin(_ tab: UUID, agentTab: UUID?, name: String, step: String, site: String = "", now: Date = .now) -> String? {
        if tookOver[tab] != nil {
            return "The user took this tab over, so Workbench won't click or type in it. Tell them what you wanted to do, and carry on once they give it back."
        }
        if let driver = drivers[tab], driver.agentTab != agentTab, now.timeIntervalSince(driver.at) < Self.lease {
            return "\(driver.name) is using that tab in another session right now. Try again when it's done, or open the page in a tab of your own with `bench open`."
        }
        drivers[tab] = Driver(agentTab: agentTab, name: name, step: step, site: site, at: now)
        changed?()
        expiry[tab]?.cancel()
        expiry[tab] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.lease))
            guard !Task.isCancelled else { return }
            self?.release(tab)
        }
        return nil
    }

    /// You take the tab back. The page stays as it is.
    func takeOver(_ tab: UUID) {
        guard let driver = drivers[tab] else { return }
        tookOver[tab] = driver.name
        release(tab)
    }

    /// Agents may use the tab again.
    func giveBack(_ tab: UUID) {
        tookOver[tab] = nil
    }

    /// Interrupts the agent using a tab, and takes the bar down.
    func stop(_ tab: UUID) {
        if let agentTab = drivers[tab]?.agentTab { interrupt?(agentTab) }
        release(tab)
    }

    func forget(_ tab: UUID) {
        release(tab)
        tookOver[tab] = nil
    }

    private func release(_ tab: UUID) {
        expiry[tab]?.cancel()
        expiry[tab] = nil
        guard drivers[tab] != nil else { return }
        drivers[tab] = nil
        changed?()
    }
}

/// Hears a page say you clicked or typed in it yourself.
@MainActor
final class PageInputWatcher: NSObject, WKScriptMessageHandler {
    static let handlerName = "workbenchInput"
    private let touched: () -> Void

    init(touched: @escaping () -> Void) {
        self.touched = touched
    }

    func attach(to configuration: inout WebPage.Configuration) {
        configuration.userContentController.add(self, name: Self.handlerName)
        configuration.userContentController.addUserScript(
            WKUserScript(source: PageActions.inputScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { touched() }
    }
}
