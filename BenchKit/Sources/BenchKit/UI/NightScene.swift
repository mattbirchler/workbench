import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The website's look, for the pages of the apps that wear it: the colors of
/// its Sunset hero and its display face. These don't follow the theme. The
/// artwork is always night, so what sits on it is always light.
///
/// The artwork and the font are each app's own resources (the same files
/// the site serves), found in the main bundle.
public enum Brand {
    /// The sky's darkest blue, behind the artwork and under its edges.
    public static let night = RGB(hex: 0x050D29).color
    public static let ink = Color.white
    /// Body text on the sky.
    public static let inkSoft = RGB(hex: 0xE1E7FC).color
    /// The moon, and marks that should feel lit by it.
    public static let moon = RGB(hex: 0xFFE4CA).color
    /// The warm orange of the horizon.
    public static let ember = RGB(hex: 0xFFB48F).color
    /// The site's green and blue, for marks beside the warm two.
    public static let mint = RGB(hex: 0x7CF0C0).color
    public static let sky = RGB(hex: 0x98BAFF).color
    /// The main button: cream, with the night sky's blue for its label.
    public static let button = RGB(hex: 0xFFF5EA).color
    public static let onButton = RGB(hex: 0x101731).color
    /// A dark pane of glass for panels and chips that sit on the artwork.
    public static let glass = RGB(hex: 0x101B45).color.opacity(0.66)
    public static let glassEdge = Color.white.opacity(0.2)
    /// Under text that crosses a bright part of the sky.
    public static let textShadow = RGB(hex: 0x101737).color

    private static let hasDisplayFace: Bool = {
        guard let url = Bundle.main.url(forResource: "DMSans", withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    /// DM Sans, the site's display face, at exactly this size and at a
    /// weight on its variable axis (the site's titles are 650, between
    /// semibold and bold). The system's bold if the font isn't bundled.
    public static func displayFont(size: CGFloat, weight: CGFloat = 650) -> Font {
        guard hasDisplayFace else { return .system(size: size, weight: .bold) }
        let weightAxis = 0x7767_6874, opticalSizeAxis = 0x6F70_737A // 'wght', 'opsz'
        let variation = [weightAxis: weight, opticalSizeAxis: min(max(size, 9), 40)]
        #if canImport(UIKit)
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "DM Sans",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variation,
        ])
        return Font(UIFont(descriptor: descriptor, size: size))
        #else
        let descriptor = NSFontDescriptor(fontAttributes: [.family: "DM Sans", .variation: variation])
        guard let font = NSFont(descriptor: descriptor, size: size) else { return .system(size: size, weight: .bold) }
        return Font(font)
        #endif
    }

    /// How tightly the site sets a display title of this size.
    public static func tracking(size: CGFloat) -> CGFloat { -0.04 * size }
}

/// One of the website's night scenes, filling its view: the Sunset of the
/// site's hero with its rising moon and shooting stars, then the forest
/// and the lake the site scrolls through.
public struct NightScene: View {
    public enum Art: String, Sendable {
        case sunset, forest, lake
    }

    let art: Art
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.motionLevel) private var motionLevel
    @State private var risen = false
    @State private var began = Date.now

    public init(art: Art) {
        self.art = art
    }

    /// Still when the system asks for less motion, or the app's own Motion
    /// setting is turned down.
    private var reduceMotion: Bool { systemReduceMotion || motionLevel != .full }

    /// A painting, and how it's placed.
    private struct Painting {
        let image: PlatformImage
        /// Width over height.
        let aspect: CGFloat
        /// How far it's enlarged past filling the view.
        var zoom: CGFloat = 1
        /// Which part stays in view when the painting is taller than the
        /// view: 0 keeps its top edge at the view's, 1 its bottom.
        var anchor: CGFloat = 0
        /// The crescent painted into it, as fractions of the painting.
        var moon: UnitPoint?
        /// The sky's color around that crescent, to cover it with.
        var moonSky = RGB(hex: 0x020F30)
    }

    @MainActor private static var loaded: [String: PlatformImage] = [:]

    @MainActor private static func image(_ name: String) -> PlatformImage? {
        if let image = loaded[name] { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp"),
              let image = PlatformImage(contentsOfFile: url.path) else { return nil }
        loaded[name] = image
        return image
    }

    /// The painting for a view of this size. The Sunset has a tall version
    /// for a tall view, like a phone's, where the app bundles one.
    @MainActor private func painting(for size: CGSize) -> Painting? {
        if art == .sunset, size.height > size.width * 1.15, let image = Self.image("sunset-portrait") {
            // In a view squarer than the painting, more of its foot than
            // its head stays in view, to keep the horizon.
            return Painting(image: image, aspect: 941.0 / 1672, anchor: 0.75, moon: UnitPoint(x: 0.142, y: 0.115),
                            moonSky: RGB(hex: 0x010A27))
        }
        guard let image = Self.image(art.rawValue) else { return nil }
        // The wide Sunset is enlarged so its horizon sits under a page's
        // centered text rather than through it.
        return art == .sunset
            ? Painting(image: image, aspect: 2, zoom: 1.22, moon: UnitPoint(x: 0.1333, y: 0.277))
            : Painting(image: image, aspect: 2)
    }

    public var body: some View {
        GeometryReader { proxy in
            let painting = painting(for: proxy.size)
            let frame = painting.map { Self.frame(of: $0, in: proxy.size) } ?? CGRect(origin: .zero, size: proxy.size)
            ZStack(alignment: .topLeading) {
                Brand.night
                if let painting {
                    Image(platformImage: painting.image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        // Back to the view's own size, or the painting's
                        // would become the size of everything drawn over it.
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                if art == .sunset, let painting, let moon = painting.moon {
                    sky(sky: painting.moonSky.color, painted: CGPoint(x: frame.minX + frame.width * moon.x, y: frame.minY + frame.height * moon.y),
                        patch: max(frame.height * 0.06 * (frame.width > frame.height ? 1 : 0.4), 14),
                        size: proxy.size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where a painting sits: covering the view and centered across it.
    private static func frame(of painting: Painting, in size: CGSize) -> CGRect {
        let height = max(size.height, size.width / painting.aspect) * painting.zoom
        let width = height * painting.aspect
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) * painting.anchor, width: width, height: height)
    }

    /// The moon and the shooting stars. A crescent is painted into the
    /// artwork, which a narrow view would cut in half, so as on the site
    /// it's covered with a patch of sky and drawn again where it can move.
    @ViewBuilder private func sky(sky: Color, painted: CGPoint, patch: CGFloat, size: CGSize) -> some View {
        let tall = size.height > size.width
        Circle()
            .fill(RadialGradient(stops: [.init(color: sky, location: 0),
                                         .init(color: sky, location: 0.55),
                                         .init(color: sky.opacity(0), location: 1)],
                                 center: .center, startRadius: 0, endRadius: patch))
            .frame(width: patch * 2, height: patch * 2)
            .position(painted)
        let moon = min(max(size.width * 0.026, tall ? 22 : 26), 46)
        Crescent()
            .fill(Brand.moon)
            .frame(width: moon, height: moon)
            .shadow(color: RGB(hex: 0xFFC690).color.opacity(0.33), radius: 2)
            .shadow(color: RGB(hex: 0xFFA66C).color.opacity(0.4), radius: 8)
            .rotationEffect(.degrees(risen ? 9 : 0))
            // Where the painted one was, or just inside the view when
            // that's off its edge.
            .position(x: max(size.width * (tall ? 0.142 : 0.12), moon * 2), y: max(painted.y, moon * 3))
            .offset(x: risen ? size.width * 0.05 : 0, y: risen ? (tall ? -16 : -74) : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.timingCurve(0.18, 0.55, 0.45, 1, duration: 55)) { risen = true }
            }
        if !reduceMotion {
            TimelineView(.animation) { timeline in
                Canvas { context, size in
                    let time = timeline.date.timeIntervalSince(began)
                    for meteor in tall ? Meteor.tall : Meteor.wide { meteor.draw(in: &context, size: size, at: time) }
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

/// The site's crescent moon: a disc with a slightly larger one cut from it.
private struct Crescent: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        let unit = rect.width / 40
        func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: rect.minX + (x - radius) * unit, y: rect.minY + (y - radius) * unit,
                                   width: radius * 2 * unit, height: radius * 2 * unit))
        }
        return disc(16.96, 16.82, 19).subtracting(disc(13.31, 14.02, 20))
    }
}

/// A shooting star: a streak that crosses a corner of the sky in about a
/// second, every eighteen. The three on the site, with its timings.
private struct Meteor: Sendable {
    /// Where it starts, as fractions of the view.
    let start: UnitPoint
    /// Its length: a share of the view's width, up to a limit.
    let length: CGFloat
    let limit: CGFloat
    /// The way its tail points, clockwise from the right.
    let degrees: Double
    let delay: TimeInterval

    static let period: TimeInterval = 18
    /// Over a wide view, like a Mac window.
    static let wide = [
        Meteor(start: UnitPoint(x: 0.94, y: 0.11), length: 0.07, limit: 132, degrees: -27, delay: 1.2),
        Meteor(start: UnitPoint(x: 0.05, y: 0.12), length: 0.06, limit: 98, degrees: 198, delay: 6),
        Meteor(start: UnitPoint(x: 0.97, y: 0.24), length: 0.07, limit: 110, degrees: -17, delay: 13),
    ]
    /// Over a tall one, like a phone: across the top, on shallower paths.
    static let tall = [
        Meteor(start: UnitPoint(x: 0.94, y: 0.09), length: 0.2, limit: 132, degrees: -18, delay: 1.2),
        Meteor(start: UnitPoint(x: 0.32, y: 0.1), length: 0.16, limit: 98, degrees: 194, delay: 6),
        Meteor(start: UnitPoint(x: 0.75, y: 0.1), length: 0.18, limit: 110, degrees: -12, delay: 13),
    ]

    func draw(in context: inout GraphicsContext, size: CGSize, at time: TimeInterval) {
        guard time >= delay else { return }
        let phase = (time - delay).truncatingRemainder(dividingBy: Self.period) / Self.period
        guard phase < 0.06 else { return }
        // Flares as it stretches out, then fades as it shrinks away.
        let opacity, travel, stretch: CGFloat
        if phase < 0.03 {
            let t = phase / 0.03
            opacity = t < 0.5 ? 0.95 * t * 2 : 0.95 - 0.1 * (t - 0.5) * 2
            travel = 1.2 * t
            stretch = 0.15 + 0.85 * t
        } else {
            let t = (phase - 0.03) / 0.03
            opacity = 0.85 * (1 - t)
            travel = 1.2 + 1.2 * t
            stretch = 1 - 0.9 * t
        }
        let length = min(size.width * self.length, limit)
        var streak = context
        streak.opacity = opacity
        streak.translateBy(x: size.width * start.x, y: size.height * start.y)
        streak.rotate(by: .degrees(degrees))
        streak.translateBy(x: -travel * length, y: 0)
        streak.scaleBy(x: stretch, y: 1)
        streak.fill(Path(CGRect(x: 0, y: -1, width: length, height: 2)),
                    with: .linearGradient(Gradient(stops: [.init(color: RGB(hex: 0xFFF9ED).color, location: 0),
                                                           .init(color: RGB(hex: 0xAECFFF).color.opacity(0.6), location: 0.18),
                                                           .init(color: .clear, location: 1)]),
                                          startPoint: .zero, endPoint: CGPoint(x: length, y: 0)))
        streak.fill(Path(ellipseIn: CGRect(x: -9, y: -7, width: 14, height: 14)),
                    with: .radialGradient(Gradient(colors: [RGB(hex: 0xCCDEFF).color.opacity(0.7), .clear]),
                                          center: CGPoint(x: -2, y: 0), startRadius: 0, endRadius: 7))
        streak.fill(Path(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4)), with: .color(RGB(hex: 0xFFFBEF).color))
    }
}
