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

/// Where the circle opens from and how far it goes.
nonisolated struct SweepShape: Equatable {
    /// How far through the gradient the circle's edge ends up, leaving room
    /// past it for the soft edge.
    static let end = 0.91
    static let softness = 0.075

    let center: CGPoint
    /// The gradient's radius. At `end` of it, the circle has passed every
    /// corner of the window.
    let radius: CGFloat

    /// `size` is the window's, measured from its bottom left.
    init(size: CGSize, goingDark: Bool) {
        let outside = size.height * 0.12
        center = CGPoint(x: size.width / 2, y: goingDark ? size.height + outside : -outside)
        radius = hypot(size.width / 2, size.height + outside) / Self.end
    }

    /// Gradient stops with the circle's edge at `edge`: open inside it, and
    /// covered past the soft edge.
    static func maskStops(edge: Double) -> [Double] { [0, edge, edge + softness] }

    /// Stops for the glow on the rim: it builds up inside the edge, and is
    /// gone where the old look is whole again.
    static func rimStops(edge: Double) -> [Double] {
        [max(0, edge - softness), edge + softness * 0.35, edge + softness * 0.6, edge + softness]
    }
}

/// The old look, with the circle opening in it. Core Animation runs it, so
/// it stays smooth while the main thread redraws the window underneath.
private final class SweepCover: NSView {
    private static var duration: TimeInterval {
        #if DEBUG
        // BENCH_SWEEP_SECONDS=<seconds> slows it down, to look at frames.
        if let slow = ProcessInfo.processInfo.environment["BENCH_SWEEP_SECONDS"].flatMap(Double.init) { return slow }
        #endif
        return 0.9
    }

    private let mask = CAGradientLayer()
    private let rim = CAGradientLayer()

    init(frame: NSRect, picture: CGImage, goingDark: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        let shape = SweepShape(size: frame.size, goingDark: goingDark)
        let circle = CGRect(x: shape.center.x - shape.radius, y: shape.center.y - shape.radius,
                            width: shape.radius * 2, height: shape.radius * 2)
        for gradient in [mask, rim] {
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.frame = circle
        }
        mask.colors = [CGColor.clear, CGColor.clear, CGColor.black]
        let glow: [NSColor] = goingDark
            ? [.init(srgbRed: 0.36, green: 0.30, blue: 0.95, alpha: 0.65), .init(srgbRed: 0.72, green: 0.52, blue: 1, alpha: 0.75)]
            : [.init(srgbRed: 1, green: 0.80, blue: 0.36, alpha: 0.80), .init(srgbRed: 1, green: 0.50, blue: 0.32, alpha: 0.70)]
        rim.colors = [glow[0].withAlphaComponent(0).cgColor, glow[0].cgColor, glow[1].cgColor,
                      glow[1].withAlphaComponent(0).cgColor]

        let old = CALayer()
        old.frame = bounds
        old.contents = picture
        old.mask = mask
        mask.frame = circle
        layer?.addSublayer(old)
        layer?.addSublayer(rim)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // Clicks go to the window underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // The picture wouldn't fit any more.
    override func resize(withOldSuperviewSize oldSize: NSSize) {
        isHidden = true
    }

    func play() {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
        animate(mask, SweepShape.maskStops)
        animate(rim, SweepShape.rimStops)
        CATransaction.commit()
    }

    private func animate(_ gradient: CAGradientLayer, _ stops: (Double) -> [Double]) {
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = stops(0)
        animation.toValue = stops(SweepShape.end)
        animation.duration = Self.duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.35, 1)
        gradient.locations = stops(SweepShape.end).map { NSNumber(value: $0) }
        gradient.add(animation, forKey: "sweep")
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
