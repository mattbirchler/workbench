import BenchKit
import SwiftUI

/// A hint of the website's night forest along the foot of a start page: a
/// mist in the project's color, pines cut out of it, a few birches at each
/// side, and fireflies over them.
///
/// It's drawn from the theme's own colors, not from the site's painting, so
/// it sits in a light theme as well as a dark one. Only the fireflies move.
struct StartPageForest: View {
    let palette: CompanionPalette
    /// The project's color, which the mist takes.
    let tint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionLevel) private var motionLevel

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        GeometryReader { proxy in
            // A short page has no room under its buttons.
            if proxy.size.height >= 440 {
                ZStack {
                    Canvas { context, size in
                        draw(in: &context, size: size)
                    }
                    // The fireflies are small and slow enough to keep
                    // moving under Calm. Still stops them.
                    LayerMotion(kind: .fireflies(NSColor(firefly), moving: motionLevel != .still))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Warm lamplight on a dark page, a deeper amber on a light one.
    private var firefly: Color {
        isDark ? RGB(hex: 0xFFDCA8).color : RGB(hex: 0xD9861F).color
    }

    // MARK: Drawing

    /// The design is 230 points tall. A shorter page gets a smaller forest.
    private static func height(in size: CGSize) -> CGFloat {
        min(230, size.height * 0.27)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let height = Self.height(in: size)
        let unit = height / 230
        let floor = size.height

        let mist = Gradient(stops: [.init(color: tint.opacity(isDark ? 0.16 : 0.13), location: 0),
                                    .init(color: tint.opacity(isDark ? 0.07 : 0.05), location: 0.45),
                                    .init(color: tint.opacity(0), location: 1)])
        context.fill(Path(CGRect(x: 0, y: floor - height, width: size.width, height: height)),
                     with: .linearGradient(mist, startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: floor - height)))

        // The far pines let the mist through; the near ones stand in front
        // of it. On a dark page they are the page's own color and darker,
        // on a light one a wash of its ink.
        let far = pines(layer: 0, spacing: 31, heights: 28...54, sides: 0.5, ground: 38, size: size, unit: unit)
        let near = pines(layer: 1, spacing: 67, heights: 46...82, sides: 1.3, ground: 16, size: size, unit: unit)
        if isDark {
            context.fill(far, with: .color(palette.canvas.opacity(0.72)))
        } else {
            context.fill(far, with: .color(palette.ink.opacity(0.06)))
        }
        // Three birches at each side, among the pines and above them.
        let stand: [(x: CGFloat, height: CGFloat, lean: CGFloat)] = [
            (38, 176, 7), (66, 142, -5), (101, 118, 6), (-93, 126, -6), (-58, 168, 5), (-29, 138, -7),
        ]
        for (index, tree) in stand.enumerated() {
            birch(index, x: tree.x < 0 ? size.width + tree.x * unit : tree.x * unit, base: floor - 5 * unit,
                  height: tree.height * unit, lean: tree.lean * unit, unit: unit, in: &context)
        }
        if isDark {
            context.fill(near, with: .color(palette.canvas))
            context.fill(near, with: .color(.black.opacity(0.24)))
        } else {
            context.fill(near, with: .color(palette.canvas))
            context.fill(near, with: .color(palette.ink.opacity(0.13)))
        }
    }

    /// A row of pines on gently rolling ground, as one shape. The trees
    /// are placed by their number in the row, so widening the window adds
    /// trees at the end and leaves the others where they were.
    private func pines(layer: Int, spacing: CGFloat, heights: ClosedRange<CGFloat>, sides: CGFloat, ground: CGFloat,
                       size: CGSize, unit: CGFloat) -> Path {
        func groundLine(_ x: CGFloat) -> CGFloat {
            size.height - (ground + 3 * sin(x / 90 + CGFloat(layer) * 2.1) + 2 * sin(x / 37 + CGFloat(layer))) * unit
        }
        // The ground runs right to left so it winds the same way as the
        // trees. The other way, a tree's foot would cut a hole in it.
        var path = Path()
        path.move(to: CGPoint(x: size.width + 12, y: size.height))
        for x in stride(from: size.width + 12, through: -12, by: -12) {
            path.addLine(to: CGPoint(x: x, y: groundLine(x)))
        }
        path.addLine(to: CGPoint(x: -12, y: size.height))
        path.closeSubpath()

        let step = spacing * max(unit, 0.6)
        for index in 0...Int(size.width / step) {
            let random = Chance(index, layer)
            let x = (CGFloat(index) + random.next(0.1, 0.9)) * step
            // Taller toward the sides, like the trees that frame the
            // site's hero.
            let side = pow(abs(x / size.width - 0.5) * 2, 1.6)
            let height = random.next(heights.lowerBound, heights.upperBound) * (1 + sides * min(side, 1)) * unit
            path.addPath(pine(x: x, base: groundLine(x) + 2 * unit, height: height, random: random))
        }
        return path
    }

    /// One pine: tiers of drooping boughs, each wider than the one above,
    /// with a ragged lower edge and a thin spire at the top. Every tier
    /// winds the same way as the ground, so overlaps join instead of
    /// cutting holes.
    private func pine(x: CGFloat, base: CGFloat, height: CGFloat, random: Chance) -> Path {
        let tiers = max(5, Int((height / 11).rounded()))
        let half = height * random.next(0.27, 0.33)
        let lean = random.next(-0.015, 0.015) * height
        let top = base - height
        var path = Path()
        // The spire.
        let spire = height * 0.1
        path.move(to: CGPoint(x: x + lean, y: top - spire))
        path.addLine(to: CGPoint(x: x + lean - 0.9, y: top + 2))
        path.addLine(to: CGPoint(x: x + lean + 0.9, y: top + 2))
        path.closeSubpath()

        for tier in 0..<tiers {
            let a = CGFloat(tier) / CGFloat(tiers), b = CGFloat(tier + 1) / CGFloat(tiers)
            // Tiers bunch up toward the top, as on a real spruce.
            let y0 = top + height * 0.92 * pow(a, 1.15), y1 = top + height * 0.92 * pow(b, 1.15) + height * 0.06
            let depth = y1 - y0
            let cx = x + lean * (1 - a)
            let reachBase = half * (0.18 + 0.82 * pow(b, 0.85))
            func side(_ s: CGFloat) -> [CGPoint] {
                let r = reachBase * random.next(0.88, 1.1)
                let droop = depth * random.next(0.08, 0.22)
                return [CGPoint(x: cx + s * r * 0.22, y: y0 + depth * 0.8),
                        CGPoint(x: cx + s * r, y: y1 + droop),
                        CGPoint(x: cx + s * r * 0.74, y: y1 - depth * 0.07),
                        CGPoint(x: cx + s * r * 0.52, y: y1 + droop * 0.45),
                        CGPoint(x: cx + s * r * 0.28, y: y1 - depth * 0.05)]
            }
            let left = side(-1), right = side(1)
            path.move(to: CGPoint(x: cx, y: y0))
            path.addQuadCurve(to: left[1], control: left[0])
            path.addLines(Array(left[1...]))
            path.addLine(to: CGPoint(x: cx, y: y1))
            path.addLines(right[1...].reversed())
            path.addQuadCurve(to: CGPoint(x: cx, y: y0), control: right[0])
            path.closeSubpath()
        }
        // A short trunk under the lowest boughs.
        let trunk = max(1.4, height * 0.025)
        path.move(to: CGPoint(x: x - trunk, y: base - height * 0.06))
        path.addLine(to: CGPoint(x: x - trunk * 1.4, y: base + 4))
        path.addLine(to: CGPoint(x: x + trunk * 1.4, y: base + 4))
        path.addLine(to: CGPoint(x: x + trunk, y: base - height * 0.06))
        path.closeSubpath()
        return path
    }

    /// A birch: a pale trunk with a gentle bend, dark rough bark at its
    /// foot, black lenticels and branch scars up its length, and upswept
    /// branches with fine shoots weeping from them, hung with leaves.
    private func birch(_ index: Int, x: CGFloat, base: CGFloat, height: CGFloat, lean: CGFloat, unit: CGFloat,
                       in context: inout GraphicsContext) {
        let random = Chance(index, 7)
        let wobble = random.next(-3, 3) * unit, phase = random.next(0, .pi)
        // 0 at the foot, 1 at the tip.
        func spot(_ t: CGFloat) -> CGPoint {
            CGPoint(x: x + lean * t * t + wobble * sin(t * .pi * 1.6 + phase) - wobble * sin(phase), y: base - height * t)
        }
        func width(_ t: CGFloat) -> CGFloat {
            let flare = t < 0.05 ? (0.05 - t) * 30 : 0
            return (6 - 5 * pow(t, 0.8) + flare) * unit
        }

        // Branches and the shoots that hang from them.
        var branches = Path(), shoots = Path(), leaves = Path(), brightLeaves = Path()
        var scars: [CGFloat] = []
        func addLeaf(at center: CGPoint, tilt: CGFloat) {
            let long = random.next(1.8, 3) * unit
            var leaf = Path()
            leaf.move(to: CGPoint(x: 0, y: -long / 2))
            leaf.addQuadCurve(to: CGPoint(x: 0, y: long / 2), control: CGPoint(x: long * 0.45, y: -long * 0.1))
            leaf.addQuadCurve(to: CGPoint(x: 0, y: -long / 2), control: CGPoint(x: -long * 0.45, y: -long * 0.1))
            let placed = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: tilt)
            if random.next(0, 1) < 0.3 {
                brightLeaves.addPath(leaf, transform: placed)
            } else {
                leaves.addPath(leaf, transform: placed)
            }
        }
        let count = 6 + Int(random.next(0, 3))
        for branch in 0..<count {
            let t = 0.4 + 0.55 * (CGFloat(branch) + random.next(0, 0.8)) / CGFloat(count)
            let from = spot(t)
            let out: CGFloat = branch % 2 == 0 ? -1 : 1
            // Birch branches leave the trunk at an angle and turn upward
            // toward their ends.
            let reach = random.next(18, 32) * (1.3 - t * 0.7) * unit
            let end = CGPoint(x: from.x + out * reach * random.next(0.65, 0.85), y: from.y - reach * random.next(0.75, 1))
            branches.move(to: from)
            branches.addQuadCurve(to: end, control: CGPoint(x: from.x + out * reach * 0.55, y: from.y - reach * 0.3))
            if t < 0.8 { scars.append(t) }
            // Fine shoots leave the outer half of the branch and hang.
            let shootCount = 2 + Int(random.next(0, 2))
            for _ in 0..<shootCount {
                let along = random.next(0.45, 1)
                let start = CGPoint(x: from.x + (end.x - from.x) * along,
                                    y: from.y + (end.y - from.y) * along)
                let fall = random.next(10, 30) * unit * (0.5 + along * 0.6)
                let drift = out * random.next(1, 7) * unit
                let tip = CGPoint(x: start.x + drift, y: start.y + fall)
                let control = CGPoint(x: start.x + drift * 1.4 + out * 2 * unit, y: start.y - fall * 0.1)
                shoots.move(to: start)
                shoots.addQuadCurve(to: tip, control: control)
                // A few leaves along the lower part of the shoot.
                for _ in 0..<Int(fall / unit / 4) {
                    let s = random.next(0.4, 1)
                    let px = (1 - s) * (1 - s) * start.x + 2 * (1 - s) * s * control.x + s * s * tip.x
                    let py = (1 - s) * (1 - s) * start.y + 2 * (1 - s) * s * control.y + s * s * tip.y
                    addLeaf(at: CGPoint(x: px + random.next(-2, 2) * unit, y: py), tilt: random.next(-0.5, 0.5))
                }
            }
            // A loose cloud of leaves around the outer half of the branch,
            // thickest near its end and hanging a little below it.
            for _ in 0..<Int(reach / unit * 2.2) {
                let along = random.next(0.35, 1)
                let middle = CGPoint(x: from.x + (end.x - from.x) * along, y: from.y + (end.y - from.y) * along)
                let spread = reach * 0.42
                let dx = (random.next(-1, 1) + random.next(-1, 1)) / 2 * spread
                let dy = (random.next(-0.8, 1.2) + random.next(-0.8, 1.2)) / 2 * spread
                addLeaf(at: CGPoint(x: middle.x + dx, y: middle.y + dy), tilt: random.next(-1.2, 1.2))
            }
        }

        var trunk = Path()
        let steps = stride(from: CGFloat(0), through: 1, by: 0.05)
        trunk.addLines(steps.map { CGPoint(x: spot($0).x - width($0) / 2, y: spot($0).y) }
            + steps.reversed().map { CGPoint(x: spot($0).x + width($0) / 2, y: spot($0).y) })
        trunk.closeSubpath()

        // The shaded side: the right third of the trunk.
        var shade = Path()
        shade.addLines(steps.map { CGPoint(x: spot($0).x + width($0) * 0.12, y: spot($0).y) }
            + steps.reversed().map { CGPoint(x: spot($0).x + width($0) / 2, y: spot($0).y) })
        shade.closeSubpath()

        // Rough dark bark at the foot, with a ragged top edge.
        var foot = Path()
        let footTop = random.next(0.07, 0.12)
        let footSteps = stride(from: CGFloat(0), through: 1, by: 0.125)
        foot.addLines(footSteps.map { u in
            let t = footTop + (u.truncatingRemainder(dividingBy: 0.25) < 0.125 ? 0.025 : -0.01)
            return CGPoint(x: spot(t).x - width(t) / 2 + width(t) * u, y: spot(t).y)
        })
        foot.addLine(to: CGPoint(x: spot(0).x + width(0) / 2, y: base + 2))
        foot.addLine(to: CGPoint(x: spot(0).x - width(0) / 2, y: base + 2))
        foot.closeSubpath()

        // Lenticels: short dark dashes across the bark, some in pairs.
        var marks = Path()
        var t = footTop + random.next(0.02, 0.05)
        while t < 0.9 {
            let center = spot(t), w = width(t)
            let length = w * random.next(0.25, 0.7)
            let start = center.x - w / 2 + random.next(0, w - length)
            marks.move(to: CGPoint(x: start, y: center.y))
            marks.addLine(to: CGPoint(x: start + length, y: center.y + random.next(-0.4, 0.4) * unit))
            if random.next(0, 1) < 0.3 {
                let next = center.y - 1.6 * unit
                marks.move(to: CGPoint(x: start + length * 0.2, y: next))
                marks.addLine(to: CGPoint(x: start + length * 0.8, y: next))
            }
            t += random.next(0.03, 0.06)
        }
        // A dark chevron under each low branch, where the bark scars.
        var eyes = Path()
        for scar in scars {
            let center = spot(scar - 0.015), w = width(scar)
            eyes.move(to: CGPoint(x: center.x - w / 2, y: center.y - w * 0.5))
            eyes.addQuadCurve(to: CGPoint(x: center.x + w / 2, y: center.y - w * 0.5), control: CGPoint(x: center.x, y: center.y + w * 0.9))
            eyes.addQuadCurve(to: CGPoint(x: center.x - w / 2, y: center.y - w * 0.5), control: CGPoint(x: center.x, y: center.y + w * 0.1))
            eyes.closeSubpath()
        }

        let branchLine = StrokeStyle(lineWidth: max(0.95 * unit, 0.7), lineCap: .round)
        let shootLine = StrokeStyle(lineWidth: max(0.6 * unit, 0.5), lineCap: .round)
        let markLine = StrokeStyle(lineWidth: 1.1 * unit, lineCap: .round)
        if isDark {
            context.stroke(shoots, with: .color(palette.ink.opacity(0.14)), style: shootLine)
            context.stroke(branches, with: .color(palette.ink.opacity(0.32)), style: branchLine)
            context.fill(leaves, with: .color(tint.opacity(0.3)))
            context.fill(leaves, with: .color(palette.ink.opacity(0.08)))
            context.fill(brightLeaves, with: .color(palette.ink.opacity(0.24)))
            // Over the page's own color first, so the trees behind the
            // trunk don't show through it.
            context.fill(trunk, with: .color(palette.canvas))
            context.fill(trunk, with: .color(palette.ink.opacity(0.5)))
            context.fill(shade, with: .color(palette.canvas.opacity(0.32)))
            context.fill(foot, with: .color(palette.canvas.opacity(0.75)))
            context.fill(eyes, with: .color(palette.canvas.opacity(0.85)))
            context.stroke(marks, with: .color(palette.canvas.opacity(0.85)), style: markLine)
        } else {
            context.stroke(shoots, with: .color(palette.ink.opacity(0.14)), style: shootLine)
            context.stroke(branches, with: .color(palette.ink.opacity(0.3)), style: branchLine)
            context.fill(leaves, with: .color(tint.opacity(0.3)))
            context.fill(brightLeaves, with: .color(tint.opacity(0.16)))
            context.fill(trunk, with: .color(.white))
            context.fill(shade, with: .color(palette.ink.opacity(0.07)))
            context.stroke(trunk, with: .color(palette.ink.opacity(0.2)), lineWidth: 0.6)
            context.fill(foot, with: .color(palette.ink.opacity(0.5)))
            context.fill(eyes, with: .color(palette.ink.opacity(0.6)))
            context.stroke(marks, with: .color(palette.ink.opacity(0.55)), style: markLine)
        }
    }
}

/// Numbers that look random but are the same every time for the same tree,
/// so the forest doesn't change between one drawing and the next.
private final class Chance {
    private var state: UInt64

    init(_ index: Int, _ salt: Int) {
        state = UInt64(truncatingIfNeeded: index) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(truncatingIfNeeded: salt) &* 0xD1B5_4A32_D192_ED03 &+ 0x2545_F491
    }

    func next(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return low + (high - low) * CGFloat(z >> 11) / CGFloat(1 << 53)
    }
}
