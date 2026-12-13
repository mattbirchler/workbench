import BenchKit
import SafariServices
import SwiftUI

/// A project's files: browse folders, or search every path.
struct FilesScreen: View {
    let mac: MacState
    let projectID: UUID
    var folder: String = ""
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @State private var query = ""

    var body: some View {
        let paths = mac.files[projectID]?.paths
        List {
            if let paths {
                if query.isEmpty {
                    let (folders, files) = contents(of: folder, in: paths)
                    ForEach(folders, id: \.self) { name in
                        NavigationLink {
                            FilesScreen(mac: mac, projectID: projectID, folder: folder.isEmpty ? name : folder + "/" + name)
                        } label: {
                            Label(name, systemImage: "folder").foregroundStyle(palette.ink)
                        }
                    }
                    ForEach(files, id: \.self) { path in fileRow(path, name: (path as NSString).lastPathComponent) }
                } else {
                    let needle = query.lowercased()
                    ForEach(paths.lazy.filter { $0.lowercased().contains(needle) }.prefix(200), id: \.self) { path in
                        fileRow(path, name: path)
                    }
                }
                if mac.files[projectID]?.truncated == true {
                    Text("This project has more files than the list shows. Search finds them by name.").font(.footnote).foregroundStyle(palette.inkMuted)
                }
            } else {
                ProgressView()
            }
        }
        .searchable(text: $query, prompt: "Find a file")
        .navigationTitle(folder.isEmpty ? "Files" : (folder as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if folder.isEmpty { mac.ask(.watchFiles(projectID: projectID)) } }
    }

    private func fileRow(_ path: String, name: String) -> some View {
        Button {
            router.open(.file(mac: mac.id, project: projectID, path: path))
        } label: {
            Label(name, systemImage: "doc.text").foregroundStyle(palette.ink).lineLimit(1).truncationMode(.middle)
        }
    }

    private func contents(of folder: String, in paths: [String]) -> ([String], [String]) {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var folders = Set<String>()
        var files: [String] = []
        for path in paths where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") {
                folders.insert(String(rest[..<slash]))
            } else {
                files.append(path)
            }
        }
        return (folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, files.sorted())
    }
}

/// One file: colored code, Markdown shown as it reads (with a switch to
/// the source), pictures, and editing text.
struct FileScreen: View {
    let mac: MacState
    let projectID: UUID
    let path: String
    @Environment(\.companionPalette) private var palette
    @State private var showsSource = false
    @State private var editing = false
    @State private var draft = ""

    private var key: String { "\(projectID)/\(path)" }
    private var isMarkdown: Bool { ["md", "markdown"].contains((path as NSString).pathExtension.lowercased()) }

    var body: some View {
        Group {
            switch mac.openFiles[key] {
            case .text(let text):
                if editing {
                    TextEditor(text: $draft)
                        .font(.system(.footnote, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 8)
                } else if isMarkdown && !showsSource {
                    ScrollView { MarkdownText(text: text).padding() }
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        Text(codeText(text, runs: mac.fileCode[key] ?? []))
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .image(let data):
                if let image = UIImage(data: data) {
                    ScrollView { Image(uiImage: image).resizable().scaledToFit().padding() }
                }
            case .binary(let size), .tooLarge(let size):
                EmptyMessage(symbol: "doc", title: "Can't show this file", detail: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
            case .missing:
                EmptyMessage(symbol: "doc.questionmark", title: "This file isn't there", detail: path)
            case nil:
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .canvas()
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .text(let text) = mac.openFiles[key] {
                if isMarkdown, !editing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showsSource ? "Preview" : "Source") { showsSource.toggle() }
                    }
                }
                if mac.features.contains(CompanionFeature.editFiles) {
                    ToolbarItem(placement: .topBarTrailing) {
                        if editing {
                            Button("Save") {
                                mac.perform(.writeFile(projectID: projectID, path: path, text: draft))
                                mac.openFiles[key] = .text(draft)
                                editing = false
                            }
                        } else {
                            Button("Edit") { draft = text; editing = true }
                        }
                    }
                }
            }
        }
        .onAppear { mac.ask(.readFile(projectID: projectID, path: path)) }
    }
}

/// Artifacts the project's sessions published, updated as they change.
struct ArtifactsScreen: View {
    let mac: MacState
    let projectID: UUID
    @Environment(\.companionPalette) private var palette
    @State private var open: ArtifactLink?

    var body: some View {
        List {
            if let links = mac.artifacts[projectID] {
                if links.isEmpty {
                    Text("Pages Claude publishes for this project, like dashboards and mockups, show up here.")
                        .foregroundStyle(palette.inkMuted)
                }
                let today = links.filter { Calendar.current.isDateInToday($0.updated) }
                let earlier = links.filter { !Calendar.current.isDateInToday($0.updated) }
                if !today.isEmpty { Section("Today") { ForEach(today) { row($0) } } }
                if !earlier.isEmpty { Section("Earlier") { ForEach(earlier) { row($0) } } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Artifacts")
        .onAppear { mac.connection.session.send(.watchArtifacts(projectID: projectID)) }
        .onDisappear { mac.connection.session.send(.unwatchArtifacts(projectID: projectID)) }
        .sheet(item: $open) { link in
            if let url = URL(string: link.url) { SafariView(url: url).ignoresSafeArea() }
        }
    }
}

extension ArtifactsScreen {
    private func row(_ link: ArtifactLink) -> some View {
        Button { open = link } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: link.icon ?? "doc.richtext")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 34, height: 34)
                    .background(palette.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title).font(.body.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(2)
                    Text(when(link)).font(.footnote).foregroundStyle(palette.inkMuted)
                    if let session = link.sessionTitle {
                        Text("From “\(session)”").font(.caption).foregroundStyle(palette.inkMuted.opacity(0.8)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu {
            if let url = URL(string: link.url) {
                Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "link") }
                ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
            }
        }
    }

    /// "Updated 2 hours ago · version 3".
    private func when(_ link: ArtifactLink) -> String {
        let updated = "Updated " + link.updated.formatted(.relative(presentation: .named))
        if let version = link.version, version > 1 { return updated + " · version \(version)" }
        return updated
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
