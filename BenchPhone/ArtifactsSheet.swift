import BenchKit
import SwiftUI

/// The pages made for a project, newest first, in a sheet.
struct ArtifactsSheet: View {
    let projectID: UUID
    let links: [ArtifactLink]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ArtifactsList(projectID: projectID, links: links, willOpenPage: { dismiss() })
                .navigationTitle("Artifacts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

/// The pages themselves, for the sheet and the iPad's inspector. Tapping
/// one opens it in the Claude app if it's installed, or Safari. A page an
/// agent made as a file on the Mac opens here.
struct ArtifactsList: View {
    let projectID: UUID
    let links: [ArtifactLink]?
    /// Runs before a page opens in the app, for a sheet to get out of the way.
    var willOpenPage: () -> Void = {}
    @Environment(\.openURL) private var openURL
    @Environment(CompanionClient.self) private var client
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Group {
            if let links {
                if links.isEmpty {
                    EmptyStateScaffold(title: "No Artifacts Yet",
                                       message: "Pages your agents make for this project, like dashboards and mockups, show up here.") {
                        ArtifactsEmptyIllustration(appeared: $0)
                    }
                } else {
                    List {
                        let today = links.filter { Calendar.current.isDateInToday($0.updated) }
                        let earlier = links.filter { !Calendar.current.isDateInToday($0.updated) }
                        if !today.isEmpty { Section("Today") { ForEach(today, content: row) } }
                        if !earlier.isEmpty { Section("Earlier") { ForEach(earlier, content: row) } }
                    }
                    .scrollContentBackground(.hidden)
                }
            } else {
                LoadingState()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PhoneTheme.canvas)
    }

    /// False only for a page on the disk of a Mac whose Workbench is too
    /// old to send it.
    private func opens(_ link: ArtifactLink) -> Bool { !link.isLocal || client.canOpenArtifactPages }

    private func row(_ link: ArtifactLink) -> some View {
        Button {
            if link.isLocal {
                willOpenPage()
                navigator.push(ArtifactRoute(projectID: projectID, url: link.url, title: link.title))
            } else if let url = URL(string: link.url) {
                openURL(url)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(benchSymbol: link.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PhoneTheme.accent)
                    .frame(width: 34, height: 34)
                    .background(PhoneTheme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PhoneTheme.ink)
                        .lineLimit(2)
                    Text(when(link))
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                    if !opens(link) {
                        Text("Open it on your Mac")
                            .font(.caption)
                            .foregroundStyle(PhoneTheme.inkMuted.opacity(0.8))
                    }
                    if let session = link.sessionTitle {
                        Text("From “\(session)”")
                            .font(.caption)
                            .foregroundStyle(PhoneTheme.inkMuted.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if opens(link) {
                    Image(benchSymbol: link.isLocal ? "chevron.right" : "arrow.up.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .padding(.top, 4)
                }
            }
        }
        .disabled(!opens(link))
        .listRowBackground(PhoneTheme.surface)
        .contextMenu {
            if !link.isLocal {
                Button("Copy Link", benchSymbol: "doc.on.doc") { UIPasteboard.general.string = link.url }
                if let url = URL(string: link.url) { ShareLink(item: url) }
            }
        }
    }

    private func when(_ link: ArtifactLink) -> String {
        let time = Calendar.current.isDateInToday(link.updated)
            ? link.updated.formatted(.relative(presentation: .named))
            : link.updated.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        if let version = link.version, version > 1 { return "\(time) · version \(version)" }
        if let agent = link.agentName { return "\(time) · by \(agent)" }
        return time
    }
}
