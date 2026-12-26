import BenchKit
import SwiftUI

/// What an empty chat says for an agent whose hooks aren't installed
/// yet: without them Workbench can't see the conversation at all, so the
/// chat would sit empty with no reason given. Installing is one click
/// here, the same install Settings offers. It stays up afterwards to say
/// that a new tab is needed.
struct AgentPluginPrompt: View {
    let name: String
    let installer: any AgentHookInstaller
    @State private var isWorking = false
    @State private var problem: String?
    /// The agent in this tab started without the plugin, so it's the
    /// next tab that has it.
    @State private var isInstalled = false

    var body: some View {
        if isInstalled {
            EmptyStateScaffold(title: "Plugin installed",
                               message: "This tab started before the plugin was there. Open a new \(name) tab and the chat will follow it.") {
                ConversationEmptyIllustration(appeared: $0)
            } accessory: {
                EmptyView()
            }
        } else {
            prompt
        }
    }

    private var prompt: some View {
        EmptyStateScaffold(title: "\(name) needs Workbench's plugin",
                           message: problem ?? "\(name) only reads hooks from its own settings folder, so the chat can't follow it yet. Workbench can install a small plugin at `\(installer.location)`. It only does anything in Workbench tabs, and you can remove it in Settings. Until then, \(name) works in the terminal view.",
                           actionTitle: isWorking ? "Installing…" : "Install Plugin",
                           action: install) {
            ConversationEmptyIllustration(appeared: $0)
        } accessory: {
            EmptyView()
        }
    }

    private func install() {
        guard !isWorking else { return }
        isWorking = true
        let installer = installer
        Task {
            problem = await Task.detached { installer.install() }.value
            isWorking = false
            isInstalled = problem == nil
        }
    }
}
