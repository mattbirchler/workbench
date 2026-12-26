import BenchKit
import SwiftUI

/// Asks someone who had Workbench before Summary which right panel they
/// want, with both side by side. They're the panel itself showing a made-up
/// branch, so they match the theme and never go out of date.
struct CodeChangesChoiceSheet: View {
    let choose: (CodeChangesStyle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Pick your right panel",
                        detail: "There's a new way to follow what your agents are doing. Here's the same branch in both.")
            HStack(alignment: .top, spacing: 16) {
                option(.summary, title: "Summary", tag: "New",
                       detail: "What got done, how much changed, and what's next. The code is a click away.",
                       button: "Use Summary")
                option(.detailed, title: "Detailed", tag: "What you have now",
                       detail: "Every changed file and its line counts, with the newest edit open in the chat.",
                       button: "Keep Detailed")
            }
            Text("You can switch any time in Settings > Agents.")
                .font(.ui(size: Theme.TypeScale.meta))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .sheetFrame(.comparison)
    }

    private func option(_ style: CodeChangesStyle, title: String, tag: String, detail: String, button: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            CodeChangesSample(style: style)
                .frame(height: 380, alignment: .top)
                .frame(maxWidth: .infinity)
                // The panel goes on past the box, so it fades out there
                // instead of cutting a row in half.
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    }
                }
                .terminalPanelBackground()
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.Fill.hairline))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(.ui(size: Theme.TypeScale.title, weight: .semibold))
                    Chip(tag)
                }
                Text(detail)
                    .font(.ui(size: Theme.TypeScale.bodySmall))
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
            }
            .accessibilityElement(children: .combine)
            if style == .summary {
                Button(button) { choose(style) }
                    .buttonStyle(.prominent(fullWidth: true))
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(button) { choose(style) }
                    .buttonStyle(.secondary(fullWidth: true))
                    // Escape leaves things as they are.
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The right panel showing a small made-up branch, to look at only.
private struct CodeChangesSample: View {
    let style: CodeChangesStyle
    @State private var sample = Self.snapshot()
    @State private var finishedAt = Date.now.addingTimeInterval(-240)
    @State private var projectID = UUID()

    var body: some View {
        list
            // Only to look at, so no scroll bars, even on a Mac that
            // always shows them.
            .scrollIndicators(.never)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var list: some View {
        var view = ChangesList(snapshot: sample, openDiff: { _ in }) { _ in EmptyView() }
        view.actions = ClaudeAction.defaults
        view.runAction = { _ in nil }
        if style == .summary {
            view.summary = ChangesSummary(projectID: projectID, recap: .init(
                text: "Added a shopping list, with a button on each recipe that sends its ingredients there. All 48 tests pass.",
                at: finishedAt))
        }
        return view
    }

    private static func snapshot() -> ChangesSnapshot {
        func file(_ path: String, _ kind: ChangeKind, _ add: Int, _ del: Int, _ section: ChangeSection) -> FileChange {
            FileChange(path: path, kind: kind, additions: add, deletions: del, section: section)
        }
        return ChangesSnapshot(
            branch: "shopping-list", baseRef: "origin/main",
            unstaged: [file("Views/RecipeView.swift", .modified, 18, 4, .unstaged),
                       file("Tests/ShoppingListTests.swift", .added, 52, 0, .unstaged)],
            againstBase: [file("Models/ShoppingList.swift", .added, 64, 0, .againstBase),
                          file("Models/RecipeStore.swift", .modified, 27, 11, .againstBase),
                          file("Views/ShoppingListView.swift", .added, 88, 0, .againstBase)],
            commits: [Commit(hash: "3f9c2a71", shortHash: "3f9c2a7", subject: "Add the shopping list", body: "", author: "",
                             date: .now.addingTimeInterval(-1500))],
            aheadOfBase: 1, behindBase: 0, forkedAt: .now.addingTimeInterval(-7200),
            lastFetch: .now.addingTimeInterval(-600), branches: ["main", "origin/main"],
            total: ChangeTotals(files: 5, additions: 249, deletions: 15))
    }
}
