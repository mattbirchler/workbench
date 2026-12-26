import BenchKit
import SwiftUI

/// Settings > Integrations > GitHub: who the GitHub CLI is signed in as,
/// or what it takes to get there. There's nothing to connect here, since
/// Workbench reads GitHub through `gh` and uses its login.
struct GitHubSettings: View {
    @State private var account = GitHubAccount.shared

    var body: some View {
        SettingsGroup(title: "GitHub",
                      footer: "Workbench only reads your issues and pull requests. Anything posted to GitHub comes from an agent you started. Open a project's list from its New Tab page, or with GitHub Issues and Pull Requests in the File menu.") {
            switch account.state {
            case .unknown:
                SettingsRow(title: "Checking the GitHub CLI…") {
                    ProgressView().controlSize(.small)
                }
            case .connected(let login):
                SettingsRow(title: login.map { "Connected as \($0)" } ?? "Connected",
                            detail: "Start agents from a project's open issues and pull requests.",
                            more: "Workbench uses the GitHub CLI's own sign-in, so there's no key to add here. To use another account, run gh auth switch or gh auth login in a terminal.") {
                    recheck
                }
            case .signedOut:
                SettingsRow(title: "Not signed in",
                            detail: "Run gh auth login in a terminal, then check again.",
                            more: "The GitHub CLI is installed but has no account. Signing in there is all it takes: Workbench never sees your password or token.") {
                    HStack(spacing: 8) {
                        Button("Copy Command") { Toasts.shared.copy("gh auth login", saying: "Command copied") }
                            .fixedSize()
                        recheck
                    }
                }
            case .noCLI:
                SettingsRow(title: "GitHub CLI not installed",
                            detail: "Install it with brew install gh, then sign in with gh auth login.",
                            more: "Workbench reads GitHub through gh, GitHub's own command line tool, which is also what agents use to open pull requests. Without Homebrew, get it from cli.github.com.") {
                    HStack(spacing: 8) {
                        Button("Copy Command") { Toasts.shared.copy("brew install gh", saying: "Command copied") }
                            .fixedSize()
                        recheck
                    }
                }
            }
        }
        .animation(Theme.Motion.layout, value: account.state)
        .task { await account.refresh() }
    }

    @ViewBuilder private var recheck: some View {
        if account.isChecking {
            ProgressView().controlSize(.small)
        } else {
            Button("Check Again") { Task { await account.refresh() } }
                .fixedSize()
        }
    }
}
