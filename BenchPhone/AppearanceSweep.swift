import BenchKit
import SwiftUI

/// Plays when the app goes light or dark, as on the Mac: a picture of the
/// old look stays on top, and a circle with a glowing rim opens in it onto
/// the new one. Light comes up from the bottom, dark down from the top.
///
/// It covers the whole window, so sheets are part of it. With Reduce Motion
/// on, the app just switches.
struct AppearanceSweep: UIViewRepresentable {
    func makeUIView(context: Context) -> WatcherView { WatcherView() }
    func updateUIView(_ view: WatcherView, context: Context) {}
    static func dismantleUIView(_ view: WatcherView, coordinator: ()) { view.stop() }

    /// Sits behind the app's content and watches the window's look, which
    /// the iPhone sets, or the Mac's theme when matching it.
    final class WatcherView: UIView {
        private var registration: (any UITraitChangeRegistration)?
        private weak var watched: UIWindow?
        private weak var cover: SweepCover?
        private var isDark = false
        private var openedAt: TimeInterval = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window !== watched else { return }
            stop()
            guard let window else { return }
            watched = window
            isDark = window.traitCollection.userInterfaceStyle == .dark
            openedAt = ProcessInfo.processInfo.systemUptime
            registration = window.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIWindow, _) in
                self?.lookChanged()
            }
        }

        func stop() {
            if let registration { watched?.unregisterForTraitChanges(registration) }
            registration = nil
            watched = nil
            cover?.removeFromSuperview()
        }

        private func lookChanged() {
            guard let window = watched else { return }
            let nowDark = window.traitCollection.userInterfaceStyle == .dark
            guard nowDark != isDark else { return }
            isDark = nowDark
            // In the background, iOS flips the app both ways to take its
            // pictures for the app switcher. And a window that just opened
            // can still be settling on its look.
            guard window.windowScene?.activationState != .background, UIApplication.shared.applicationState != .background,
                  !UIAccessibility.isReduceMotionEnabled,
                  ProcessInfo.processInfo.systemUptime - openedAt > 1,
                  // What's on screen now, which is still the old look. A
                  // sweep still going is in it too, and carries on from there.
                  let picture = window.snapshotView(afterScreenUpdates: false) else { return }
            cover?.removeFromSuperview()
            let cover = SweepCover(frame: window.bounds, picture: picture, goingDark: isDark)
            window.addSubview(cover)
            cover.play()
            self.cover = cover
        }
    }
}

private final class SweepCover: UIView {
    private let sweep: SweepLayer
    private let size: CGSize

    init(frame: CGRect, picture: UIView, goingDark: Bool) {
        size = frame.size
        let host = CALayer()
        sweep = SweepLayer(old: picture.layer, in: host, size: frame.size, goingDark: goingDark, topIsZero: true)
        super.init(frame: frame)
        // Touches go to the app underneath.
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.frame = bounds
        addSubview(picture)
        host.frame = bounds
        layer.addSublayer(host)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // Turned or unfolded, so the picture doesn't fit any more.
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != size { isHidden = true }
    }

    func play() {
        sweep.play { [weak self] in self?.removeFromSuperview() }
    }
}
