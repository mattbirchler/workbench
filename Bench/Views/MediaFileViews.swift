import AppKit
import AVKit
import BenchKit
import PDFKit
import SwiftUI
import WebKit

/// A video, a sound, or a PDF in a file tab.
struct MediaFileView: View {
    let kind: MediaKind
    let url: URL
    let stamp: FileStamp

    var body: some View {
        switch kind {
        case .video, .audio: PlayerFileView(url: url, stamp: stamp, isVideo: kind == .video)
        case .pdf: PDFFileView(url: url, stamp: stamp)
        }
    }
}

// MARK: - Video and audio

/// A video or sound with the system's player controls. A video fills the
/// tab, keeping its shape.
private struct PlayerFileView: View {
    let url: URL
    let stamp: FileStamp
    let isVideo: Bool

    private enum Phase {
        case loading
        case ready(AVPlayer, FileStamp)
        /// WebM, which AVFoundation can't open but WebKit can.
        case web
        case unplayable
    }

    @State private var phase = Phase.loading
    /// Where each file was when its tab was last left, so coming back to
    /// the tab picks up from there. A new copy of a file starts over.
    private static var places: [URL: (stamp: FileStamp, time: CMTime)] = [:]

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let player, _):
                if isVideo {
                    SystemPlayerView(player: player, isVideo: true)
                } else {
                    // The player draws its own picture for a sound.
                    SystemPlayerView(player: player, isVideo: false)
                        .frame(maxWidth: 520, maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .web:
                WebVideoView(url: url, stamp: stamp)
            case .unplayable:
                EmptyState(title: isVideo ? "Can't Play This Video" : "Can't Play This Audio",
                           message: "Another app might be able to.",
                           symbol: isVideo ? "film" : "waveform",
                           actionTitle: "Open in Default App") { NSWorkspace.shared.open(url) }
            }
        }
        .task(id: stamp) { await open() }
        .onDisappear(perform: leave)
    }

    private func open() async {
        // Back on screen with the same copy still loaded.
        if case .ready(_, stamp) = phase { return }
        let asset = AVURLAsset(url: url)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard !Task.isCancelled else { return }
        if case .ready(let old, _) = phase { old.pause() }
        guard playable else {
            phase = url.pathExtension.lowercased() == "webm" ? .web : .unplayable
            return
        }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        if let place = Self.places[url], place.stamp == stamp {
            await player.seek(to: place.time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
        }
        phase = .ready(player, stamp)
    }

    private func leave() {
        guard case .ready(let player, let stamp) = phase else { return }
        player.pause()
        Self.places[url] = (stamp, player.currentTime())
    }
}

private struct SystemPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let isVideo: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = isVideo
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    /// The space it's given, never the video's own size, which could push
    /// the window wider.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

/// A video in WebKit's own player, which scales it to fit.
private struct WebVideoView: NSViewRepresentable {
    let url: URL
    let stamp: FileStamp

    final class Coordinator { var stamp: FileStamp? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // WebKit starts a video opened on its own right away. Wait for the
        // play button, and match the black around other videos.
        let waits = """
        for (const video of document.querySelectorAll("video")) { video.autoplay = false; video.pause(); }
        document.body.style.backgroundColor = "black";
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: waits, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.preferences.isElementFullscreenEnabled = true
        return WKWebView(frame: .zero, configuration: configuration)
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.stamp != stamp else { return }
        context.coordinator.stamp = stamp
        view.loadFileURL(url, allowingReadAccessTo: url)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.pauseAllMediaPlayback()
    }
}

// MARK: - PDF

/// A PDF, a page as wide as the tab, scrolling through the rest. Stays on
/// the same page when the file is made again.
private struct PDFFileView: View {
    let url: URL
    let stamp: FileStamp
    /// Nil until the first read. The document is nil when it isn't a PDF.
    @State private var document: PDFDocument??

    var body: some View {
        Group {
            switch document {
            case nil:
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .some(.some(let document)):
                PDFPages(document: document)
            case .some(.none):
                EmptyState(title: "Can't Show This PDF", message: "Another app might be able to.", symbol: "doc",
                           actionTitle: "Open in Default App") { NSWorkspace.shared.open(url) }
            }
        }
        .task(id: stamp) { document = .some(PDFDocument(url: url)) }
    }
}

private struct PDFPages: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.backgroundColor = TerminalTheme.shared.nsCanvas
        guard view.document !== document else { return }
        let page = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = document
        if let page, page > 0, let same = document.page(at: min(page, document.pageCount - 1)) { view.go(to: same) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PDFView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

// MARK: - Images

/// An image scaled down to fit the space. Pinch to zoom, or double-click to
/// switch between fitting and actual size. Animated GIFs play.
struct FittedImageView: NSViewRepresentable {
    let image: NSImage
    /// For drawings, which are as sharp at any size.
    var enlarges = false

    func makeNSView(context: Context) -> ZoomingImageScrollView {
        ZoomingImageScrollView()
    }

    func updateNSView(_ view: ZoomingImageScrollView, context: Context) {
        view.show(image, enlarges: enlarges)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ZoomingImageScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

nonisolated enum ImageFit {
    /// Clear space around an image that fits.
    static let margin: CGFloat = 20

    /// How much to scale an image so all of it shows. Never past its own
    /// size unless it `enlarges`, since a small icon would only blur.
    static func scale(image: CGSize, in space: CGSize, enlarges: Bool = false) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        let width = max(1, space.width - margin * 2), height = max(1, space.height - margin * 2)
        let fit = min(width / image.width, height / image.height)
        return enlarges ? fit : min(1, fit)
    }

    /// What a double-click goes to from fitting: actual size, or twice as
    /// big when fitting already shows at least that.
    static func zoomed(from fit: CGFloat) -> CGFloat { fit < 0.99 ? 1 : fit * 2 }
}

/// Resizes the image itself rather than using the scroll view's own
/// magnification, which would draw a big picture at full size first.
final class ZoomingImageScrollView: NSScrollView {
    private let imageView = BackedImageView()
    private var enlarges = false
    private(set) var scale: CGFloat = 1
    /// Follows the size of the tab until it's zoomed.
    private var fits = true

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = imageView
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked(_:)))
        click.numberOfClicksRequired = 2
        addGestureRecognizer(click)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: NSImage, enlarges: Bool) {
        guard imageView.image !== image || self.enlarges != enlarges else { return }
        // A new copy at the same size keeps the zoom.
        if imageView.image?.size != image.size { fits = true }
        self.enlarges = enlarges
        imageView.show(image)
        refit()
    }

    override func tile() {
        super.tile()
        refit()
    }

    private var fitScale: CGFloat {
        ImageFit.scale(image: imageView.image?.size ?? .zero, in: frame.size, enlarges: enlarges)
    }

    private func refit() {
        guard fits, frame.width > 0, frame.height > 0 else { return }
        resize(to: fitScale)
    }

    private func resize(to scale: CGFloat) {
        guard let size = imageView.image?.size else { return }
        self.scale = scale
        let next = NSSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        if imageView.frame.size != next { imageView.setFrameSize(next) }
    }

    /// Zooms, keeping what's under `point` (in the image view) where it is.
    private func zoom(to wanted: CGFloat, around point: NSPoint) {
        guard let size = imageView.image?.size, imageView.frame.width > 0, imageView.frame.height > 0 else { return }
        let fit = fitScale
        let most = max(fit, min(16, 16_000 / max(size.width, size.height, 1)))
        let next = min(max(wanted, fit), most)
        let unit = CGPoint(x: point.x / imageView.frame.width, y: point.y / imageView.frame.height)
        let offset = CGPoint(x: point.x - contentView.bounds.minX, y: point.y - contentView.bounds.minY)
        fits = next <= fit
        resize(to: next)
        let origin = NSPoint(x: unit.x * imageView.frame.width - offset.x, y: unit.y * imageView.frame.height - offset.y)
        let bounds = contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size))
        contentView.scroll(to: bounds.origin)
        reflectScrolledClipView(contentView)
    }

    func toggle(around point: NSPoint) {
        zoom(to: fits ? ImageFit.zoomed(from: fitScale) : fitScale, around: point)
    }

    @objc private func doubleClicked(_ click: NSClickGestureRecognizer) {
        toggle(around: click.location(in: imageView))
    }

    override func magnify(with event: NSEvent) {
        zoom(to: scale * (1 + event.magnification), around: imageView.convert(event.locationInWindow, from: nil))
    }

    override func smartMagnify(with event: NSEvent) {
        toggle(around: imageView.convert(event.locationInWindow, from: nil))
    }
}

/// Keeps a document smaller than the view in the middle of it.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame else { return rect }
        if document.width < rect.width { rect.origin.x = (document.width - rect.width) / 2 }
        if document.height < rect.height { rect.origin.y = (document.height - rect.height) / 2 }
        return rect
    }
}

/// The image, over gray checks where it's see-through, so a black icon
/// shows on a dark theme and a white one on a light theme.
private final class BackedImageView: NSView {
    private let picture = NSImageView()
    private var checks = false

    var image: NSImage? { picture.image }

    override init(frame: NSRect) {
        super.init(frame: frame)
        picture.imageScaling = .scaleAxesIndependently
        picture.animates = true
        picture.autoresizingMask = [.width, .height]
        // Its own size mustn't have a say in how big it's drawn.
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            picture.setContentCompressionResistancePriority(.init(1), for: axis)
            picture.setContentHuggingPriority(.init(1), for: axis)
        }
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: NSImage) {
        picture.image = image
        picture.frame = bounds
        checks = image.representations.contains { $0.hasAlpha || !($0 is NSBitmapImageRep) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard checks else { return }
        let area = dirtyRect.intersection(bounds)
        guard !area.isEmpty else { return }
        NSColor(white: 0.56, alpha: 1).setFill()
        area.fill()
        NSColor(white: 0.62, alpha: 1).setFill()
        let side: CGFloat = 8
        for row in Int(area.minY / side)...Int(area.maxY / side) {
            for column in Int(area.minX / side)...Int(area.maxX / side) where (row + column).isMultiple(of: 2) {
                NSRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side).intersection(area).fill()
            }
        }
    }
}
