import AVKit
import BenchKit
import PDFKit
import SwiftUI
import WebKit

/// A video, a sound, or a PDF on the Mac, opening again when it changes there.
struct MediaFileView: View {
    @Environment(CompanionClient.self) private var client
    let projectID: UUID
    let path: String
    let kind: MediaKind

    /// The copy of the file that's showing. Nil until the Mac has said.
    @State private var version: String?
    /// Why the Mac won't send it.
    @State private var problem: String?

    var body: some View {
        Group {
            if client.status == .connected, !client.canReadFileParts {
                EmptyStateScaffold(title: "Update Workbench on your Mac",
                                   message: "This version can't send \(kind == .pdf ? "PDFs" : kind == .video ? "videos" : "audio") to your phone.",
                                   symbol: "arrow.down.app")
            } else if let problem {
                EmptyStateScaffold(title: "Can't open this file", message: problem, symbol: "doc")
            } else if let version {
                let file = MacFile(client: client, projectID: projectID, path: path, version: version)
                Group {
                    if kind == .pdf {
                        DownloadedFile(file: file) { PDFFile(url: $0) }
                    } else if (path as NSString).pathExtension.lowercased() == "webm" {
                        // The system player can't open WebM, but WebKit can.
                        DownloadedFile(file: file) { WebVideo(url: $0) }
                    } else {
                        StreamedFile(file: file, isVideo: kind == .video)
                    }
                }
                .id(version)
            } else {
                LoadingState()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Revision(connected: client.status == .connected, revision: client.fileRevisions[projectID])) {
            guard client.status == .connected, client.canReadFileParts else { return }
            do {
                let now = try await client.filePart(projectID: projectID, path: path, offset: 0, length: 0).version
                problem = nil
                if version != now { version = now }
            } catch FilePartError.refused(let reason) {
                problem = reason
            } catch {
                // The connection dropped. This runs again once it's back.
            }
        }
    }

    private struct Revision: Equatable {
        var connected: Bool
        var revision: Int?
    }
}

/// One copy of a file on the Mac, to read from.
@MainActor
private struct MacFile {
    let client: CompanionClient
    let projectID: UUID
    let path: String
    let version: String

    func part(_ offset: Int, _ length: Int) async throws -> FilePart {
        try await client.filePart(projectID: projectID, path: path, offset: offset, length: length)
    }
}

// MARK: - Video and audio

private struct StreamedFile: View {
    let file: MacFile
    let isVideo: Bool

    private enum Phase {
        case loading
        case ready(AVPlayer, RemoteFileLoader)
        case unplayable
    }

    @State private var phase = Phase.loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                LoadingState()
            case .ready(let player, let loader):
                if isVideo {
                    SystemPlayer(player: player, loader: loader)
                } else {
                    SystemPlayer(player: player, loader: loader)
                        .frame(maxWidth: 520, maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(16)
                }
            case .unplayable:
                EmptyStateScaffold(title: isVideo ? "Can't play this video" : "Can't play this audio",
                                   message: "An app on your Mac might be able to.", symbol: isVideo ? "film" : "waveform")
            }
        }
        .task { await open() }
    }

    private func open() async {
        guard case .loading = phase else { return }
        let loader = RemoteFileLoader(path: file.path, version: file.version) { try await file.part($0, $1) }
        let asset = loader.asset()
        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard !Task.isCancelled else { return loader.cancel() }
        guard playable else {
            phase = .unplayable
            return
        }
        PlayerSound.begin()
        phase = .ready(AVPlayer(playerItem: AVPlayerItem(asset: asset)), loader)
    }
}

/// Plays with sound even when the phone is on silent, as a video you press
/// play on does elsewhere. Other apps' sound carries on until then.
@MainActor
private enum PlayerSound {
    static func begin() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }

    static func end() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient, mode: .default)
    }
}

/// The system's player and controls, full screen included. Stops when it's
/// taken down, not in `onDisappear`, which also runs as full screen opens.
private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let loader: RemoteFileLoader

    func makeCoordinator() -> RemoteFileLoader { loader }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.videoGravity = .resizeAspect
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: RemoteFileLoader) {
        controller.player?.pause()
        controller.player = nil
        coordinator.cancel()
        PlayerSound.end()
    }
}

// MARK: - Files that have to be here whole

/// A copy of one of the Mac's files, deleted when nothing shows it anymore.
private final class TemporaryCopy {
    let url: URL

    init(of path: String) {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension((path as NSString).pathExtension)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Copies a file from the Mac to show it.
private struct DownloadedFile<Content: View>: View {
    let file: MacFile
    @ViewBuilder let content: (URL) -> Content

    @State private var copy: TemporaryCopy?
    @State private var progress = 0.0
    @State private var failed = false

    var body: some View {
        Group {
            if let copy {
                content(copy.url)
            } else if failed {
                EmptyStateScaffold(title: "Can't open this file", message: "It couldn't be copied from your Mac.", symbol: "doc")
            } else {
                ProgressView(value: progress)
                    .tint(PhoneTheme.ink)
                    .frame(maxWidth: 200)
                    .accessibilityLabel("Copying from your Mac")
            }
        }
        .task { await download() }
    }

    private func download() async {
        guard copy == nil else { return }
        let new = TemporaryCopy(of: file.path)
        do {
            try Data().write(to: new.url)
            let handle = try FileHandle(forWritingTo: new.url)
            defer { try? handle.close() }
            var offset = 0
            while true {
                try Task.checkCancellation()
                let part: FilePart
                do {
                    part = try await file.part(offset, FilePart.limit)
                } catch FilePartError.disconnected {
                    try await Task.sleep(for: .milliseconds(400))
                    continue
                }
                guard part.version == file.version else { throw FilePartError.changed }
                try handle.write(contentsOf: part.data)
                offset += part.data.count
                progress = part.total > 0 ? Double(offset) / Double(part.total) : 1
                if offset >= part.total || part.data.isEmpty { break }
            }
            try Task.checkCancellation()
            copy = new
        } catch {
            // A newer copy is on its way to replace this view.
            if !(error is CancellationError), error as? FilePartError != .changed { failed = true }
        }
    }
}

/// A PDF, a page as wide as the screen, scrolling through the rest.
private struct PDFFile: View {
    let url: URL
    /// Nil until the first read. The document is nil when it isn't a PDF.
    @State private var document: PDFDocument??

    var body: some View {
        Group {
            switch document {
            case nil: LoadingState()
            case .some(.some(let document)): PDFPages(document: document)
            case .some(.none):
                EmptyStateScaffold(title: "Can't show this PDF", message: "An app on your Mac might be able to.", symbol: "doc")
            }
        }
        .task { document = .some(PDFDocument(url: url)) }
    }
}

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.backgroundColor = UIColor(PhoneTheme.canvas)
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

/// A video in WebKit's own player.
private struct WebVideo: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        // WebKit starts a video opened on its own right away. Wait for the
        // play button, and match the black around other videos.
        let waits = """
        for (const video of document.querySelectorAll("video")) { video.autoplay = false; video.pause(); }
        document.body.style.backgroundColor = "black";
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: waits, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.loadFileURL(url, allowingReadAccessTo: url)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: ()) { view.pauseAllMediaPlayback() }
}

// MARK: - SVG

/// An SVG as its drawing, over gray checks so black and white ones both
/// show in either theme. Pinch to zoom.
struct SVGFileView: UIViewRepresentable {
    let text: String

    final class Coordinator { var shown: String? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != text else { return }
        context.coordinator.shown = text
        // As an image, so nothing in it runs or loads anything else.
        view.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=10">
        <style>
        html, body { margin: 0; height: 100%; background: transparent; }
        body { display: flex; align-items: center; justify-content: center; }
        img { width: calc(100vw - 32px); max-height: calc(100vh - 32px); object-fit: contain;
              background: repeating-conic-gradient(#8f8f8f 0 25%, #9e9e9e 0 50%) 0 0 / 16px 16px; }
        </style>
        <img src="data:image/svg+xml;base64,\(Data(text.utf8).base64EncodedString())" alt="">
        """, baseURL: nil)
    }
}
