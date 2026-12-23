import CoreGraphics
import Foundation
import QuartzCore

/// Where the circle opens from and how far it goes.
public struct SweepShape: Equatable, Sendable {
    /// How far through the gradient the circle's edge ends up, leaving room
    /// past it for the soft edge.
    public static let end = 0.91
    public static let softness = 0.075

    public let center: CGPoint
    /// The gradient's radius. At `end` of it, the circle has passed every
    /// corner of the window.
    public let radius: CGFloat

    /// `size` is the window's. `topIsZero` is for coordinates that count
    /// down from the top, as the iPhone's do, and not up from the bottom.
    public init(size: CGSize, goingDark: Bool, topIsZero: Bool = false) {
        let outside = size.height * 0.12
        center = CGPoint(x: size.width / 2, y: goingDark == topIsZero ? -outside : size.height + outside)
        radius = hypot(size.width / 2, size.height + outside) / Self.end
    }

    /// Gradient stops with the circle's edge at `edge`: open inside it, and
    /// covered past the soft edge.
    public static func maskStops(edge: Double) -> [Double] { [0, edge, edge + softness] }

    /// Stops for the glow on the rim: it builds up inside the edge, and is
    /// gone where the old look is whole again.
    public static func rimStops(edge: Double) -> [Double] {
        [max(0, edge - softness), edge + softness * 0.35, edge + softness * 0.6, edge + softness]
    }
}

/// The old look, with a circle opening in it that has a glowing rim: gold
/// coming up from the bottom for light, violet coming down from the top for
/// dark. Goes over a window whose look just changed. Core Animation runs
/// it, so it stays smooth while the main thread redraws what's underneath.
@MainActor
public final class SweepLayer {
    private static var duration: TimeInterval {
        #if DEBUG
        // BENCH_SWEEP_SECONDS=<seconds> slows it down, to look at frames.
        if let slow = ProcessInfo.processInfo.environment["BENCH_SWEEP_SECONDS"].flatMap(Double.init) { return slow }
        #endif
        return 0.9
    }

    private let mask = CAGradientLayer()
    private let rim = CAGradientLayer()

    /// Opens the circle in `old`, a layer showing the old look, and adds the
    /// rim to `host`, over it.
    public init(old: CALayer, in host: CALayer, size: CGSize, goingDark: Bool, topIsZero: Bool) {
        let shape = SweepShape(size: size, goingDark: goingDark, topIsZero: topIsZero)
        for gradient in [mask, rim] {
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.frame = CGRect(x: shape.center.x - shape.radius, y: shape.center.y - shape.radius,
                                    width: shape.radius * 2, height: shape.radius * 2)
        }
        func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat) -> CGColor {
            CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        }
        mask.colors = [color(0, 0, 0, 0), color(0, 0, 0, 0), color(0, 0, 0, 1)]
        let inner = goingDark ? color(0.36, 0.30, 0.95, 0.65) : color(1, 0.80, 0.36, 0.80)
        let outer = goingDark ? color(0.72, 0.52, 1, 0.75) : color(1, 0.50, 0.32, 0.70)
        rim.colors = [inner.copy(alpha: 0) ?? inner, inner, outer, outer.copy(alpha: 0) ?? outer]
        old.mask = mask
        host.addSublayer(rim)
    }

    /// Plays once. `finished` is for taking it all away again.
    public func play(finished: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { finished() } }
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
