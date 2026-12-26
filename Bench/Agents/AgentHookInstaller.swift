import Foundation

/// Installs Workbench's hooks for an agent that only reads hooks from
/// its own settings folder. Most agents take hooks for one launch, on
/// the command line, and need none of this. For one that can't,
/// Workbench asks first (Settings shows what goes where), installs once,
/// and removes it again when asked.
///
/// Everything here may run the agent's program, so it's called off the
/// main thread.
nonisolated protocol AgentHookInstaller: Sendable {
    /// Where the hooks go, as shown to the person deciding: a path with `~`.
    var location: String { get }
    /// What's there now.
    func state() -> AgentHookInstall
    /// Installs the hooks, or replaces older ones. Returns what went
    /// wrong, or nil.
    func install() -> String?
    /// Takes them out again. Returns what went wrong, or nil.
    func uninstall() -> String?
}

nonisolated enum AgentHookInstall: Equatable, Sendable {
    case notInstalled
    /// Installed by an earlier version of Workbench, with different hooks.
    case outdated
    case installed
}

extension Agents {
    /// Brings hooks you've already agreed to up to date with this
    /// version of Workbench. Never installs them for the first time.
    nonisolated static func updateInstalledHooks() {
        for agent in all where isOffered(agent.background.agent) {
            guard let installer = agent.hookInstaller, installer.state() == .outdated else { continue }
            _ = installer.install()
        }
    }
}
