import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
public typealias LoopColor = NSColor
public typealias LoopRepresentable = NSViewRepresentable
#else
import UIKit
public typealias LoopColor = UIColor
public typealias LoopRepresentable = UIViewRepresentable
#endif

/// The light around the message box while an agent starts. It leaves the
/// turning mark by the label, grows both ways around the border, slower the
/// longer it takes, and closes at the send button once the agent is ready.
///
/// Nobody knows how long a start takes, so the line never gets all the way
/// round on its own: it only nears the end, and closes when `closes` is set.
///
/// Core Animation plays it, like `LayerMotion`, so the app does no work
/// per frame. The Mac and the iPhone play the same one.
public struct StartingLoop: LoopRepresentable {
    var color: LoopColor
    /// The middle of the turning mark, from the box's top left.
    let mark: CGPoint
    /// How far the send button's middle is from the bottom of the box.
    let sendInset: CGFloat
    let cornerRadius: CGFloat
    let closes: Bool
    var pace = Pace.start

    /// The whole light, or the short one for a box that takes the cursor.
    enum Pace {
        case start, focus

        /// How long the line takes to close, and the closed border to fade.
        var closing: Double { self == .start ? StartingLoop.closing : 0.42 }
        var afterglow: Double { self == .start ? StartingLoop.afterglow : 0.5 }
        var ending: Double { closing + afterglow }

        /// How much of what was left of the way round is done, `part` of
        /// the way through closing. A start is already moving and speeds
        /// up; the short light sets off from nothing, so it eases in and out.
        func closed(at part: Double) -> Double {
            self == .start ? part * part : part * part * (3 - 2 * part)
        }
    }

    /// How long the line takes to close.
    public static let closing: Double = 0.36
    /// How long the closed border glows before it's gone.
    static let afterglow: Double = 0.95
    /// From being ready to there being nothing left to see.
    public static var ending: Double { closing + afterglow }

    public init(color: LoopColor, mark: CGPoint, sendInset: CGFloat, cornerRadius: CGFloat, closes: Bool) {
        self.color = color
        self.mark = mark
        self.sendInset = sendInset
        self.cornerRadius = cornerRadius
        self.closes = closes
    }

    /// The short light: once round from the middle of the leading edge to
    /// the send button, with a quicker, dimmer glow and no spill of light.
    init(focus color: LoopColor, sendInset: CGFloat, cornerRadius: CGFloat) {
        self.init(color: color, mark: .zero, sendInset: sendInset, cornerRadius: cornerRadius, closes: true)
        pace = .focus
    }

    #if os(macOS)
    public func makeNSView(context: Context) -> LoopView { LoopView() }
    public func updateNSView(_ view: LoopView, context: Context) { view.update(self) }
    #else
    public func makeUIView(context: Context) -> LoopView { LoopView() }
    public func updateUIView(_ view: LoopView, context: Context) {
        // Settled for the look in use: layers keep the color they're given,
        // and two that change with the look don't compare as equal.
        var loop = self
        loop.color = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: context.environment.colorScheme == .dark ? .dark : .light))
        view.update(loop)
    }
    #endif

    /// How much of the way round the line is, `time` seconds in.
    static func growth(at time: Double) -> Double {
        0.86 * (1 - exp(-max(0, time) / 1.9))
    }

    /// The border as two lines, one each way round, from the point on it
    /// nearest `start` to the one nearest `end`.
    static func halves(of size: CGSize, cornerRadius: CGFloat, inset: CGFloat, from start: CGPoint, to end: CGPoint) -> (LoopLine, LoopLine) {
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        let radius = max(0, min(cornerRadius - inset, min(rect.width, rect.height) / 2))
        var ring: [CGPoint] = []
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
            .flattened(threshold: 0.05)
            .applyWithBlock { element in
                switch element.pointee.type {
                case .moveToPoint, .addLineToPoint: ring.append(element.pointee.points[0])
                default: break
                }
            }
        if let first = ring.first, let last = ring.last, first == last { ring.removeLast() }

        /// Adds the nearest point of the ring to it, and says where it is.
        func split(near point: CGPoint) -> CGPoint {
            var best = (distance: CGFloat.infinity, after: 0, at: CGPoint.zero)
            for i in ring.indices {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                let (dx, dy) = (b.x - a.x, b.y - a.y)
                let long = dx * dx + dy * dy
                let part = long == 0 ? 0 : max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / long))
                let at = CGPoint(x: a.x + dx * part, y: a.y + dy * part)
                let distance = hypot(point.x - at.x, point.y - at.y)
                if distance < best.distance { best = (distance, i, at) }
            }
            ring.insert(best.at, at: best.after + 1)
            return best.at
        }
        let from = split(near: start), to = split(near: end)
        let first = ring.firstIndex(of: from) ?? 0
        let around = Array(ring[first...] + ring[..<first])
        let turn = around.firstIndex(of: to) ?? around.count - 1
        return (LoopLine(points: Array(around[...turn])),
                LoopLine(points: [from] + around[turn...].reversed()))
    }

    /// What the loop is showing, whichever kind of view it's in.
    @MainActor
    private struct Playback {
        private var loop: StartingLoop?
        /// When the line set off and when it began to close, so that a box
        /// that changes size partway picks the motion up where it was.
        private var started: CFTimeInterval?
        private var closed: CFTimeInterval?
        private var builtSize: CGSize?

        /// True when the layers need building again.
        mutating func update(_ new: StartingLoop) -> Bool {
            let now = CACurrentMediaTime()
            let old = loop
            loop = new
            if started == nil || (old?.closes == true && !new.closes) {
                started = now
                closed = nil
            }
            if new.closes, closed == nil { closed = now }
            guard old?.color != new.color || old?.mark != new.mark || old?.sendInset != new.sendInset
                || old?.cornerRadius != new.cornerRadius || old?.closes != new.closes else { return false }
            builtSize = nil
            return true
        }

        mutating func reset() { builtSize = nil }

        mutating func rebuildIfNeeded(in layer: CALayer, size: CGSize, scale: CGFloat) {
            // The mark is measured a moment after the first layout.
            guard let loop, let started, size.width > 0, size.height > 0,
                  loop.pace == .focus || loop.mark != .zero, builtSize != size else { return }
            builtSize = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            Builder(loop: loop, size: size, scale: scale, started: started, closed: closed).build(in: layer)
            CATransaction.commit()
        }
    }

    #if os(macOS)
    public final class LoopView: NSView {
        private var playback = Playback()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        public override var isFlipped: Bool { true }
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ new: StartingLoop) {
            if playback.update(new) { needsLayout = true }
        }

        public override func layout() {
            super.layout()
            rebuildIfNeeded()
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            playback.reset()
            rebuildIfNeeded()
        }

        public override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            playback.reset()
            rebuildIfNeeded()
        }

        private func rebuildIfNeeded() {
            guard let layer, let window else { return }
            playback.rebuildIfNeeded(in: layer, size: bounds.size, scale: window.backingScaleFactor)
        }
    }
    #else
    public final class LoopView: UIView {
        private var playback = Playback()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            clipsToBounds = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        func update(_ new: StartingLoop) {
            if playback.update(new) { setNeedsLayout() }
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            rebuildIfNeeded()
        }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            playback.reset()
            rebuildIfNeeded()
        }

        private func rebuildIfNeeded() {
            guard let window else { return }
            playback.rebuildIfNeeded(in: layer, size: bounds.size, scale: window.traitCollection.displayScale)
        }
    }
    #endif

    private struct Builder {
        let loop: StartingLoop
        let size: CGSize
        let scale: CGFloat
        let started: CFTimeInterval
        let closed: CFTimeInterval?

        func build(in layer: CALayer) {
            let (over, under) = StartingLoop.halves(
                of: size, cornerRadius: loop.cornerRadius, inset: 1, from: CGPoint(x: 0, y: loop.pace == .focus ? size.height / 2 : loop.mark.y),
                to: CGPoint(x: size.width, y: size.height - loop.sendInset))
            if closed != nil, loop.pace == .start { washes(in: layer) }
            for line in [over, under] {
                grow(line, in: layer)
                if closed != nil { flash(line, in: layer) }
            }
            if loop.pace == .start { spark(in: layer) }
        }

        /// The line itself, a soft glow along it, and a light at its head.
        private func grow(_ line: LoopLine, in layer: CALayer) {
            for (width, alpha) in [(8.0, 0.10), (2.0, 0.85)] {
                let stroke = stroke(line, width: width, alpha: alpha)
                stroke.strokeEnd = 0
                layer.addSublayer(stroke)
                travel("strokeEnd", on: stroke) { $0 }
                if closed != nil { fade(stroke, afterClosing: true) }
            }
            let head = glow(radius: 24, alpha: 0.75)
            head.position = line.point(at: 0)
            layer.addSublayer(head)
            travel("position", on: head) { Self.boxed(line.point(at: $0)) }
            if let closed {
                play("opacity", on: head, from: closed, lasting: loop.pace.closing) { $0 < 0.8 ? 1 : (1 - $0) / 0.2 }
            }
        }

        /// Follows the line's progress: growing, or closing from wherever
        /// it had got to.
        private func travel(_ key: String, on layer: CALayer, value: (Double) -> Any) {
            guard let closed else {
                // Past this the chat has given up on a quick start and the
                // loop is on its way out (see `startingGrace`).
                let whole = 12.0
                return play(key, on: layer, from: started, lasting: whole, steps: 360) { value(StartingLoop.growth(at: $0 * whole)) }
            }
            let reached = StartingLoop.growth(at: closed - started)
            play(key, on: layer, from: closed, lasting: loop.pace.closing, steps: 48) { value(reached + (1 - reached) * loop.pace.closed(at: $0)) }
        }

        /// The whole border lights up as the ends meet, then fades.
        private func flash(_ line: LoopLine, in layer: CALayer) {
            let strength = loop.pace == .start ? 1 : 0.5
            for (width, alpha) in [(14.0, 0.09), (7.0, 0.18), (2.0, 0.4)] {
                let stroke = stroke(line, width: width, alpha: alpha * strength)
                layer.addSublayer(stroke)
                fade(stroke, afterClosing: false)
            }
        }

        /// A little of that light falls inside the box and rises off it
        /// into the conversation.
        private func washes(in layer: CALayer) {
            let inside = CALayer()
            inside.frame = CGRect(origin: .zero, size: size)
            inside.cornerRadius = loop.cornerRadius
            inside.cornerCurve = .continuous
            inside.masksToBounds = true
            let pool = glow(radius: 1, alpha: 0.18)
            pool.frame = CGRect(x: size.width * 0.05, y: size.height * 0.2, width: size.width * 0.9, height: size.height * 1.6)
            inside.addSublayer(pool)
            layer.addSublayer(inside)
            fade(inside, afterClosing: false)

            let rise = min(size.width * 0.3, 190)
            let above = CALayer()
            above.frame = CGRect(x: 0, y: -rise, width: size.width, height: rise)
            above.masksToBounds = true
            let halo = glow(radius: 1, alpha: 0.16)
            halo.frame = CGRect(x: 0, y: 0, width: size.width, height: rise * 2)
            above.addSublayer(halo)
            layer.addSublayer(above)
            fade(above, afterClosing: false)
        }

        /// A short glow on the mark as the light leaves it.
        private func spark(in layer: CALayer) {
            let spark = glow(radius: 22, alpha: 0.55)
            spark.position = loop.mark
            spark.opacity = 0
            layer.addSublayer(spark)
            play("opacity", on: spark, from: started, lasting: 0.5) { sin(.pi * $0) }
        }

        // MARK: Pieces

        private static func boxed(_ point: CGPoint) -> NSValue {
            #if os(macOS)
            NSValue(point: point)
            #else
            NSValue(cgPoint: point)
            #endif
        }

        private func stroke(_ line: LoopLine, width: CGFloat, alpha: CGFloat) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.frame = CGRect(origin: .zero, size: size)
            layer.path = line.path
            layer.fillColor = nil
            layer.strokeColor = loop.color.withAlphaComponent(alpha).cgColor
            layer.lineWidth = width
            layer.lineJoin = .round
            layer.contentsScale = scale
            return layer
        }

        private func glow(radius: CGFloat, alpha: CGFloat) -> CAGradientLayer {
            let layer = CAGradientLayer()
            layer.type = .radial
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            layer.colors = [alpha, alpha * 0.4, 0].map { loop.color.withAlphaComponent($0).cgColor }
            layer.locations = [0, 0.4, 1]
            layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            layer.contentsScale = scale
            return layer
        }

        /// Fades out over the afterglow. `afterClosing` layers show while
        /// the line closes; the others appear as it does.
        private func fade(_ layer: CALayer, afterClosing: Bool) {
            guard let closed else { return }
            let whole = loop.pace.ending, meets = loop.pace.closing
            let hold = 0.15 * loop.pace.afterglow / StartingLoop.afterglow
            play("opacity", on: layer, from: closed, lasting: whole) { part in
                let after = part * whole - meets
                if after < 0 { return afterClosing ? 1 : max(0, 1 + after / 0.06) }
                let gone = max(0, min(1, (after - hold) / (hold * 5)))
                return (1 - gone) * (1 - gone)
            }
        }

        private func play(_ key: String, on layer: CALayer, from begin: CFTimeInterval, lasting duration: Double,
                          steps: Int = 60, _ value: (Double) -> Any) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = (0...steps).map { value(Double($0) / Double(steps)) }
            animation.duration = duration
            animation.beginTime = begin
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = .default
            layer.add(animation, forKey: key)
        }
    }
}

/// A line through points, which can say what's partway along it.
struct LoopLine {
    let points: [CGPoint]
    /// How far along each point is.
    private let reach: [CGFloat]

    init(points: [CGPoint]) {
        self.points = points
        var total: CGFloat = 0
        var reach: [CGFloat] = []
        for (i, point) in points.enumerated() {
            if i > 0 { total += hypot(point.x - points[i - 1].x, point.y - points[i - 1].y) }
            reach.append(total)
        }
        self.reach = reach
    }

    var length: CGFloat { reach.last ?? 0 }

    var path: CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        return path
    }

    func point(at part: Double) -> CGPoint {
        guard let first = points.first, let last = points.last else { return .zero }
        let wanted = length * CGFloat(part)
        guard wanted > 0 else { return first }
        guard let next = reach.firstIndex(where: { $0 >= wanted }), next > 0 else { return last }
        let span = reach[next] - reach[next - 1]
        let into = span == 0 ? 0 : (wanted - reach[next - 1]) / span
        let (a, b) = (points[next - 1], points[next])
        return CGPoint(x: a.x + (b.x - a.x) * into, y: a.y + (b.y - a.y) * into)
    }
}
