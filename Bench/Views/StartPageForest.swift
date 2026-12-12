import BenchKit
import SwiftUI

/// A hint of the website's night forest along the foot of a start page: a
/// mist in the project's color, pines cut out of it, a few birches at each
/// side, and fireflies over them.
///
/// It's drawn from the theme's own colors, not from the site's painting, so
/// it sits in a light theme as well as a dark one. The forest follows the
/// time of year: fresh leaves and catkins in spring, full crowns and grass
/// in summer, gold leaves falling in autumn, and bare birches, snow-laden
/// pines and falling snow in winter.
struct StartPageForest: View {
    let palette: CompanionPalette
    /// The project's color, which the mist takes.
    let tint: Color
    var season: ForestSeason = .current()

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
                    // The fireflies, flakes and leaves are small and slow
                    // enough to keep moving under Calm. Still stops them.
                    LayerMotion(kind: motion)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Fireflies on spring and summer nights, a few leaves coming down in
    /// autumn, and snow in winter.
    private var motion: LayerMotion.Kind {
        let moving = motionLevel != .still
        switch season {
        case .spring, .summer:
            // Warm lamplight on a dark page, a deeper amber on a light one.
            let firefly = isDark ? RGB(hex: 0xFFDCA8).color : RGB(hex: 0xD9861F).color
            return .fireflies(NSColor(firefly), moving: moving)
        case .fall:
            return .drift(NSColor(leafColors?.main ?? .orange), count: 9, size: 5, leaves: true, moving: moving)
        case .winter:
            let flake = isDark ? Color.white : RGB(hex: 0xA7B3C2).color
            return .drift(NSColor(flake), count: 46, size: 3, moving: moving)
        }
    }

    /// The birch leaves' two colors, or nil in winter, when they're bare.
    private var leafColors: (main: Color, bright: Color)? {
        switch season {
        case .spring: isDark ? (RGB(hex: 0x9CD46A).color, RGB(hex: 0xD2EDA0).color)
            : (RGB(hex: 0x7DBA4C).color, RGB(hex: 0xA9D67A).color)
        case .summer: isDark ? (RGB(hex: 0x4E9E55).color, RGB(hex: 0x8CCB7A).color)
            : (RGB(hex: 0x3F8A47).color, RGB(hex: 0x6FB463).color)
        case .fall: isDark ? (RGB(hex: 0xE3A732).color, RGB(hex: 0xE0702C).color)
            : (RGB(hex: 0xD9952A).color, RGB(hex: 0xCC5F24).color)
        case .winter: nil
        }
    }

    /// How full the birch crowns are: thin new leaves in spring, a few
    /// already gone in autumn.
    private var leafiness: CGFloat {
        switch season {
        case .spring: 0.55
        case .summer: 1
        case .fall: 0.8
        case .winter: 0
        }
    }

    private var snowColor: Color { isDark ? Color(white: 0.93) : .white }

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
            context.fill(far.trees, with: .color(palette.canvas.opacity(0.72)))
        } else {
            context.fill(far.trees, with: .color(palette.ink.opacity(0.06)))
        }
        if season == .winter {
            context.fill(far.snow, with: .color(snowColor.opacity(isDark ? 0.14 : 0.7)))
        }
        // Three birches at each side, among the pines and above them.
        let stand: [(x: CGFloat, height: CGFloat, lean: CGFloat)] = [
            (38, 176, 7), (66, 142, -5), (101, 118, 6), (-93, 126, -6), (-58, 168, 5), (-29, 138, -7),
        ]
        for (index, tree) in stand.enumerated() {
            birch(index, x: tree.x < 0 ? size.width + tree.x * unit : tree.x * unit, base: floor - 5 * unit,
                  height: tree.height * unit, lean: tree.lean * unit, unit: unit, in: &context)
        }
        let nearColor = isDark ? Color.black.opacity(0.24) : palette.ink.opacity(0.13)
        context.fill(near.trees, with: .color(palette.canvas))
        context.fill(near.trees, with: .color(nearColor))
        switch season {
        case .winter:
            context.fill(near.snow, with: .color(snowColor.opacity(isDark ? 0.42 : 1)))
            snowyGround(size: size, unit: unit, in: &context)
        case .fall:
            fallenLeaves(size: size, unit: unit, in: &context)
        case .spring, .summer:
            grass(size: size, unit: unit, color: nearColor, in: &context)
        }
    }

    /// A blanket of snow along the bottom, deeper in drifts, that the
    /// trees stand in.
    private func snowyGround(size: CGSize, unit: CGFloat, in context: inout GraphicsContext) {
        func depth(_ x: CGFloat) -> CGFloat {
            let drifts = 4 * max(0, sin(x / 71 + 1.3)) + 2.5 * sin(x / 29) + 1.5 * sin(x / 13 + 0.7)
            return (11 + drifts) * unit
        }
        var path = Path()
        path.move(to: CGPoint(x: size.width + 8, y: size.height))
        var edge = Path()
        for x in stride(from: size.width + 8, through: -8, by: -6) {
            let point = CGPoint(x: x, y: size.height - depth(x))
            path.addLine(to: point)
            if x == size.width + 8 { edge.move(to: point) } else { edge.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: -8, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(palette.canvas))
        if isDark {
            // Brightest at its crest, falling into shadow toward the bottom.
            let drift = Gradient(colors: [snowColor.opacity(0.34), snowColor.opacity(0.14)])
            context.fill(path, with: .linearGradient(drift, startPoint: CGPoint(x: 0, y: size.height - 16 * unit),
                                                     endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(edge, with: .color(snowColor.opacity(0.45)), lineWidth: 0.8)
        } else {
            context.fill(path, with: .color(.white))
            context.stroke(edge, with: .color(palette.ink.opacity(0.12)), lineWidth: 0.8)
        }
    }

    /// Autumn leaves scattered over the ground in front of the trees.
    private func fallenLeaves(size: CGSize, unit: CGFloat, in context: inout GraphicsContext) {
        guard let colors = leafColors else { return }
        let random = Chance(41, 3)
        var gold = Path(), rust = Path()
        for _ in 0..<Int(size.width / 6) {
            let center = CGPoint(x: random.next(0, size.width), y: size.height - random.next(1, 12) * unit)
            let long = random.next(2.4, 3.8) * unit
            let leaf = Path(ellipseIn: CGRect(x: -long / 2, y: -long * 0.28, width: long, height: long * 0.56))
            let placed = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: random.next(-0.5, 0.5))
            if random.next(0, 1) < 0.35 { rust.addPath(leaf, transform: placed) } else { gold.addPath(leaf, transform: placed) }
        }
        context.fill(gold, with: .color(colors.main.opacity(isDark ? 0.5 : 0.6)))
        context.fill(rust, with: .color(colors.bright.opacity(isDark ? 0.45 : 0.5)))
    }

    /// Tufts of grass along the front, in the near trees' color, with
    /// small flowers among them in spring.
    private func grass(size: CGSize, unit: CGFloat, color: Color, in context: inout GraphicsContext) {
        let random = Chance(17, 5)
        var blades = Path(), flowers = Path()
        var x = random.next(0, 20) * unit
        while x < size.width {
            // On the near row's ground, so the tufts show against the mist.
            let ground = Self.groundLine(x, layer: 1, ground: 16, size: size, unit: unit) + random.next(0, 2) * unit
            for _ in 0..<Int(random.next(5, 10)) {
                let foot = CGPoint(x: x + random.next(-4, 4) * unit, y: ground + 3 * unit)
                let tall = random.next(7, 14) * unit, bend = random.next(-4, 4) * unit
                blades.move(to: CGPoint(x: foot.x - 0.8 * unit, y: foot.y))
                blades.addQuadCurve(to: CGPoint(x: foot.x + bend, y: foot.y - tall),
                                    control: CGPoint(x: foot.x, y: foot.y - tall * 0.6))
                blades.addQuadCurve(to: CGPoint(x: foot.x + 0.8 * unit, y: foot.y),
                                    control: CGPoint(x: foot.x + 0.4 * unit, y: foot.y - tall * 0.5))
                blades.closeSubpath()
            }
            if season == .spring, random.next(0, 1) < 0.5 {
                let r = random.next(1, 1.6) * unit
                flowers.addEllipse(in: CGRect(x: x + random.next(-4, 4) * unit - r, y: ground - random.next(1, 5) * unit - r,
                                              width: r * 2, height: r * 2))
            }
            x += random.next(10, 30) * unit
        }
        context.fill(blades, with: .color(palette.canvas))
        context.fill(blades, with: .color(color))
        let bloom = isDark ? RGB(hex: 0xF3E6F0).color : RGB(hex: 0xE7A6C4).color
        context.fill(flowers, with: .color(bloom.opacity(isDark ? 0.55 : 0.8)))
    }

    /// The top of a row's ground at `x`.
    private static func groundLine(_ x: CGFloat, layer: Int, ground: CGFloat, size: CGSize, unit: CGFloat) -> CGFloat {
        size.height - (ground + 3 * sin(x / 90 + CGFloat(layer) * 2.1) + 2 * sin(x / 37 + CGFloat(layer))) * unit
    }

    /// A row of pines on gently rolling ground, as one shape. The trees
    /// are placed by their number in the row, so widening the window adds
    /// trees at the end and leaves the others where they were.
    private func pines(layer: Int, spacing: CGFloat, heights: ClosedRange<CGFloat>, sides: CGFloat, ground: CGFloat,
                       size: CGSize, unit: CGFloat) -> (trees: Path, snow: Path) {
        func groundLine(_ x: CGFloat) -> CGFloat {
            Self.groundLine(x, layer: layer, ground: ground, size: size, unit: unit)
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

        var snow = Path()
        let step = spacing * max(unit, 0.6)
        for index in 0...Int(size.width / step) {
            let random = Chance(index, layer)
            let x = (CGFloat(index) + random.next(0.1, 0.9)) * step
            // Taller toward the sides, like the trees that frame the
            // site's hero.
            let side = pow(abs(x / size.width - 0.5) * 2, 1.6)
            let height = random.next(heights.lowerBound, heights.upperBound) * (1 + sides * min(side, 1)) * unit
            let tree = pine(x: x, base: groundLine(x) + 2 * unit, height: height, random: random)
            path.addPath(tree.body)
            snow.addPath(tree.snow)
        }
        return (path, snow)
    }

    /// One pine: tiers of drooping boughs, each wider than the one above,
    /// with a ragged lower edge and a thin spire at the top. Every tier
    /// winds the same way as the ground, so overlaps join instead of
    /// cutting holes.
    private func pine(x: CGFloat, base: CGFloat, height: CGFloat, random: Chance) -> (body: Path, snow: Path) {
        let tiers = max(5, Int((height / 11).rounded()))
        let half = height * random.next(0.27, 0.33)
        let lean = random.next(-0.015, 0.015) * height
        let top = base - height
        var path = Path(), snow = Path()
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
            // Snow lying along the top of the bough, thickest by the trunk
            // and thinning to nothing at the tips.
            // The cap covers the inner part of the bough's top edge: that
            // stretch of its curve, split off the same way.
            let sag = depth * 0.13, along: CGFloat = 0.7
            let top = CGPoint(x: cx, y: y0)
            func cap(_ control: CGPoint, _ tip: CGPoint) -> (end: CGPoint, control: CGPoint) {
                let first = CGPoint(x: top.x + (control.x - top.x) * along, y: top.y + (control.y - top.y) * along)
                let second = CGPoint(x: control.x + (tip.x - control.x) * along, y: control.y + (tip.y - control.y) * along)
                return (CGPoint(x: first.x + (second.x - first.x) * along, y: first.y + (second.y - first.y) * along), first)
            }
            let leftCap = cap(left[0], left[1]), rightCap = cap(right[0], right[1])
            snow.move(to: top)
            snow.addQuadCurve(to: leftCap.end, control: leftCap.control)
            snow.addQuadCurve(to: CGPoint(x: cx, y: y0 + sag), control: CGPoint(x: leftCap.control.x, y: leftCap.control.y + sag))
            snow.addQuadCurve(to: rightCap.end, control: CGPoint(x: rightCap.control.x, y: rightCap.control.y + sag))
            snow.addQuadCurve(to: top, control: rightCap.control)
            snow.closeSubpath()
        }
        // A short trunk under the lowest boughs.
        let trunk = max(1.4, height * 0.025)
        path.move(to: CGPoint(x: x - trunk, y: base - height * 0.06))
        path.addLine(to: CGPoint(x: x - trunk * 1.4, y: base + 4))
        path.addLine(to: CGPoint(x: x + trunk * 1.4, y: base + 4))
        path.addLine(to: CGPoint(x: x + trunk, y: base - height * 0.06))
        path.closeSubpath()
        return (path, snow)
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
        var catkins = Path()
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
                // Without their leaves, winter shoots hang shorter.
                let fall = random.next(10, 30) * unit * (0.5 + along * 0.6) * (season == .winter ? 0.6 : 1)
                let drift = out * random.next(1, 7) * unit
                let tip = CGPoint(x: start.x + drift, y: start.y + fall)
                let control = CGPoint(x: start.x + drift * 1.4 + out * 2 * unit, y: start.y - fall * 0.1)
                shoots.move(to: start)
                shoots.addQuadCurve(to: tip, control: control)
                // A few leaves along the lower part of the shoot.
                for _ in 0..<Int(fall / unit / 4 * leafiness) {
                    let s = random.next(0.4, 1)
                    let px = (1 - s) * (1 - s) * start.x + 2 * (1 - s) * s * control.x + s * s * tip.x
                    let py = (1 - s) * (1 - s) * start.y + 2 * (1 - s) * s * control.y + s * s * tip.y
                    addLeaf(at: CGPoint(x: px + random.next(-2, 2) * unit, y: py), tilt: random.next(-0.5, 0.5))
                }
            }
            // A loose cloud of leaves around the outer half of the branch,
            // thickest near its end and hanging a little below it.
            for _ in 0..<Int(reach / unit * 2.2 * leafiness) {
                let along = random.next(0.35, 1)
                let middle = CGPoint(x: from.x + (end.x - from.x) * along, y: from.y + (end.y - from.y) * along)
                let spread = reach * 0.42
                let dx = (random.next(-1, 1) + random.next(-1, 1)) / 2 * spread
                let dy = (random.next(-0.8, 1.2) + random.next(-0.8, 1.2)) / 2 * spread
                addLeaf(at: CGPoint(x: middle.x + dx, y: middle.y + dy), tilt: random.next(-1.2, 1.2))
            }
            // In spring, catkins hang from the ends of the twigs.
            if season == .spring {
                for _ in 0..<3 {
                    let start = CGPoint(x: end.x + random.next(-5, 5) * unit, y: end.y + random.next(-3, 4) * unit)
                    let long = random.next(2.5, 4.5) * unit
                    catkins.move(to: start)
                    catkins.addQuadCurve(to: CGPoint(x: start.x + out * 1.5 * unit, y: start.y + long),
                                         control: CGPoint(x: start.x + out * 2 * unit, y: start.y + long * 0.4))
                }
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
        let shootStrength: CGFloat = 0.14
        let catkinLine = StrokeStyle(lineWidth: 1.1 * unit, lineCap: .round)
        let catkinColor = RGB(hex: 0xC9A55A).color
        if isDark {
            context.stroke(shoots, with: .color(palette.ink.opacity(shootStrength)), style: shootLine)
            context.stroke(branches, with: .color(palette.ink.opacity(0.32)), style: branchLine)
            if let colors = leafColors {
                context.fill(leaves, with: .color(colors.main.opacity(0.42)))
                context.fill(brightLeaves, with: .color(colors.bright.opacity(0.4)))
            }
            context.stroke(catkins, with: .color(catkinColor.opacity(0.4)), style: catkinLine)
            // Over the page's own color first, so the trees behind the
            // trunk don't show through it.
            context.fill(trunk, with: .color(palette.canvas))
            context.fill(trunk, with: .color(palette.ink.opacity(0.5)))
            context.fill(shade, with: .color(palette.canvas.opacity(0.32)))
            context.fill(foot, with: .color(palette.canvas.opacity(0.75)))
            context.fill(eyes, with: .color(palette.canvas.opacity(0.85)))
            context.stroke(marks, with: .color(palette.canvas.opacity(0.85)), style: markLine)
        } else {
            context.stroke(shoots, with: .color(palette.ink.opacity(shootStrength)), style: shootLine)
            context.stroke(branches, with: .color(palette.ink.opacity(0.3)), style: branchLine)
            if let colors = leafColors {
                context.fill(leaves, with: .color(colors.main.opacity(0.5)))
                context.fill(brightLeaves, with: .color(colors.bright.opacity(0.4)))
            }
            context.stroke(catkins, with: .color(catkinColor.opacity(0.55)), style: catkinLine)
            context.fill(trunk, with: .color(.white))
            context.fill(shade, with: .color(palette.ink.opacity(0.07)))
            context.stroke(trunk, with: .color(palette.ink.opacity(0.2)), lineWidth: 0.6)
            context.fill(foot, with: .color(palette.ink.opacity(0.5)))
            context.fill(eyes, with: .color(palette.ink.opacity(0.6)))
            context.stroke(marks, with: .color(palette.ink.opacity(0.55)), style: markLine)
        }
    }
}

/// The time of year the start page's forest dresses for.
enum ForestSeason: String, CaseIterable {
    case spring, summer, fall, winter

    /// The season by the month, turned around south of the equator, which
    /// the time zone gives away.
    static func current(at date: Date = Date(), in zone: TimeZone = .current) -> ForestSeason {
        #if DEBUG
        // For screenshots: launch with `-startPageSeason winter`.
        if let name = UserDefaults.standard.string(forKey: "startPageSeason"), let season = ForestSeason(rawValue: name) {
            return season
        }
        #endif
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let north: ForestSeason = switch calendar.component(.month, from: date) {
        case 3...5: .spring
        case 6...8: .summer
        case 9...11: .fall
        default: .winter
        }
        guard isSouthern(zone) else { return north }
        return switch north {
        case .spring: .fall
        case .summer: .winter
        case .fall: .spring
        case .winter: .summer
        }
    }

    /// Time zones far enough south of the equator to have their seasons
    /// the other way around.
    static func isSouthern(_ zone: TimeZone) -> Bool {
        let southern = ["Australia/", "Antarctica/", "Pacific/Auckland", "Pacific/Chatham", "Pacific/Norfolk",
                        "America/Argentina/", "America/Buenos_Aires", "America/Santiago", "America/Punta_Arenas",
                        "America/Montevideo", "America/Asuncion", "America/Sao_Paulo", "America/Campo_Grande",
                        "Atlantic/Stanley", "Africa/Johannesburg", "Africa/Maseru", "Africa/Mbabane",
                        "Africa/Windhoek", "Africa/Gaborone", "Africa/Maputo", "Indian/Mauritius", "Indian/Reunion",
                        "Indian/Antananarivo"]
        return southern.contains { zone.identifier.hasPrefix($0) }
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
