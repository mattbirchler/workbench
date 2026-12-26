import SwiftUI

/// A hint of the website's night forest along the foot of a page: a mist
/// in the project's color, pines cut out of it, a few birches at each
/// side, and fireflies over them. The Mac's start page has it, and so do
/// the iPhone app's main screens.
///
/// It's drawn from the theme's own colors, not from the site's painting, so
/// it sits in a light theme as well as a dark one. The forest follows the
/// time of year: fresh leaves and catkins in spring, full crowns and ferns
/// in summer, gold leaves falling in autumn, and bare birches, snow-laden
/// pines and falling snow in winter.
public struct ForestHint: View {
    let palette: CompanionPalette
    /// The project's color, which the mist takes.
    let tint: Color
    var season: ForestSeason
    /// How tall the forest stands at most. 230 is the design's own height.
    let tallest: CGFloat
    /// How much of the page's height it may take.
    let share: CGFloat
    /// A page shorter than this has no room for it.
    let shortestPage: CGFloat

    public init(palette: CompanionPalette, tint: Color, season: ForestSeason = .current(), tallest: CGFloat = 230,
                share: CGFloat = 0.27, shortestPage: CGFloat = 440) {
        self.palette = palette
        self.tint = tint
        self.season = season
        self.tallest = tallest
        self.share = share
        self.shortestPage = shortestPage
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionLevel) private var motionLevel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }

    public var body: some View {
        GeometryReader { proxy in
            // A short page has no room under its buttons.
            if proxy.size.height >= shortestPage {
                ZStack {
                    Canvas { context, size in
                        draw(in: &context, size: size)
                    }
                    // The fireflies, flakes and leaves are small and slow
                    // enough to keep moving under Calm. Still stops them.
                    #if os(macOS)
                    LayerMotion(kind: motion)
                    #else
                    // The iPhone has the fireflies. Its autumn leaves and
                    // snow stay where they're drawn.
                    if season == .spring || season == .summer {
                        Fireflies(color: isDark ? RGB(hex: 0xFFE0A8).color : RGB(hex: 0xCFA048).color,
                                  moving: motionLevel != .still && !reduceMotion,
                                  zone: CGRect(x: 0, y: proxy.size.height - height(in: proxy.size) * 1.25,
                                               width: proxy.size.width, height: height(in: proxy.size)))
                    }
                    #endif
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    #if os(macOS)
    /// Fireflies on spring and summer nights, a few leaves coming down in
    /// autumn, and snow in winter.
    private var motion: LayerMotion.Kind {
        let moving = motionLevel != .still
        switch season {
        case .spring, .summer:
            // Warm lamplight on a dark page, a softer honey-amber on a light one.
            let firefly = isDark ? RGB(hex: 0xFFE0A8).color : RGB(hex: 0xCFA048).color
            return .fireflies(NSColor(firefly), moving: moving)
        case .fall:
            return .drift(NSColor(leafPalette?.main ?? .orange), count: 10, size: 6.5, leaves: true, moving: moving)
        case .winter:
            let flake = isDark ? Color.white : RGB(hex: 0x98A8BC).color
            return .drift(NSColor(flake), count: 44, size: 3.2, moving: moving)
        }
    }
    #endif

    private struct LeafPalette {
        let shadow: Color
        let main: Color
        let bright: Color
        let accent: Color
    }

    /// Layered birch foliage colors for each season, or nil in winter.
    /// Muted so the forest sits quietly behind the start page's controls.
    private var leafPalette: LeafPalette? {
        switch season {
        case .spring:
            isDark
                ? LeafPalette(shadow: RGB(hex: 0x3F5640).color,
                              main: RGB(hex: 0x678D5B).color,
                              bright: RGB(hex: 0x94AE79).color,
                              accent: RGB(hex: 0x7B9C66).color)
                : LeafPalette(shadow: RGB(hex: 0x5E7A58).color,
                              main: RGB(hex: 0x769666).color,
                              bright: RGB(hex: 0x9BB582).color,
                              accent: RGB(hex: 0x84A370).color)
        case .summer:
            isDark
                ? LeafPalette(shadow: RGB(hex: 0x264135).color,
                              main: RGB(hex: 0x3E644B).color,
                              bright: RGB(hex: 0x618767).color,
                              accent: RGB(hex: 0x4C7357).color)
                : LeafPalette(shadow: RGB(hex: 0x3D5B49).color,
                              main: RGB(hex: 0x50785C).color,
                              bright: RGB(hex: 0x739675).color,
                              accent: RGB(hex: 0x5E8768).color)
        case .fall:
            isDark
                ? LeafPalette(shadow: RGB(hex: 0x73492E).color,
                              main: RGB(hex: 0xAA8344).color,
                              bright: RGB(hex: 0xC2A366).color,
                              accent: RGB(hex: 0x9E5E3B).color)
                : LeafPalette(shadow: RGB(hex: 0x85583A).color,
                              main: RGB(hex: 0xB08442).color,
                              bright: RGB(hex: 0xC7A35F).color,
                              accent: RGB(hex: 0xA66242).color)
        case .winter:
            nil
        }
    }

    private var snowHighlight: Color { isDark ? RGB(hex: 0xC8D4E6).color : RGB(hex: 0xFAFCFF).color }
    private var snowShadow: Color { isDark ? RGB(hex: 0x758AA6).color : RGB(hex: 0xC2CEDC).color }

    // MARK: Drawing

    /// The design is 230 points tall. A shorter page gets a smaller forest.
    private func height(in size: CGSize) -> CGFloat {
        min(tallest, size.height * share)
    }

    /// Layout of the six birches: three framing the left edge, three the right.
    private struct BirchSpec {
        /// Positive from left edge, negative from right edge, in design units.
        let x: CGFloat
        let height: CGFloat
        let lean: CGFloat
        let widthScale: CGFloat
        /// Slightly farther back trees are a touch softer.
        let depth: CGFloat
    }

    private static let birchStand: [BirchSpec] = [
        // Left grove (back-to-front order for natural overlapping)
        BirchSpec(x: 68, height: 150, lean: -7, widthScale: 0.90, depth: 0.82),
        BirchSpec(x: 34, height: 186, lean: 10, widthScale: 1.05, depth: 1.0),
        BirchSpec(x: 106, height: 126, lean: 7, widthScale: 0.84, depth: 0.94),
        // Right grove
        BirchSpec(x: -64, height: 156, lean: 6, widthScale: 0.92, depth: 0.84),
        BirchSpec(x: -31, height: 180, lean: -9, widthScale: 1.04, depth: 1.0),
        BirchSpec(x: -102, height: 122, lean: -6, widthScale: 0.82, depth: 0.94),
    ]

    private func birchX(_ spec: BirchSpec, width: CGFloat, unit: CGFloat) -> CGFloat {
        // On narrower windows, tuck the groves slightly closer to the edges so
        // the center buttons stay unobstructed.
        let edgeScale = min(1, max(0.72, width / 820))
        let offset = spec.x * unit * edgeScale
        return spec.x < 0 ? width + offset : offset
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let height = height(in: size)
        let unit = height / 230
        let floor = size.height

        // 1. Back horizon mist in the project's tint.
        let mist = Gradient(stops: [
            .init(color: tint.opacity(isDark ? 0.17 : 0.12), location: 0),
            .init(color: tint.opacity(isDark ? 0.08 : 0.055), location: 0.42),
            .init(color: tint.opacity(0), location: 1),
        ])
        context.fill(
            Path(CGRect(x: 0, y: floor - height, width: size.width, height: height)),
            with: .linearGradient(mist, startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: floor - height))
        )

        // 2. Distant misty ridge of pines (Layer 0).
        let far = pineRow(
            layer: 0, spacing: 24, heights: 26...52, sideBoost: 0.65, ground: 40,
            birchExclusion: nil, size: size, unit: unit
        )
        if isDark {
            context.fill(far.trees, with: .color(palette.canvas.opacity(0.68)))
        } else {
            context.fill(far.trees, with: .color(palette.ink.opacity(0.065)))
        }
        if season == .winter {
            drawPineSnow(far.snow, strength: isDark ? 0.07 : 0.30, shadowStrength: isDark ? 0 : 0.08,
                         unit: unit, in: &context)
        }

        // 3. Soft veil of ground mist separating the distant ridge from the mid-ground.
        let veilHeight = 76 * unit
        let veil = Gradient(stops: [
            .init(color: tint.opacity(isDark ? 0.10 : 0.07), location: 0),
            .init(color: palette.canvas.opacity(isDark ? 0.12 : 0.25), location: 0.45),
            .init(color: tint.opacity(0), location: 1),
        ])
        context.fill(
            Path(CGRect(x: 0, y: floor - veilHeight, width: size.width, height: veilHeight)),
            with: .linearGradient(veil, startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: floor - veilHeight))
        )

        // 4. Mid-ground pines (Layer 1) standing behind the birches and along the valley.
        let mid = pineRow(
            layer: 1, spacing: 44, heights: 36...68, sideBoost: 0.95, ground: 25,
            birchExclusion: nil, size: size, unit: unit
        )
        if isDark {
            context.fill(mid.trees, with: .color(palette.canvas.opacity(0.88)))
            context.fill(mid.trees, with: .color(Color.black.opacity(0.14)))
        } else {
            context.fill(mid.trees, with: .color(palette.canvas.opacity(0.76)))
            context.fill(mid.trees, with: .color(palette.ink.opacity(0.11)))
        }
        if season == .winter {
            drawPineSnow(mid.snow, strength: isDark ? 0.14 : 0.48, shadowStrength: isDark ? 0.03 : 0.13,
                         unit: unit, in: &context)
        }

        // 5. The birches — three at each side, rising cleanly above the pines.
        let birchXs = Self.birchStand.map { birchX($0, width: size.width, unit: unit) }
        for (index, tree) in Self.birchStand.enumerated() {
            let x = birchXs[index]
            let baseY = Self.groundLine(x, layer: 2, ground: 14, size: size, unit: unit) + 9 * unit
            birch(index, x: x, base: baseY, height: tree.height * unit, lean: tree.lean * unit,
                  widthScale: tree.widthScale, depth: tree.depth, unit: unit, in: &context)
        }

        // 6. Near foreground pines (Layer 2) framing the sides and floor.
        // Keep them shorter directly in front of the birch groves so they nestle
        // around the birch trunks without blocking the crowns.
        let near = pineRow(
            layer: 2, spacing: 56, heights: 32...62, sideBoost: 1.05, ground: 14,
            birchExclusion: birchXs, size: size, unit: unit
        )
        let nearDarkTint = isDark ? Color.black.opacity(0.32) : palette.ink.opacity(season == .winter ? 0.17 : 0.15)
        context.fill(near.trees, with: .color(palette.canvas))
        context.fill(near.trees, with: .color(nearDarkTint))

        // 7. Seasonal foreground dressing (snowdrifts, fallen leaves, ferns & wildflowers).
        switch season {
        case .winter:
            drawPineSnow(near.snow, strength: isDark ? 0.25 : 0.78, shadowStrength: isDark ? 0.05 : 0.18,
                         unit: unit, in: &context)
            snowyGround(size: size, unit: unit, in: &context)
        case .fall:
            undergrowth(size: size, unit: unit, color: nearDarkTint, lushness: 0.45, in: &context)
            fallenLeaves(birchXs: birchXs, size: size, unit: unit, in: &context)
        case .spring:
            undergrowth(size: size, unit: unit, color: nearDarkTint, lushness: 0.85, in: &context)
            wildflowers(size: size, unit: unit, in: &context)
        case .summer:
            undergrowth(size: size, unit: unit, color: nearDarkTint, lushness: 1.0, in: &context)
        }
    }

    // MARK: Seasonal Ground & Undergrowth

    /// Soft, pillowy snow cushions on pine boughs, with subtle cool underside shading
    /// so they read clearly on light themes as well as dark ones.
    private func drawPineSnow(_ snow: Path, strength: CGFloat, shadowStrength: CGFloat, unit: CGFloat,
                              in context: inout GraphicsContext) {
        if shadowStrength > 0 {
            let shifted = snow.applying(CGAffineTransform(translationX: 0, y: 1.15 * unit))
            context.fill(shifted, with: .color(snowShadow.opacity(shadowStrength)))
        }
        context.fill(snow, with: .color(snowHighlight.opacity(strength)))
    }

    /// Two softly layered snowdrifts along the forest floor that cradle the trees.
    private func snowyGround(size: CGSize, unit: CGFloat, in context: inout GraphicsContext) {
        func driftPath(baseDepth: CGFloat, phase: CGFloat, amp: CGFloat) -> (fill: Path, crest: Path) {
            func depth(_ x: CGFloat) -> CGFloat {
                let wave = amp * sin(x / 115 + phase)
                    + (amp * 0.55) * sin(x / 53 + phase * 1.7)
                    + (amp * 0.25) * sin(x / 23 + phase * 0.6)
                return (baseDepth + wave) * unit
            }
            var fill = Path()
            var crest = Path()
            fill.move(to: CGPoint(x: size.width + 8, y: size.height + 2))
            for x in stride(from: size.width + 8, through: -8, by: -6) {
                let pt = CGPoint(x: x, y: size.height - depth(x))
                fill.addLine(to: pt)
                if x == size.width + 8 { crest.move(to: pt) } else { crest.addLine(to: pt) }
            }
            fill.addLine(to: CGPoint(x: -8, y: size.height + 2))
            fill.closeSubpath()
            return (fill, crest)
        }

        // Back drift (cooler, softer shadow bank)
        let back = driftPath(baseDepth: 15.5, phase: 0.9, amp: 4.5)
        context.fill(back.fill, with: .color(palette.canvas))
        if isDark {
            let backGrad = Gradient(colors: [snowShadow.opacity(0.13), snowShadow.opacity(0.05)])
            context.fill(back.fill, with: .linearGradient(backGrad,
                                                          startPoint: CGPoint(x: 0, y: size.height - 22 * unit),
                                                          endPoint: CGPoint(x: 0, y: size.height)))
        } else {
            let backGrad = Gradient(colors: [snowShadow.opacity(0.20), snowShadow.opacity(0.08)])
            context.fill(back.fill, with: .linearGradient(backGrad,
                                                          startPoint: CGPoint(x: 0, y: size.height - 22 * unit),
                                                          endPoint: CGPoint(x: 0, y: size.height)))
        }

        // Foreground drift (brighter crest fading smoothly into shadow below)
        let front = driftPath(baseDepth: 10.5, phase: 2.6, amp: 3.8)
        context.fill(front.fill, with: .color(palette.canvas))
        if isDark {
            let frontGrad = Gradient(colors: [snowHighlight.opacity(0.20), snowShadow.opacity(0.08)])
            context.fill(front.fill, with: .linearGradient(frontGrad,
                                                           startPoint: CGPoint(x: 0, y: size.height - 16 * unit),
                                                           endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(front.crest, with: .color(snowHighlight.opacity(0.12)), lineWidth: 0.85 * unit)
        } else {
            let frontGrad = Gradient(colors: [snowHighlight, snowShadow.opacity(0.16)])
            context.fill(front.fill, with: .linearGradient(frontGrad,
                                                           startPoint: CGPoint(x: 0, y: size.height - 16 * unit),
                                                           endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(front.crest, with: .color(snowShadow.opacity(0.18)), lineWidth: 0.75 * unit)
        }
    }

    /// Autumn leaves drifted naturally across the ground — thickest under the birch
    /// groves at each side and thinning gently across the center pines.
    private func fallenLeaves(birchXs: [CGFloat], size: CGSize, unit: CGFloat, in context: inout GraphicsContext) {
        guard let colors = leafPalette else { return }
        let random = Chance(41, 3)
        var gold = Path(), bright = Path(), rust = Path()

        let count = Int(size.width / 3.2)
        for _ in 0..<count {
            let x: CGFloat
            if random.next(0, 1) < 0.64, !birchXs.isEmpty {
                // Gather naturally beneath the birch stands.
                let host = birchXs[Int(random.next(0, CGFloat(birchXs.count))) % birchXs.count]
                let spread = (random.next(-1, 1) + random.next(-1, 1)) * 48 * unit
                x = max(0, min(size.width, host + spread))
            } else {
                x = random.next(0, size.width)
            }
            let groundY = Self.groundLine(x, layer: 2, ground: 14, size: size, unit: unit)
            let y = groundY + random.next(0.5, max(2, size.height - groundY - 1))
            let len = random.next(2.8, 5.0) * unit
            let leaf = birchLeafPath(length: len)
            let tilt = random.next(-0.55, 0.55) + .pi / 2
            let placed = CGAffineTransform(translationX: x, y: y).rotated(by: tilt)
            let pick = random.next(0, 1)
            if pick < 0.26 {
                rust.addPath(leaf, transform: placed)
            } else if pick < 0.52 {
                bright.addPath(leaf, transform: placed)
            } else {
                gold.addPath(leaf, transform: placed)
            }
        }
        context.fill(gold, with: .color(colors.main.opacity(isDark ? 0.27 : 0.35)))
        context.fill(bright, with: .color(colors.bright.opacity(isDark ? 0.24 : 0.30)))
        context.fill(rust, with: .color(colors.accent.opacity(isDark ? 0.25 : 0.32)))
    }

    /// Low woodland ferns and soft grass tufts along the foreground floor.
    private func undergrowth(size: CGSize, unit: CGFloat, color: Color, lushness: CGFloat,
                             in context: inout GraphicsContext) {
        let random = Chance(17, 5)
        var foliage = Path()
        var x = random.next(4, 16) * unit
        while x < size.width {
            let ground = Self.groundLine(x, layer: 2, ground: 14, size: size, unit: unit) + random.next(-0.5, 2) * unit
            let isFern = random.next(0, 1) < (0.42 * lushness)
            if isFern {
                // Arching woodland fern fronds echoing the website's forest floor.
                let fronds = 3 + Int(random.next(0, 3))
                for _ in 0..<fronds {
                    let dir: CGFloat = random.next(0, 1) < 0.5 ? -1 : 1
                    let len = random.next(13, 24) * unit * (0.72 + 0.28 * lushness)
                    let rise = random.next(11, 20) * unit * (0.72 + 0.28 * lushness)
                    let foot = CGPoint(x: x + random.next(-3, 3) * unit, y: ground + 3 * unit)
                    let tip = CGPoint(x: foot.x + dir * len, y: foot.y - rise * 0.52)
                    let ctrl = CGPoint(x: foot.x + dir * len * 0.36, y: foot.y - rise)
                    // Arching stem + leaflets along the spine.
                    let leaflets = 6
                    for i in 1...leaflets {
                        let s = CGFloat(i) / CGFloat(leaflets + 1)
                        let pt = quadPoint(foot, ctrl, tip, t: s)
                        let leafW = (1 - s * 0.52) * 4.4 * unit
                        let leafH = (1 - s * 0.48) * 1.65 * unit
                        let angle = dir * (0.32 + s * 0.48)
                        let pinna = Path(ellipseIn: CGRect(x: -leafW / 2, y: -leafH / 2, width: leafW, height: leafH))
                        foliage.addPath(pinna, transform: CGAffineTransform(translationX: pt.x, y: pt.y).rotated(by: angle))
                    }
                }
            } else {
                // Soft arching grass tuft.
                let bladeCount = max(3, Int(random.next(5, 10) * lushness))
                for _ in 0..<bladeCount {
                    let foot = CGPoint(x: x + random.next(-5, 5) * unit, y: ground + 3.5 * unit)
                    let tall = random.next(7, 15) * unit * (0.68 + 0.32 * lushness)
                    let bend = random.next(-5.5, 5.5) * unit
                    let halfW = 0.8 * unit
                    foliage.move(to: CGPoint(x: foot.x - halfW, y: foot.y))
                    foliage.addQuadCurve(to: CGPoint(x: foot.x + bend, y: foot.y - tall),
                                         control: CGPoint(x: foot.x + bend * 0.25, y: foot.y - tall * 0.6))
                    foliage.addQuadCurve(to: CGPoint(x: foot.x + halfW, y: foot.y),
                                         control: CGPoint(x: foot.x + halfW + bend * 0.25, y: foot.y - tall * 0.55))
                    foliage.closeSubpath()
                }
            }
            x += random.next(13, 30) * unit
        }
        context.fill(foliage, with: .color(palette.canvas))
        context.fill(foliage, with: .color(color))
    }

    /// Small, organic clusters of woodland spring wildflowers tucked unevenly into the
    /// foreground grass (rather than a uniform row of dots).
    private func wildflowers(size: CGSize, unit: CGFloat, in context: inout GraphicsContext) {
        let random = Chance(73, 17)
        var cream = Path(), blush = Path(), buttercup = Path()
        var x = random.next(16, 44) * unit
        while x < size.width - 14 * unit {
            if random.next(0, 1) < 0.62 {
                let cluster = 3 + Int(random.next(0, 4))
                let kind = random.next(0, 1)
                for _ in 0..<cluster {
                    let fx = x + random.next(-13, 13) * unit
                    let ground = Self.groundLine(fx, layer: 2, ground: 14, size: size, unit: unit)
                    let fy = ground + random.next(-2.0, 6.5) * unit
                    let r = random.next(1.0, 1.65) * unit
                    let dot = Path(ellipseIn: CGRect(x: fx - r, y: fy - r, width: r * 2, height: r * 2))
                    if kind < 0.40 {
                        cream.addPath(dot)
                    } else if kind < 0.74 {
                        blush.addPath(dot)
                    } else {
                        buttercup.addPath(dot)
                    }
                }
            }
            x += random.next(34, 72) * unit
        }
        let creamColor = isDark ? RGB(hex: 0xDDD6CA).color : RGB(hex: 0xB89868).color
        let blushColor = isDark ? RGB(hex: 0xD2B2C2).color : RGB(hex: 0xBE8BA0).color
        let yellowColor = isDark ? RGB(hex: 0xD0C284).color : RGB(hex: 0xB8A054).color
        context.fill(cream, with: .color(creamColor.opacity(isDark ? 0.25 : 0.34)))
        context.fill(blush, with: .color(blushColor.opacity(isDark ? 0.28 : 0.38)))
        context.fill(buttercup, with: .color(yellowColor.opacity(isDark ? 0.26 : 0.35)))
    }

    // MARK: Pines

    /// The top of a row's rolling forest floor at `x`.
    private static func groundLine(_ x: CGFloat, layer: Int, ground: CGFloat, size: CGSize, unit: CGFloat) -> CGFloat {
        size.height - (ground
            + 3.2 * sin(x / 96 + CGFloat(layer) * 2.1)
            + 1.8 * sin(x / 41 + CGFloat(layer) * 1.3)) * unit
    }

    /// A row of organic northern spruces and firs on gently rolling ground, grouped
    /// into natural clusters rather than an evenly spaced picket fence.
    private func pineRow(layer: Int, spacing: CGFloat, heights: ClosedRange<CGFloat>, sideBoost: CGFloat,
                         ground: CGFloat, birchExclusion: [CGFloat]?, size: CGSize, unit: CGFloat)
        -> (trees: Path, snow: Path) {
        func floorY(_ x: CGFloat) -> CGFloat {
            Self.groundLine(x, layer: layer, ground: ground, size: size, unit: unit)
        }
        // Wind the ground right-to-left to match the trees so overlaps union cleanly.
        var path = Path()
        path.move(to: CGPoint(x: size.width + 14, y: size.height + 2))
        for x in stride(from: size.width + 14, through: -14, by: -10) {
            path.addLine(to: CGPoint(x: x, y: floorY(x)))
        }
        path.addLine(to: CGPoint(x: -14, y: size.height + 2))
        path.closeSubpath()

        var snow = Path()
        let step = spacing * max(unit, 0.62)
        let count = Int(size.width / step) + 1
        for index in 0...count {
            let random = Chance(index, layer * 13 + 3)
            // Natural slight clustering: pull trees gently toward sinusoidal grove centers.
            let rawX = (CGFloat(index) + random.next(0.08, 0.92)) * step
            let clusterPull = sin(rawX / (step * 1.9) + CGFloat(layer) * 1.4) * step * 0.22
            let x = rawX + clusterPull

            // Skip occasional trees in the middle to create natural valley breathing room.
            let centerDist = abs(x / max(size.width, 1) - 0.5) * 2
            if layer == 2, centerDist < 0.55, random.next(0, 1) < 0.16 {
                continue
            }

            let side = pow(min(centerDist, 1), 1.55)
            // Mix tall slender spruces and shorter fuller companion saplings.
            let stature: CGFloat = random.next(0, 1) < 0.28 ? random.next(0.62, 0.82) : random.next(0.86, 1.18)
            var treeHeight = random.next(heights.lowerBound, heights.upperBound)
                * stature * (1 + sideBoost * side) * unit

            // In the foreground row, keep pines right in front of the birch groves low
            // so they hug the birch feet instead of cutting across their leafy crowns.
            if let birchExclusion {
                let nearest = birchExclusion.map { abs($0 - x) }.min() ?? .greatestFiniteMagnitude
                if nearest < 34 * unit {
                    let factor = 0.42 + 0.58 * (nearest / (34 * unit))
                    treeHeight = min(treeHeight, 62 * unit * factor)
                }
            }

            let tree = spruce(x: x, base: floorY(x) + 3 * unit, height: treeHeight, random: random)
            path.addPath(tree.body)
            snow.addPath(tree.snow)
        }
        return (path, snow)
    }

    /// One organic northern spruce / fir: a solid inner core with broad, gently sweeping
    /// asymmetrical bough shelves and feathery needle tufts. In winter, snow rests in
    /// soft, horizontal-draped pillows along the upper bough shelves.
    private func spruce(x: CGFloat, base: CGFloat, height: CGFloat, random: Chance) -> (body: Path, snow: Path) {
        let tiers = max(6, Int((height / 8.5).rounded()))
        // Vary between slender boreal spruces and fuller firs.
        let slenderness = random.next(0.24, 0.34)
        let half = height * slenderness
        let lean = random.next(-0.022, 0.022) * height
        let top = base - height

        var body = Path()
        var snow = Path()

        // 1. Solid inner core so boughs never expose hollow slits through the trunk.
        let coreTop = top + height * 0.05
        let coreBottom = base - height * 0.04
        let coreHalf = half * 0.32
        body.move(to: CGPoint(x: x + lean, y: coreTop))
        body.addLine(to: CGPoint(x: x - coreHalf, y: coreBottom))
        body.addLine(to: CGPoint(x: x + coreHalf, y: coreBottom))
        body.closeSubpath()

        // 2. Slender feathery leader spire at the top.
        let spireH = height * random.next(0.08, 0.12)
        let spireW = max(1.0, half * 0.085)
        body.move(to: CGPoint(x: x + lean, y: top - spireH))
        body.addQuadCurve(to: CGPoint(x: x + lean - spireW, y: top + spireH * 0.7),
                          control: CGPoint(x: x + lean - spireW * 0.25, y: top))
        body.addLine(to: CGPoint(x: x + lean + spireW, y: top + spireH * 0.7))
        body.addQuadCurve(to: CGPoint(x: x + lean, y: top - spireH),
                          control: CGPoint(x: x + lean + spireW * 0.25, y: top))
        body.closeSubpath()

        // 3. Organic asymmetric bough shelves (broad gentle sweep, feathery drooping tufts).
        for tier in 0..<tiers {
            let frac0 = CGFloat(tier) / CGFloat(tiers)
            let frac1 = CGFloat(tier + 1) / CGFloat(tiers)
            let y0 = top + height * 0.90 * pow(frac0, 1.12)
            let y1 = top + height * 0.90 * pow(frac1, 1.12) + height * 0.075
            let depth = max(4.2, y1 - y0)
            let cx = x + lean * (1 - frac0)

            // Fuller mid-lower silhouette tapering smoothly into the spire at the crown.
            let envelope = 0.09 + 0.91 * pow(frac1, 0.86) * (frac1 > 0.88 ? 0.94 : 1.0)
            let reachBase = half * envelope

            // Left and right boughs with natural vertical & reach asymmetry.
            for sideSign in [CGFloat(-1), CGFloat(1)] {
                let yShift = random.next(-0.15, 0.15) * depth
                let by0 = y0 + yShift
                let by1 = y1 + yShift
                let reach = reachBase * random.next(0.76, 1.18)
                let droop = depth * random.next(0.08, 0.22)

                // Gentler, more horizontal bough sweep (like real heavy northern spruce shelves)
                // with a subtle upturned/feathery outer tip rather than a steep 55° spear.
                let tipY = by0 + depth * random.next(0.58, 0.78) + droop * 0.4
                let tip = CGPoint(x: cx + sideSign * reach, y: tipY)
                let upperCtrl = CGPoint(x: cx + sideSign * reach * 0.56, y: by0 + depth * 0.26)

                // Irregular feathered sub-tufts hanging along the bough's lower edge.
                let tuft1 = CGPoint(x: cx + sideSign * reach * 0.82, y: max(tipY, by1) + droop * 0.72)
                let notch1 = CGPoint(x: cx + sideSign * reach * 0.66, y: by1 - depth * 0.08)
                let tuft2 = CGPoint(x: cx + sideSign * reach * 0.48, y: by1 + droop * 0.55)
                let notch2 = CGPoint(x: cx + sideSign * reach * 0.30, y: by1 - depth * 0.05)
                let inner = CGPoint(x: cx, y: by1 + depth * 0.16)

                // Consistent winding so overlapping tiers union cleanly without holes.
                if sideSign < 0 {
                    body.move(to: CGPoint(x: cx, y: by0))
                    body.addQuadCurve(to: tip, control: upperCtrl)
                    body.addLine(to: tuft1)
                    body.addLine(to: notch1)
                    body.addLine(to: tuft2)
                    body.addLine(to: notch2)
                    body.addLine(to: inner)
                    body.closeSubpath()
                } else {
                    body.move(to: CGPoint(x: cx, y: by0))
                    body.addLine(to: inner)
                    body.addLine(to: notch2)
                    body.addLine(to: tuft2)
                    body.addLine(to: notch1)
                    body.addLine(to: tuft1)
                    body.addLine(to: tip)
                    body.addQuadCurve(to: CGPoint(x: cx, y: by0), control: upperCtrl)
                    body.closeSubpath()
                }

                // Soft, pillowy horizontal-draped snow ledge resting along the bough shelf.
                // Broken up naturally so dark evergreen needles show warmly between snow drifts.
                let snowChance: CGFloat = sideSign < 0 ? 0.86 : 0.68
                if tier >= 1, reach > 3.6, random.next(0, 1) < snowChance {
                    let startT = random.next(0.08, 0.24)
                    let endT = random.next(0.74, 0.96)
                    let origin = CGPoint(x: cx, y: by0)
                    let p0 = quadPoint(origin, upperCtrl, tip, t: startT)
                    let pMid = quadPoint(origin, upperCtrl, tip, t: (startT + endT) * 0.52)
                    let p1 = quadPoint(origin, upperCtrl, tip, t: endT)

                    // Plumper pillow on mid/lower boughs, lighter dusting near the crown.
                    let thickness = min(depth * random.next(0.30, 0.44), max(2.0, reach * 0.24))
                    let mound = thickness * random.next(0.38, 0.64)

                    // Always wind counter-clockwise (right-to-left along top, left-to-right
                    // along bottom) so overlapping snow pillows on neighboring pines union
                    // cleanly instead of cancelling out.
                    let leftPt = sideSign < 0 ? p1 : p0
                    let rightPt = sideSign < 0 ? p0 : p1
                    let topCtrl = CGPoint(x: pMid.x, y: pMid.y - mound * 0.48)
                    let sagMid = CGPoint(x: pMid.x + sideSign * reach * 0.02, y: pMid.y + thickness * 0.92)
                    let sagLeft = CGPoint(x: (leftPt.x + pMid.x) * 0.5, y: (leftPt.y + pMid.y) * 0.5 + thickness * 0.80)
                    let sagRight = CGPoint(x: (rightPt.x + pMid.x) * 0.5, y: (rightPt.y + pMid.y) * 0.5 + thickness * 0.80)

                    var pillow = Path()
                    pillow.move(to: rightPt)
                    pillow.addQuadCurve(to: leftPt, control: topCtrl)
                    pillow.addQuadCurve(to: sagMid, control: sagLeft)
                    pillow.addQuadCurve(to: rightPt, control: sagRight)
                    pillow.closeSubpath()
                    snow.addPath(pillow)
                }
            }
        }

        // 4. Grounded trunk foot beneath the lowest boughs.
        let trunkHalf = max(1.5, height * 0.028)
        body.move(to: CGPoint(x: x - trunkHalf, y: base - height * 0.08))
        body.addLine(to: CGPoint(x: x - trunkHalf * 1.45, y: base + 4))
        body.addLine(to: CGPoint(x: x + trunkHalf * 1.45, y: base + 4))
        body.addLine(to: CGPoint(x: x + trunkHalf, y: base - height * 0.08))
        body.closeSubpath()

        return (body, snow)
    }

    // MARK: Birches

    /// A silver/paper birch: sinuous pale trunk with cylindrical shading, rough dark
    /// basal bark, fine lenticels, two-tone tapered forking limbs, and layered leafy crowns.
    private func birch(_ index: Int, x: CGFloat, base: CGFloat, height: CGFloat, lean: CGFloat,
                       widthScale: CGFloat, depth: CGFloat, unit: CGFloat, in context: inout GraphicsContext) {
        let random = Chance(index + 1, 19)
        let wobble = random.next(-3.2, 3.2) * unit
        let phase = random.next(0, .pi * 2)

        // Trunk spine from 0 (base) to 1 (upper crown tip).
        func spine(_ t: CGFloat) -> CGPoint {
            let curve = lean * pow(t, 1.45) + wobble * (sin(t * .pi * 1.45 + phase) - sin(phase))
            return CGPoint(x: x + curve, y: base - height * t)
        }
        func trunkWidth(_ t: CGFloat) -> CGFloat {
            let rootFlare = t < 0.07 ? pow((0.07 - t) / 0.07, 1.5) * 2.4 : 0
            let taper = 6.2 * (1 - 0.88 * pow(t, 0.78))
            return max(0.75, (taper + rootFlare) * widthScale) * unit
        }

        // Primary limbs stay pale/silvery near the trunk; secondary forks & twigs darken naturally.
        var primaryLimbs = Path()
        var secondaryLimbs = Path()
        var twigs = Path()
        var canopyShadow = Path()
        var canopyMain = Path()
        var canopyBright = Path()
        var canopyAccent = Path()
        var catkins = Path()
        var forkSnow = Path()
        var scars: [(t: CGFloat, side: CGFloat)] = []

        func addTaperedLimb(into target: inout Path, from p0: CGPoint, control pc: CGPoint, to p1: CGPoint,
                            w0: CGFloat, w1: CGFloat) {
            let segments = 7
            var leftSide: [CGPoint] = []
            var rightSide: [CGPoint] = []
            for i in 0...segments {
                let s = CGFloat(i) / CGFloat(segments)
                let pt = quadPoint(p0, pc, p1, t: s)
                let tan = quadTangent(p0, pc, p1, t: s)
                let len = max(hypot(tan.x, tan.y), 0.001)
                let nx = -tan.y / len
                let ny = tan.x / len
                let r = (w0 + (w1 - w0) * pow(s, 0.85)) * 0.5
                leftSide.append(CGPoint(x: pt.x + nx * r, y: pt.y + ny * r))
                rightSide.append(CGPoint(x: pt.x - nx * r, y: pt.y - ny * r))
            }
            var limb = Path()
            limb.addLines(leftSide + rightSide.reversed())
            limb.closeSubpath()
            target.addPath(limb)
        }

        /// Organic leafy backing mass built from clustered larger birch leaves (never smooth circles).
        func addLeafyBacking(at center: CGPoint, radius: CGFloat) {
            let sprigs = max(5, Int(radius / unit * 0.95))
            for _ in 0..<sprigs {
                let angle = random.next(0, .pi * 2)
                let dist = sqrt(random.next(0, 1)) * radius * 0.92
                let lx = center.x + cos(angle) * dist * 1.14
                let ly = center.y + sin(angle) * dist * 0.88
                let len = random.next(5.2, 8.4) * unit
                let leaf = birchLeafPath(length: len, fullness: 0.44)
                let placed = CGAffineTransform(translationX: lx, y: ly).rotated(by: random.next(-1.5, 1.5))
                canopyShadow.addPath(leaf, transform: placed)
            }
        }

        func addBirchLeaf(at center: CGPoint, tilt: CGFloat, sizeScale: CGFloat = 1.0, sunlitBias: CGFloat = 0) {
            let len = random.next(3.1, 5.2) * sizeScale * unit
            let leaf = birchLeafPath(length: len)
            let placed = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: tilt)
            let roll = random.next(0, 1)
            if roll < 0.24 + sunlitBias * 0.22 {
                canopyBright.addPath(leaf, transform: placed)
            } else if roll > 0.84 {
                canopyAccent.addPath(leaf, transform: placed)
            } else {
                canopyMain.addPath(leaf, transform: placed)
            }
        }

        let foliageScale: CGFloat = switch season {
        case .spring: 0.64
        case .summer: 1.0
        case .fall: 0.82
        case .winter: 0
        }

        // Build primary limbs from mid-trunk upward, ending in natural ascending crown forks.
        let primaryCount = 7 + Int(random.next(0, 3))
        var nextSide: CGFloat = index % 2 == 0 ? -1 : 1
        for i in 0..<primaryCount {
            let frac = CGFloat(i) / CGFloat(max(primaryCount - 1, 1))
            let t = 0.36 + 0.56 * frac + random.next(-0.025, 0.025)
            let clampedT = min(0.95, max(0.34, t))
            let origin = spine(clampedT)
            let out = nextSide
            nextSide = random.next(0, 1) < 0.82 ? -nextSide : nextSide

            // Oval/vase birch crown envelope: widest in the mid-crown, tapering toward top.
            let crownShape = sin(min(1, (clampedT - 0.28) / 0.72) * .pi)
            let reach = (16 + 22 * crownShape) * random.next(0.84, 1.18) * widthScale * unit
            let lift = reach * random.next(0.68, 1.05) * (0.85 + clampedT * 0.35)
            let spread = reach * random.next(0.72, 1.02)

            let end = CGPoint(x: origin.x + out * spread, y: origin.y - lift)
            let ctrl = CGPoint(x: origin.x + out * spread * random.next(0.42, 0.62),
                               y: origin.y - lift * random.next(0.24, 0.44))

            let baseW = max(0.95 * unit, trunkWidth(clampedT) * random.next(0.36, 0.48))
            let tipW = max(0.42 * unit, baseW * 0.22)
            addTaperedLimb(into: &primaryLimbs, from: origin, control: ctrl, to: end, w0: baseW, w1: tipW)

            if clampedT < 0.82 {
                scars.append((clampedT, out))
            }

            // Delicate curved frost/snow sliver hugging the upper curve of lower limb crotches.
            if season == .winter, clampedT < 0.76, random.next(0, 1) < 0.55 {
                let s0 = quadPoint(origin, ctrl, end, t: 0.08)
                let sMid = quadPoint(origin, ctrl, end, t: 0.22)
                let s1 = quadPoint(origin, ctrl, end, t: 0.36)
                let thick = max(1.0 * unit, baseW * 0.65)
                var sliver = Path()
                sliver.move(to: CGPoint(x: s0.x, y: s0.y - thick * 0.3))
                sliver.addQuadCurve(to: CGPoint(x: s1.x, y: s1.y - thick * 0.2),
                                    control: CGPoint(x: sMid.x, y: sMid.y - thick * 1.15))
                sliver.addQuadCurve(to: CGPoint(x: s0.x, y: s0.y - thick * 0.3),
                                    control: CGPoint(x: sMid.x, y: sMid.y - thick * 0.15))
                sliver.closeSubpath()
                forkSnow.addPath(sliver)
            }

            // Secondary forks branching gracefully off the primary limb.
            let forkCount = 2 + Int(random.next(0, 2))
            for f in 0..<forkCount {
                let along = random.next(0.38, 0.86)
                let fStart = quadPoint(origin, ctrl, end, t: along)
                let fDir: CGFloat = (f == 0) ? out : (random.next(0, 1) < 0.6 ? out : -out * 0.45)
                let fLen = reach * random.next(0.36, 0.56)
                let fEnd = CGPoint(
                    x: fStart.x + fDir * fLen * random.next(0.55, 0.92),
                    y: fStart.y - fLen * random.next(0.45, 0.92)
                )
                let fCtrl = CGPoint(
                    x: (fStart.x + fEnd.x) * 0.5 + fDir * fLen * 0.14,
                    y: (fStart.y + fEnd.y) * 0.5 + fLen * 0.06
                )
                let fw0 = max(0.52 * unit, baseW * (1 - along * 0.55) * 0.62)
                addTaperedLimb(into: &secondaryLimbs, from: fStart, control: fCtrl, to: fEnd,
                               w0: fw0, w1: max(0.30 * unit, fw0 * 0.24))

                // Delicate weeping silver-birch twigs draping softly from the secondary fork.
                let twigCount = season == .winter ? 1 : 2
                for _ in 0..<twigCount {
                    let ts = random.next(0.48, 1.0)
                    let tStart = quadPoint(fStart, fCtrl, fEnd, t: ts)
                    let fall = random.next(8, 18) * unit * (season == .winter ? 0.56 : 1.0)
                    let drift = out * random.next(1.5, 6.0) * unit
                    let tEnd = CGPoint(x: tStart.x + drift, y: tStart.y + fall)
                    let tCtrl = CGPoint(x: tStart.x + drift * 1.25, y: tStart.y + fall * 0.22)
                    twigs.move(to: tStart)
                    twigs.addQuadCurve(to: tEnd, control: tCtrl)

                    // Fluttering birch leaves strung lightly along the draping twig.
                    if foliageScale > 0 {
                        let twigLeaves = max(1, Int(fall / unit / 4.2 * foliageScale))
                        for _ in 0..<twigLeaves {
                            let s = random.next(0.25, 1.0)
                            let lp = quadPoint(tStart, tCtrl, tEnd, t: s)
                            addBirchLeaf(
                                at: CGPoint(x: lp.x + random.next(-2.5, 2.5) * unit, y: lp.y),
                                tilt: random.next(-0.6, 0.6),
                                sizeScale: 0.85
                            )
                        }
                    }
                }

                // Layered leafy foliage cluster around the secondary fork tip.
                if foliageScale > 0 {
                    let cloudRadius = (7.2 + fLen / unit * 0.40) * foliageScale * unit
                    addLeafyBacking(at: fEnd, radius: cloudRadius)

                    let leafCount = max(4, Int((8 + fLen / unit * 0.85) * foliageScale))
                    for _ in 0..<leafCount {
                        let angle = random.next(0, .pi * 2)
                        let dist = sqrt(random.next(0, 1)) * cloudRadius * 1.15
                        let dx = cos(angle) * dist * 1.14
                        let dy = sin(angle) * dist * 0.90
                        addBirchLeaf(
                            at: CGPoint(x: fEnd.x + dx, y: fEnd.y + dy),
                            tilt: random.next(-1.3, 1.3),
                            sizeScale: random.next(0.85, 1.15),
                            sunlitBias: dy < 0 ? 1.0 : 0.0
                        )
                    }
                }

                // Spring catkins hanging gently from outer twig tips.
                if season == .spring, random.next(0, 1) < 0.72 {
                    let cCount = 1 + Int(random.next(0, 2))
                    for _ in 0..<cCount {
                        let cStart = CGPoint(x: fEnd.x + random.next(-4, 4) * unit,
                                             y: fEnd.y + random.next(-1, 3) * unit)
                        let cLen = random.next(3.2, 5.4) * unit
                        catkins.move(to: cStart)
                        catkins.addQuadCurve(
                            to: CGPoint(x: cStart.x + out * 1.1 * unit, y: cStart.y + cLen),
                            control: CGPoint(x: cStart.x + out * 1.5 * unit, y: cStart.y + cLen * 0.45)
                        )
                    }
                }
            }

            // Leafy mass around the primary limb's outer end as well.
            if foliageScale > 0 {
                let endRadius = (8.0 + reach / unit * 0.26) * foliageScale * unit
                addLeafyBacking(at: end, radius: endRadius)
                let endLeaves = max(5, Int(reach / unit * 0.65 * foliageScale))
                for _ in 0..<endLeaves {
                    let dx = (random.next(-1, 1) + random.next(-1, 1)) * endRadius * 0.68
                    let dy = (random.next(-1, 1) + random.next(-1, 1)) * endRadius * 0.58
                    addBirchLeaf(
                        at: CGPoint(x: end.x + dx, y: end.y + dy),
                        tilt: random.next(-1.4, 1.4),
                        sunlitBias: dy < 0 ? 1.0 : 0.0
                    )
                }
            }
        }

        // Graceful forked crown peak at the top of the trunk (no blunt cutoff rod).
        let apexOrigin = spine(0.90)
        for dir in [CGFloat(-1), CGFloat(1)] {
            let apexLen = random.next(11, 18) * widthScale * unit
            let apexEnd = CGPoint(x: apexOrigin.x + dir * apexLen * random.next(0.35, 0.65),
                                  y: apexOrigin.y - apexLen * random.next(0.85, 1.12))
            let apexCtrl = CGPoint(x: apexOrigin.x + dir * apexLen * 0.22,
                                   y: apexOrigin.y - apexLen * 0.48)
            addTaperedLimb(into: &primaryLimbs, from: apexOrigin, control: apexCtrl, to: apexEnd,
                           w0: max(0.85 * unit, trunkWidth(0.90) * 0.72), w1: 0.32 * unit)
            if foliageScale > 0 {
                let topR = 9.0 * foliageScale * unit
                addLeafyBacking(at: apexEnd, radius: topR)
                for _ in 0..<Int(12 * foliageScale) {
                    let dx = (random.next(-1, 1) + random.next(-1, 1)) * topR * 0.7
                    let dy = (random.next(-1, 1) + random.next(-1, 1)) * topR * 0.6
                    addBirchLeaf(at: CGPoint(x: apexEnd.x + dx, y: apexEnd.y + dy),
                                 tilt: random.next(-1.2, 1.2), sunlitBias: 0.9)
                }
            }
        }

        // Build the trunk polygon (up to t = 0.93, smoothly meeting the crown forks).
        let steps = stride(from: CGFloat(0), through: 0.93, by: 0.035)
        let trunkLeft = steps.map { CGPoint(x: spine($0).x - trunkWidth($0) * 0.5, y: spine($0).y) }
        let trunkRight = steps.reversed().map { CGPoint(x: spine($0).x + trunkWidth($0) * 0.5, y: spine($0).y) }
        var trunk = Path()
        trunk.addLines(trunkLeft + trunkRight)
        trunk.closeSubpath()

        // Cylindrical right-side shading strip on the trunk.
        var shade = Path()
        shade.addLines(
            steps.map { CGPoint(x: spine($0).x + trunkWidth($0) * 0.08, y: spine($0).y) }
                + trunkRight
        )
        shade.closeSubpath()

        // Soft bright highlight edge on the left side of the trunk.
        var highlight = Path()
        highlight.addLines(
            trunkLeft
                + steps.reversed().map { CGPoint(x: spine($0).x - trunkWidth($0) * 0.14, y: spine($0).y) }
        )
        highlight.closeSubpath()

        // Furrowed dark basal bark at the root flare.
        var foot = Path()
        let footTop = random.next(0.06, 0.10)
        let footU = stride(from: CGFloat(0), through: 1, by: 0.1)
        foot.addLines(footU.map { u in
            let jag = (u.truncatingRemainder(dividingBy: 0.2) < 0.1 ? 0.022 : -0.012)
                * (1 - abs(u - 0.5))
            let t = max(0.02, footTop + jag)
            let p = spine(t), w = trunkWidth(t)
            return CGPoint(x: p.x - w * 0.5 + w * u, y: p.y)
        })
        foot.addLine(to: CGPoint(x: spine(0).x + trunkWidth(0) * 0.5, y: base + 3))
        foot.addLine(to: CGPoint(x: spine(0).x - trunkWidth(0) * 0.5, y: base + 3))
        foot.closeSubpath()

        // Fine, delicate horizontal paper-birch lenticels + subtle peeling smudges.
        var lenticels = Path()
        var faintMarks = Path()
        var t = footTop + random.next(0.02, 0.04)
        while t < 0.86 {
            let center = spine(t), w = trunkWidth(t)
            let len = w * random.next(0.22, 0.52)
            let startX = center.x - w * 0.44 + random.next(0, max(0, w * 0.88 - len))
            let tiltY = random.next(-0.25, 0.25) * unit
            lenticels.move(to: CGPoint(x: startX, y: center.y))
            lenticels.addLine(to: CGPoint(x: startX + len, y: center.y + tiltY))

            if random.next(0, 1) < 0.35 {
                let offsetY = random.next(1.3, 2.4) * unit
                faintMarks.move(to: CGPoint(x: startX + len * 0.15, y: center.y - offsetY))
                faintMarks.addLine(to: CGPoint(x: startX + len * 0.78, y: center.y - offsetY + tiltY))
            }
            t += random.next(0.032, 0.068)
        }

        // Small realistic dark branch-scar knots beneath low limbs (proportional to trunk width).
        var knots = Path()
        for scar in scars {
            let center = spine(scar.t - 0.008)
            let w = trunkWidth(scar.t)
            let kw = w * 0.48
            let kh = w * 0.32
            let kx = center.x + scar.side * w * 0.16
            knots.move(to: CGPoint(x: kx - kw * 0.5, y: center.y - kh * 0.35))
            knots.addQuadCurve(to: CGPoint(x: kx + kw * 0.5, y: center.y - kh * 0.35),
                               control: CGPoint(x: kx, y: center.y + kh * 0.85))
            knots.addQuadCurve(to: CGPoint(x: kx - kw * 0.5, y: center.y - kh * 0.35),
                               control: CGPoint(x: kx, y: center.y + kh * 0.05))
            knots.closeSubpath()
        }

        // MARK: Render Birch Layers

        let twigStyle = StrokeStyle(lineWidth: max(0.55 * unit, 0.45), lineCap: .round)
        let lenticelStyle = StrokeStyle(lineWidth: max(0.65 * unit, 0.5), lineCap: .round)
        let faintMarkStyle = StrokeStyle(lineWidth: max(0.5 * unit, 0.4), lineCap: .round)
        let catkinStyle = StrokeStyle(lineWidth: max(1.15 * unit, 0.9), lineCap: .round)
        let catkinColor = isDark ? RGB(hex: 0xD8BE6C).color : RGB(hex: 0xB89844).color

        // 1. Back leafy shadow foliage (gives lush depth with real leaf edges, never circles).
        if let colors = leafPalette {
            let shadowAlpha = (isDark ? 0.20 : 0.17) * depth
            context.fill(canopyShadow, with: .color(colors.shadow.opacity(shadowAlpha)))
        }

        // 2. Two-tone branching: fine dark twigs, medium secondary forks, paler primary limbs.
        let primaryLimbColor = isDark
            ? RGB(hex: 0xBAC4D2).color.opacity((season == .winter ? 0.32 : 0.25) * depth)
            : palette.ink.opacity((season == .winter ? 0.24 : 0.20) * depth)
        let secondaryLimbColor = isDark
            ? palette.ink.opacity((season == .winter ? 0.23 : 0.18) * depth)
            : palette.ink.opacity((season == .winter ? 0.27 : 0.22) * depth)
        let twigColor = isDark
            ? palette.ink.opacity((season == .winter ? 0.15 : 0.11) * depth)
            : palette.ink.opacity((season == .winter ? 0.17 : 0.12) * depth)
        context.stroke(twigs, with: .color(twigColor), style: twigStyle)
        context.fill(secondaryLimbs, with: .color(secondaryLimbColor))
        context.fill(primaryLimbs, with: .color(primaryLimbColor))

        // 3. Paper-birch trunk (opaque over trees behind it, with 3D shading and bark marks).
        if isDark {
            let barkBase = RGB(hex: 0xCCD4DF).color
            let barkDark = RGB(hex: 0x222732).color
            context.fill(trunk, with: .color(palette.canvas))
            context.fill(trunk, with: .color(barkBase.opacity(0.37 * depth)))
            context.fill(highlight, with: .color(Color.white.opacity(0.06 * depth)))
            context.fill(shade, with: .color(palette.canvas.opacity(0.42)))
            context.fill(foot, with: .color(palette.canvas.opacity(0.76)))
            context.fill(knots, with: .color(barkDark.opacity(0.70)))
            context.stroke(faintMarks, with: .color(barkDark.opacity(0.32)), style: faintMarkStyle)
            context.stroke(lenticels, with: .color(barkDark.opacity(0.64)), style: lenticelStyle)
        } else {
            let barkPaper = RGB(hex: 0xFCFBF8).color
            let barkMark = RGB(hex: 0x3D3A36).color
            context.fill(trunk, with: .color(barkPaper))
            context.fill(shade, with: .color(palette.ink.opacity(0.08 * depth)))
            context.stroke(trunk, with: .color(palette.ink.opacity(0.16 * depth)), lineWidth: 0.65)
            context.fill(foot, with: .color(barkMark.opacity(0.40 * depth)))
            context.fill(knots, with: .color(barkMark.opacity(0.44 * depth)))
            context.stroke(faintMarks, with: .color(barkMark.opacity(0.19 * depth)), style: faintMarkStyle)
            context.stroke(lenticels, with: .color(barkMark.opacity(0.40 * depth)), style: lenticelStyle)
        }

        // 4. Crisp layered birch leaves & highlights (draped lightly over upper trunk & limbs).
        if let colors = leafPalette {
            let mainAlpha = (isDark ? 0.28 : 0.35) * depth
            let brightAlpha = (isDark ? 0.26 : 0.31) * depth
            let accentAlpha = (isDark ? 0.25 : 0.30) * depth
            context.fill(canopyMain, with: .color(colors.main.opacity(mainAlpha)))
            context.fill(canopyAccent, with: .color(colors.accent.opacity(accentAlpha)))
            context.fill(canopyBright, with: .color(colors.bright.opacity(brightAlpha)))
        }

        // 5. Spring catkins or delicate winter snow slivers resting along upper limb crotches.
        if season == .spring {
            context.stroke(catkins, with: .color(catkinColor.opacity(isDark ? 0.28 : 0.36)), style: catkinStyle)
        } else if season == .winter {
            drawPineSnow(forkSnow, strength: isDark ? 0.24 : 0.70, shadowStrength: isDark ? 0.03 : 0.13,
                         unit: unit, in: &context)
        }
    }

    // MARK: Geometry Helpers

    /// Pointed diamond-ovate paper-birch leaf centered at the origin.
    private func birchLeafPath(length: CGFloat, fullness: CGFloat = 0.36) -> Path {
        let halfL = length * 0.5
        let halfW = length * fullness
        var leaf = Path()
        leaf.move(to: CGPoint(x: 0, y: -halfL))
        leaf.addQuadCurve(to: CGPoint(x: 0, y: halfL), control: CGPoint(x: halfW, y: halfL * 0.15))
        leaf.addQuadCurve(to: CGPoint(x: 0, y: -halfL), control: CGPoint(x: -halfW, y: halfL * 0.15))
        leaf.closeSubpath()
        return leaf
    }

    private func quadPoint(_ p0: CGPoint, _ c: CGPoint, _ p1: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * p0.x + 2 * u * t * c.x + t * t * p1.x,
            y: u * u * p0.y + 2 * u * t * c.y + t * t * p1.y
        )
    }

    private func quadTangent(_ p0: CGPoint, _ c: CGPoint, _ p1: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: 2 * u * (c.x - p0.x) + 2 * t * (p1.x - c.x),
            y: 2 * u * (c.y - p0.y) + 2 * t * (p1.y - c.y)
        )
    }
}

/// The time of year the start page's forest dresses for.
public enum ForestSeason: String, CaseIterable, Sendable {
    case spring, summer, fall, winter

    /// The season by the month, turned around south of the equator, which
    /// the time zone gives away.
    public static func current(at date: Date = Date(), in zone: TimeZone = .current) -> ForestSeason {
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

#if !os(macOS)
/// A few fireflies over the trees, each glowing and fading in its own
/// time and drifting a little. Core Animation runs them, so they cost
/// next to nothing. Without motion they hold a faint steady glow.
private struct Fireflies: View {
    let color: Color
    let moving: Bool
    let zone: CGRect
    @State private var lit = false

    var body: some View {
        ZStack {
            ForEach(0..<7, id: \.self) { index in
                let random = Chance(index, 11)
                let x = zone.minX + zone.width * random.next(0.06, 0.94)
                let y = zone.minY + zone.height * random.next(0, 1)
                let period = Double(random.next(3.2, 6.5)), delay = Double(random.next(0, 4))
                let drift = random.next(-12, 12)
                Circle()
                    .fill(color)
                    .frame(width: 3.5, height: 3.5)
                    .shadow(color: color, radius: 5)
                    .opacity(moving ? (lit ? 0.95 : 0.04) : 0.4)
                    .offset(x: moving ? (lit ? drift : -drift) : 0, y: moving ? (lit ? -7 : 5) : 0)
                    .position(x: x, y: y)
                    .animation(moving ? .easeInOut(duration: period).repeatForever(autoreverses: true).delay(delay) : nil, value: lit)
            }
        }
        .onAppear { lit = true }
    }
}
#endif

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
