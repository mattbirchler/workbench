import BenchKit
import SwiftUI

/// The Mac's right-hand panel as a screen: Changes, Files and Artifacts
/// under the same three tabs.
struct InspectorScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case changes, files, artifacts
        var id: String { rawValue }
        var title: String {
            switch self {
            case .changes: "Changes"
            case .files: "Files"
            case .artifacts: "Artifacts"
            }
        }
        var symbol: String {
            switch self {
            case .changes: "plusminus"
            case .files: "folder"
            case .artifacts: "doc.richtext"
            }
        }
    }

    let mac: MacState
    let projectID: UUID
    @State var tab: Tab
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let project = mac.project(projectID)
        Group {
            switch tab {
            case .changes: ChangesScreen(mac: mac, projectID: projectID)
            case .files: FilesScreen(mac: mac, projectID: projectID)
            case .artifacts: ArtifactsScreen(mac: mac, projectID: projectID)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(tabs(project)) { item in
                    UnderlineTab(title: item.title, symbol: item.symbol, count: item == .changes ? changeCount : nil,
                                 isSelected: item == tab) { tab = item }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .background(palette.canvas)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.hairline).frame(height: 1) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tabs(_ project: CompanionProject?) -> [Tab] {
        Tab.allCases.filter { item in
            switch item {
            case .changes: project?.isGit != false
            case .files: true
            case .artifacts: mac.features.contains(CompanionFeature.artifacts)
            }
        }
    }

    private var changeCount: Int? {
        guard let snapshot = mac.changes[projectID] else { return nil }
        let count = Set(snapshot.staged.map(\.path) + snapshot.unstaged.map(\.path)).count
        return count == 0 ? nil : count
    }
}

/// A tab drawn the Mac's way: its icon and name, with a line in the
/// accent under the open one.
struct UnderlineTab: View {
    let title: String
    var symbol: String?
    var count: Int?
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.footnote.weight(.semibold)) }
                Text(title).font(.subheadline.weight(isSelected ? .semibold : .regular))
                if let count {
                    Text("\(count)").font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(palette.ink.opacity(0.08), in: Capsule())
                }
            }
            .foregroundStyle(isSelected ? palette.ink : palette.inkMuted)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Capsule().fill(palette.accent).frame(height: 2).padding(.horizontal, 6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
