import AppKit
import BenchKit
import SwiftUI

/// Plays when a window goes light or dark: a picture of the old look stays
/// on top, and a circle with a glowing rim opens in it onto the new one.
/// Light comes up from the bottom like a sunrise, and dark comes down from
/// the top.
///
/// It only covers the window for a moment. The window's look is still set
/// by `terminalColorScheme()` alone (see there for why), so with no picture,
/// or with motion set to Still, the window just switches.
struct AppearanceSweep: NSViewRepresentable {
    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ view: WatcherView, context: Context) {
        view.isOff = context.environment.motionLevel == .still
    }
    static func dismantleNSView(_ view: WatcherView, coordinator: ()) { view.stop() }

    /// Takes each window's picture ahead of a change that may flip its
    /// look. Call it before telling Ghostty: terminals redraw on their own
    /// thread, and would be in their new colors by the time the window
    /// flips.
    static func colorsWillChange() {
        for watcher in WatcherView.live.allObjects { watcher.keepPicture() }
    }

    /// Sits behind the window's content and watches the window's look. The
    /// window's and not the app's: a terminal theme can keep a window dark
    /// while the Mac goes light, or change it with the Mac staying put.
    final class WatcherView: NSView {
        static let live = NSHashTable<WatcherView>.weakObjects()

        var isOff = false
        /// Taken just ahead of a change, for the flip that may follow.
        private var kept: (picture: CGImage, at: TimeInterval)?
        private var observation: NSKeyValueObservation?
        private var isDark = false
        private var openedAt: TimeInterval = 0
        private weak var cover: SweepCover?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            isDark = window.effectiveAppearance.isDark
            openedAt = ProcessInfo.processInfo.systemUptime
            Self.live.add(self)
            observation = window.observe(\.effectiveAppearance) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.lookChanged() }
            }
        }

        func stop() {
            observation = nil
            kept = nil
            Self.live.remove(self)
            cover?.removeFromSuperview()
        }

        /// Whether anyone would see it. A new window can still be settling
        /// on its look, and that isn't a change.
        private var canPlay: Bool {
            guard let window, !isOff else { return false }
            return ProcessInfo.processInfo.systemUptime - openedAt > 1
                && window.isVisible && window.occlusionState.contains(.visible)
        }

        func keepPicture() {
            let now = ProcessInfo.processInfo.systemUptime
            // One change can come through here twice, and by the second
            // time the terminals may have moved on.
            if let kept, now - kept.at < 0.1 { return }
            guard canPlay, let window, let picture = WindowPicture.take(of: window) else { return }
            kept = (picture, now)
            // The flip follows within a few frames, if there is one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if self?.kept?.at == now { self?.kept = nil }
            }
        }

        private func lookChanged() {
            guard let window, window.effectiveAppearance.isDark != isDark else { return }
            isDark.toggle()
            let kept = kept
            self.kept = nil
            // With none kept, nothing has been redrawn yet, so what's on
            // screen is the old look. If a sweep is still going, it's in the
            // picture too, and the new one carries on from there.
            guard canPlay, let frame = window.contentView?.superview,
                  let picture = kept?.picture ?? WindowPicture.take(of: window) else { return }
            cover?.removeFromSuperview()
            let cover = SweepCover(frame: frame.bounds, picture: picture, goingDark: isDark)
            frame.addSubview(cover, positioned: .above, relativeTo: nil)
            cover.play()
            self.cover = cover
        }
    }
}

private final class SweepCover: NSView {
    private var sweep: SweepLayer?

    init(frame: NSRect, picture: CGImage, goingDark: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        guard let layer else { return }
        layer.masksToBounds = true
        let old = CALayer()
        old.frame = bounds
        old.contents = picture
        layer.addSublayer(old)
        sweep = SweepLayer(old: old, in: layer, size: frame.size, goingDark: goingDark, topIsZero: false)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // Clicks go to the window underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // The picture wouldn't fit any more.
    override func resize(withOldSuperviewSize oldSize: NSSize) {
        isHidden = true
    }

    func play() {
        sweep?.play { [weak self] in self?.removeFromSuperview() }
    }
}

/// A picture of one of Workbench's own windows as it is on screen, with the
/// terminals and web pages in it, which a view can't draw by itself.
private enum WindowPicture {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// CGWindowListCreateImage, looked up by name because the SDK no longer
    /// offers it. ScreenCaptureKit, its replacement, answers too late (the
    /// new look is on screen by then) and asks for screen recording, which
    /// an app's own windows don't need here. If macOS drops it, there's no
    /// sweep.
    private static let capture: Capture? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        .map { unsafeBitCast($0, to: Capture.self) }

    @MainActor static func take(of window: NSWindow) -> CGImage? {
        guard window.windowNumber > 0 else { return nil }
        let onlyThisWindow = CGWindowListOption.optionIncludingWindow.rawValue
        let options = CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
        return capture?(.null, onlyThisWindow, UInt32(window.windowNumber), options)?.takeRetainedValue()
    }
}
