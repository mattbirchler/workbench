import BenchKit
import SwiftUI

/// Settings > Integrations > Linear: paste a key to connect, or see who's
/// connected and disconnect.
struct LinearSettings: View {
    @State private var account = LinearAccount.shared
    @State private var key = ""

    var body: some View {
        SettingsGroup(title: "Linear",
                      footer: "Workbench changes a ticket when you do it in the Linear tab, and moves a ticket to In Progress when you start an agent on it. With a Read-only key, it says so once and then leaves tickets alone. Tickets also move along by themselves when your workspace has Linear's GitHub integration, since agents work on the branch name Linear suggests.") {
            if let name = account.name {
                SettingsRow(title: "Connected as \(name)",
                            detail: "Open the Linear tab to see your teams' tickets, change them, and start agents on them.") {
                    Button("Disconnect") { account.disconnect() }
                        .fixedSize()
                }
            } else {
                SettingsRow(title: "API key",
                            detail: account.problem ?? "A personal API key from Linear. It's kept in your Keychain.",
                            more: "In Linear, open Settings, then Security & access, and make a new personal API key. Give it Read and Write access so you can change tickets from the Linear tab. A key with only Read access still lists tickets and starts agents, but can't change anything, including moving tickets to In Progress.") {
                    HStack(spacing: 8) {
                        SecureField("", text: $key, prompt: Text("lin_api_…"))
                            .accessibilityLabel("Linear API key")
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .onSubmit(connect)
                        if account.isChecking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Connect", action: connect)
                                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                                .fixedSize()
                        }
                    }
                }
                SettingsRow(title: "Get a key from Linear") {
                    Button("Open Linear") { NSWorkspace.shared.open(LinearAPI.keysPage) }
                        .fixedSize()
                }
            }
        }
        .animation(Theme.Motion.layout, value: account.isConnected)
    }

    private func connect() {
        let pasted = key
        Task {
            await account.connect(pasted)
            if account.isConnected { key = "" }
        }
    }
}
