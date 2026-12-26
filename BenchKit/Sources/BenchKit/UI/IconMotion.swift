import SwiftUI

/// How one icon answers the pointer: what each of its pieces does while the
/// button it's in is hovered, and what it does on a click.
///
/// The rules: a hover moves into a pose and stays there until the pointer
/// leaves, so nothing loops. Moves are small, a few percent of the icon, and
/// say what the button does (a lid lifts, an arrow leaves its box). Icons
/// that report a state (a check, a warning) never move under the pointer,
/// because motion there would read as the state changing.
struct IconMotion {
    /// Where a piece sits compared with the artwork. Offsets are fractions
    /// of the icon's height, so a move looks the same at every size.
    struct Pose: Equatable {
        var x = 0.0
        var y = 0.0
        var degrees = 0.0
        var scaleX = 1.0
        var scaleY = 1.0

        static let rest = Pose()

        init(x: Double = 0, y: Double = 0, degrees: Double = 0, scale: Double = 1) {
            self.init(x: x, y: y, degrees: degrees, scaleX: scale, scaleY: scale)
        }

        init(x: Double = 0, y: Double = 0, degrees: Double = 0, scaleX: Double, scaleY: Double) {
            self.x = x
            self.y = y
            self.degrees = degrees
            self.scaleX = scaleX
            self.scaleY = scaleY
        }

        /// This much of the way from rest to the pose; past it above 1, and
        /// to the other side of rest below 0.
        func part(_ amount: Double) -> Pose {
            Pose(x: x * amount, y: y * amount, degrees: degrees * amount,
                 scaleX: 1 + (scaleX - 1) * amount, scaleY: 1 + (scaleY - 1) * amount)
        }
    }

    /// A move that plays once and ends where it began.
    struct Swing {
        /// The furthest it goes.
        var to: Pose
        /// Half of one goes out and back; more swing to both sides, dying down.
        var cycles = 0.5
        var duration = 0.4
        /// Plays as the pointer arrives. Otherwise it plays on a click.
        var onHover = false
    }

    struct Layer {
        /// The piece's name in `PARTS` in scripts/mingcute-symbols.py, or
        /// nil for the whole icon.
        var part: String?
        var hover = Pose.rest
        /// While the button is held down. Nil keeps the hover pose.
        var pressed: Pose?
        /// Degrees it turns on every click, on top of its pose.
        var turn = 0.0
        var swing: Swing?
        /// The point it turns and scales around, in the whole icon.
        var anchor = UnitPoint.center
        /// Starts a little after the pointer arrives, so pieces can follow
        /// one another.
        var delay = 0.0
    }

    var layers: [Layer]

    /// The pieces of the icons that have them, in the order they're layered
    /// in "mingcute.<icon>.pieces". Matches `PARTS` in
    /// scripts/mingcute-symbols.py.
    static let pieceNames: [String: [String]] = [
        "add-square-line": ["plus", "frame"],
        "arrow-down-circle-line": ["arrow", "ring"],
        "arrow-up-circle-line": ["arrow", "ring"],
        "braces-line": ["right", "left"],
        "chat-1-line": ["lines", "bubble"],
        "chat-2-line": ["eyes", "bubble"],
        "clipboard-line": ["lines", "board"],
        "code-line": ["slash", "right", "left"],
        "compass-line": ["needle", "ring"],
        "copy-2-line": ["front", "back"],
        "delete-2-line": ["lid", "can"],
        "edit-line": ["page", "pencil"],
        "external-link-line": ["box", "arrow"],
        "file-new-line": ["plus", "page"],
        "file-search-line": ["lens", "page"],
        "git-compare-line": ["left", "right"],
        "git-pull-request-line": ["left", "right"],
        "group-line": ["front", "back"],
        "history-line": ["ring", "hands"],
        "link-line": ["lower", "upper"],
        "list-check-line": ["bottom", "middle", "top"],
        "magic-2-line": ["wand", "sparks"],
        "message-3-line": ["eyes", "bubble"],
        "mic-line": ["stand", "capsule"],
        "moon-sleep-line": ["moon", "z"],
        "more-2-line": ["bottom", "middle", "top"],
        "new-folder-line": ["plus", "folder"],
        "question-line": ["mark", "ring"],
        "sparkles-2-line": ["big", "small"],
        "sparkles-line": ["small", "big"],
        "target-line": ["arrow", "rings"],
        "terminal-box-line": ["cursor", "prompt", "frame"],
        "time-line": ["hands", "ring"],
        "user-3-line": ["body", "head"],
        "volume-line": ["speaker", "far", "near"],
    ]

    /// The whole icon moving as one.
    static func whole(_ hover: Pose, pressed: Pose? = nil, turn: Double = 0, swing: Swing? = nil,
                      anchor: UnitPoint = .center) -> IconMotion {
        IconMotion(layers: [Layer(hover: hover, pressed: pressed, turn: turn, swing: swing, anchor: anchor)])
    }

    static func pieces(_ layers: Layer...) -> IconMotion { IconMotion(layers: layers) }

    /// For an icon with nothing of its own to say: it swells a touch.
    static let standard = whole(Pose(scale: 1.1))

    /// The motion for an icon, by its SF Symbol name.
    static func motion(for symbol: String) -> IconMotion { table[symbol] ?? standard }

    /// By SF Symbol name, like `BenchSymbol.mingCute`.
    static let table: [String: IconMotion] = {
        var table: [String: IconMotion] = [
            // Making and opening things
            "plus": .whole(Pose(degrees: 90)),
            "plus.square": .pieces(Layer(part: "frame"), Layer(part: "plus", hover: Pose(degrees: 90))),
            "folder.badge.plus": .pieces(Layer(part: "folder"),
                                         Layer(part: "plus", hover: Pose(degrees: 90), anchor: UnitPoint(x: 0.5, y: 0.555))),
            "doc.badge.plus": .pieces(Layer(part: "page"),
                                      Layer(part: "plus", hover: Pose(degrees: 90), anchor: UnitPoint(x: 0.5, y: 0.61))),
            "arrow.up.forward.app": .pieces(Layer(part: "box"), leaving(part: "arrow")),
            "square.and.arrow.up": .whole(Pose(y: -0.08)),
            "folder": .whole(Pose(y: -0.06), pressed: .rest),
            "house": .whole(Pose(y: -0.06), pressed: .rest),
            "paperclip": .whole(Pose(degrees: -14), anchor: UnitPoint(x: 0.3, y: 0.2)),
            "link": .pieces(Layer(part: "lower", hover: Pose(x: 0.05, y: 0.05), pressed: Pose(x: -0.02, y: -0.02)),
                            Layer(part: "upper", hover: Pose(x: -0.05, y: -0.05), pressed: Pose(x: 0.02, y: 0.02))),
            "ticket": .whole(Pose(degrees: -10)),
            "tag": .whole(Pose(degrees: -14), anchor: UnitPoint(x: 0.3, y: 0.3)),
            "key": .whole(Pose(degrees: -14), anchor: UnitPoint(x: 0.7, y: 0.3)),

            // Changing things
            "trash": .pieces(Layer(part: "can"),
                             Layer(part: "lid", hover: Pose(y: -0.07, degrees: 12), pressed: .rest,
                                   anchor: UnitPoint(x: 0.88, y: 0.22))),
            "pencil": .pieces(Layer(part: "page"),
                              Layer(part: "pencil", hover: Pose(x: 0.03, y: -0.05), pressed: Pose(x: -0.03, y: 0.03))),
            "square.and.pencil": .whole(Pose(x: 0.02, y: -0.03, degrees: -8), anchor: .bottomLeading),
            "doc.on.doc": .pieces(Layer(part: "back", hover: Pose(x: 0.04, y: -0.04), pressed: Pose(x: -0.03, y: 0.03)),
                                  Layer(part: "front", hover: Pose(x: -0.04, y: 0.04), pressed: Pose(x: 0.02, y: -0.02))),
            "arrow.clockwise": .whole(Pose(degrees: 40), turn: 360),
            "arrow.triangle.2.circlepath": .whole(Pose(degrees: 30), turn: 180),
            "arrow.uturn.backward": .whole(Pose(degrees: -14)),
            "wand.and.stars": .pieces(Layer(part: "wand"),
                                      Layer(part: "sparks", hover: Pose(scale: 1.16), pressed: Pose(scale: 0.94),
                                            anchor: UnitPoint(x: 0.42, y: 0.42))),
            "sparkles": .pieces(Layer(part: "big", hover: Pose(degrees: 12, scale: 1.08), anchor: UnitPoint(x: 0.62, y: 0.38)),
                                Layer(part: "small", hover: Pose(degrees: -20, scale: 1.3),
                                      anchor: UnitPoint(x: 0.2, y: 0.78), delay: 0.05)),
            "sparkle": .pieces(Layer(part: "big", hover: Pose(degrees: 12, scale: 1.06), anchor: UnitPoint(x: 0.6, y: 0.6)),
                               Layer(part: "small", hover: Pose(scale: 1.2), anchor: UnitPoint(x: 0.22, y: 0.22), delay: 0.05)),
            "hammer": .whole(Pose(degrees: -16), pressed: Pose(degrees: 10), anchor: .bottom),
            "wrench.adjustable": .whole(Pose(degrees: -16)),
            "wrench.and.screwdriver": .whole(Pose(degrees: -16)),
            "gearshape": .whole(Pose(degrees: 60), turn: 60),
            "paintpalette": .whole(Pose(degrees: -14)),

            // Finding things
            "magnifyingglass": .whole(Pose(x: -0.04, y: -0.04, degrees: -8, scale: 1.06)),
            "doc.text.magnifyingglass": .pieces(Layer(part: "page"), Layer(part: "lens", hover: Pose(x: -0.05, y: -0.05))),
            "clock": .pieces(Layer(part: "ring"), Layer(part: "hands", hover: Pose(degrees: 90), turn: 360)),
            "clock.arrow.circlepath": .pieces(Layer(part: "ring", hover: Pose(degrees: -40), turn: -360), Layer(part: "hands")),
            "safari": .pieces(Layer(part: "ring"), Layer(part: "needle", hover: Pose(degrees: 70))),
            "globe": .whole(Pose(degrees: 18)),
            "square.grid.2x2": .whole(Pose(degrees: 90), pressed: Pose(degrees: 90, scale: 0.88)),
            "chart.bar": .whole(Pose(scaleX: 1, scaleY: 1.12), pressed: .rest, anchor: .bottom),
            "ellipsis.circle": .pieces(hop("top", delay: 0), hop("middle", delay: 0.05), hop("bottom", delay: 0.1)),

            // Code and agents
            "terminal": .pieces(Layer(part: "frame"),
                                Layer(part: "prompt", hover: Pose(x: 0.06)),
                                Layer(part: "cursor", hover: Pose(x: 0.04), swing: Swing(to: Pose(scaleX: 0.2, scaleY: 1), duration: 0.45, onHover: true),
                                      anchor: UnitPoint(x: 0.56, y: 0.67), delay: 0.04)),
            "chevron.left.forwardslash.chevron.right": .pieces(Layer(part: "slash"), Layer(part: "left", hover: Pose(x: -0.06)),
                                                               Layer(part: "right", hover: Pose(x: 0.06))),
            "curlybraces": .pieces(Layer(part: "left", hover: Pose(x: -0.06)), Layer(part: "right", hover: Pose(x: 0.06))),
            "arrow.triangle.pull": .pieces(Layer(part: "left"), Layer(part: "right", hover: Pose(y: -0.06))),
            "plusminus": .pieces(Layer(part: "left", hover: Pose(y: 0.05)), Layer(part: "right", hover: Pose(y: -0.05))),
            "checklist": .pieces(Layer(part: "top", hover: Pose(x: 0.05)), Layer(part: "middle", hover: Pose(x: 0.05), delay: 0.04),
                                 Layer(part: "bottom", hover: Pose(x: 0.05), delay: 0.08)),
            "list.bullet.clipboard": .pieces(Layer(part: "board"), Layer(part: "lines", hover: Pose(x: 0.05))),
            "bolt": .whole(Pose(scale: 1.06), swing: Swing(to: Pose(degrees: 10), cycles: 1.5, duration: 0.45, onHover: true)),
            "puzzlepiece.extension": .whole(Pose(degrees: -12)),
            "target": .pieces(Layer(part: "rings"),
                              Layer(part: "arrow", hover: Pose(x: 0.07, y: -0.07), pressed: Pose(x: -0.02, y: 0.02))),
            "play.fill": .whole(Pose(x: 0.06, scale: 1.05)),
            "play": .whole(Pose(x: 0.06, scale: 1.05)),

            // Talking
            "bubble.left": .whole(Pose(degrees: -8, scale: 1.04), anchor: .bottomLeading),
            "bubble.left.and.text.bubble.right": blink,
            "bubble.left.and.bubble.right": blink,
            "message": blink,
            "text.bubble": .pieces(Layer(part: "bubble"), Layer(part: "lines", hover: Pose(x: 0.05))),
            "paperplane.fill": .whole(Pose(x: 0.05, y: -0.05), swing: Swing(to: Pose(x: 0.3, y: -0.3, scale: 0.85), duration: 0.45)),
            "mic": .pieces(Layer(part: "stand"), Layer(part: "capsule", hover: Pose(y: -0.06), pressed: Pose(y: 0.02))),
            "speaker.wave.2": .pieces(Layer(part: "speaker"), Layer(part: "near", hover: Pose(x: 0.03)),
                                      Layer(part: "far", hover: Pose(x: 0.07), delay: 0.05)),
            "bell": .whole(.rest, swing: Swing(to: Pose(degrees: 16), cycles: 2, duration: 0.7, onHover: true), anchor: .top),
            "hand.raised": .whole(.rest, swing: Swing(to: Pose(degrees: 14), cycles: 1.5, duration: 0.6, onHover: true), anchor: .bottom),
            "questionmark.circle": .pieces(Layer(part: "ring"), Layer(part: "mark", hover: Pose(degrees: 14))),
            "person": .pieces(Layer(part: "body"), Layer(part: "head", hover: Pose(y: -0.06))),
            "person.2": .pieces(Layer(part: "front", hover: Pose(x: -0.03)), Layer(part: "back", hover: Pose(x: 0.05))),

            // The time of day
            "moon": .whole(Pose(degrees: -16)),
            "moon.zzz": .pieces(Layer(part: "moon"), Layer(part: "z", hover: Pose(x: -0.03, y: -0.06, scale: 1.1),
                                                           anchor: UnitPoint(x: 0.2, y: 0.15))),
            "sun.max": .whole(Pose(degrees: 45)),

            // Directions: each goes a little the way it points.
            "arrow.right": .whole(Pose(x: 0.14)),
            "arrow.left": .whole(Pose(x: -0.14)),
            "arrow.up": .whole(Pose(y: -0.1)),
            "arrow.down": .whole(Pose(y: 0.1)),
            "arrow.up.right": .whole(Pose(x: 0.08, y: -0.08)),
            "chevron.right": .whole(Pose(x: 0.12)),
            "chevron.left": .whole(Pose(x: -0.12)),
            "chevron.up": .whole(Pose(y: -0.14)),
            "chevron.down": .whole(Pose(y: 0.14)),
            "sidebar.left": .whole(Pose(x: -0.07), pressed: Pose(x: 0.03)),
            "sidebar.right": .whole(Pose(x: 0.07), pressed: Pose(x: -0.03)),
            "arrow.up.circle": .pieces(Layer(part: "ring"), Layer(part: "arrow", hover: Pose(y: -0.06))),
            "arrow.down.circle": .pieces(Layer(part: "ring"), Layer(part: "arrow", hover: Pose(y: 0.06))),
            "arrow.up.arrow.down": .whole(Pose(scaleX: 1, scaleY: 1.14)),
        ]
        table["arrow.up.right.square"] = table["arrow.up.forward.app"]
        table["plus.forwardslash.minus"] = table["plusminus"]
        table["chart.bar.xaxis"] = table["chart.bar"]
        table["questionmark.bubble"] = table["questionmark.circle"]
        return table
    }()

    /// An arrow on its way out of its box, further on a click.
    private static func leaving(part: String) -> Layer {
        Layer(part: part, hover: Pose(x: 0.06, y: -0.06), swing: Swing(to: Pose(x: 0.1, y: -0.1), duration: 0.35))
    }

    private static func hop(_ part: String, delay: Double) -> Layer {
        Layer(part: part, swing: Swing(to: Pose(x: 0.12), duration: 0.35, onHover: true), delay: delay)
    }

    /// The face in a chat bubble blinks.
    private static let blink = pieces(
        Layer(part: "bubble"),
        Layer(part: "eyes", swing: Swing(to: Pose(scaleX: 1, scaleY: 0), duration: 0.35, onHover: true),
              anchor: UnitPoint(x: 0.5, y: 0.5)))
}

// MARK: - What the pointer is doing

/// What the pointer is doing to the button or row an icon is in.
public struct IconPlay: Equatable, Sendable {
    public var isHovering = false
    public var isPressed = false
    /// Counts clicks, for controls that don't say when they're held down.
    public var clicks = 0
}

extension EnvironmentValues {
    /// Set by whatever holds the icon. Nil means nothing there is clicked,
    /// and icons hold still.
    @Entry public var iconPlay: IconPlay?
}

extension View {
    /// The moving icons inside answer the pointer anywhere over this view,
    /// not only over the icon. For buttons; put it on the button.
    public func playsIcons() -> some View { modifier(IconHover()) }

    /// The same, for a view that already watches the pointer itself.
    public func playsIcons(hovering: Bool, pressed: Bool = false) -> some View {
        environment(\.iconPlay, IconPlay(isHovering: hovering, isPressed: pressed))
    }
}

private struct IconHover: ViewModifier {
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .environment(\.iconPlay, IconPlay(isHovering: isHovering))
            .onHover { isHovering = $0 }
    }
}

/// The system's borderless button, with the icon in it answering the pointer
/// and the click. It wraps the real one, so it looks and acts the same.
public struct BorderlessIconButtonStyle: PrimitiveButtonStyle {
    public func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var play = IconPlay()

        var body: some View {
            Button(role: configuration.role) {
                play.clicks += 1
                configuration.trigger()
            } label: {
                configuration.label
            }
            .buttonStyle(.borderless)
            .environment(\.iconPlay, play)
            .onHover { play.isHovering = $0 }
        }
    }
}

extension PrimitiveButtonStyle where Self == BorderlessIconButtonStyle {
    /// `.borderless`, for a button whose label is a `BenchIcon`.
    public static var borderlessIcon: BorderlessIconButtonStyle { BorderlessIconButtonStyle() }
}

// MARK: - The icon

/// One of the app's icons, like `Image(benchSymbol:)`, that moves a little
/// when the button or row it's in is hovered or clicked. See `IconMotion`.
///
/// Something around it has to say what the pointer is doing: `playsIcons()`,
/// `.borderlessIcon`, or one of the app's shaped buttons. It never moves with
/// Motion set to Still, or in a disabled control. Menus only draw images, so
/// inside one use `Image(benchSymbol:)`.
public struct BenchIcon: View {
    let symbol: String
    @Environment(\.iconPlay) private var play
    @Environment(\.motionLevel) private var motionLevel

    public init(_ symbol: String) { self.symbol = symbol }

    public var body: some View {
        if let play, motionLevel != .still {
            MovingIcon(symbol: symbol, play: play)
                // A new icon in the same place starts from rest.
                .id(symbol)
        } else {
            Image(benchSymbol: symbol)
        }
    }
}

extension Label where Title == Text, Icon == BenchIcon {
    /// A label whose icon moves. Not for menus: see `BenchIcon`.
    public init<S: StringProtocol>(_ title: S, movingSymbol: String) {
        self.init { Text(title) } icon: { BenchIcon(movingSymbol) }
    }
}

struct MovingIcon: View {
    let symbol: String
    let play: IconPlay
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovers = 0
    @State private var clicks = 0

    var body: some View {
        let layers = IconMotion.motion(for: symbol).layers
        ZStack {
            ForEach(layers.indices, id: \.self) { index in
                MovingLayer(symbol: symbol, layer: layers[index], isHovering: play.isHovering && isEnabled,
                            isPressed: play.isPressed && isEnabled, hovers: hovers, clicks: clicks)
            }
        }
        // One image to VoiceOver, as it was, however many pieces draw it.
        .accessibilityRepresentation { Image(benchSymbol: symbol) }
        .onChange(of: play.isHovering) { _, over in if over, isEnabled { hovers += 1 } }
        .onChange(of: play.isPressed) { _, down in if down, isEnabled { clicks += 1 } }
        .onChange(of: play.clicks) { clicks += 1 }
    }
}

private struct MovingLayer: View {
    let symbol: String
    let layer: IconMotion.Layer
    let isHovering: Bool
    let isPressed: Bool
    let hovers: Int
    let clicks: Int

    var body: some View {
        let pose = isPressed ? (layer.pressed ?? layer.hover) : isHovering ? layer.hover : .rest
        let delay = isHovering ? layer.delay : 0
        let swing = layer.swing
        // `animation(_:body:)` keeps each clock to its own effect, so an
        // icon's color still changes on the button's timing.
        drawing
            .animation(.spring(duration: 0.32, bounce: 0.3).delay(delay)) {
                $0.modifier(PoseEffect(pose: pose, anchor: layer.anchor))
            }
            .animation(.easeOut(duration: swing?.duration ?? 0).delay(delay)) {
                $0.modifier(SwingEffect(plays: swing == nil ? 0 : Double(swing?.onHover == true ? hovers : clicks),
                                        to: swing?.to ?? .rest, cycles: swing?.cycles ?? 0, anchor: layer.anchor))
            }
            .animation(.smooth(duration: 0.55)) {
                $0.rotationEffect(.degrees(layer.turn * Double(clicks)), anchor: layer.anchor)
            }
    }

    /// A piece is the whole icon with its other layers clear, so stacked
    /// pieces line up exactly and take the room the icon always did.
    @ViewBuilder private var drawing: some View {
        if let part = layer.part, let icon = BenchSymbol.mingCute[symbol],
           let index = IconMotion.pieceNames[icon]?.firstIndex(of: part) {
            let shown = (0..<3).map { $0 == index ? Color.black : .clear }
            let piece = Image("mingcute.\(icon).pieces", bundle: .module)
            // The palette only picks the piece out. It can't take the
            // style the icon was given (a `.secondary` came out solid), so
            // the piece cuts its shape from a plain fill, which can.
            piece.hidden().overlay {
                Rectangle().mask {
                    piece.symbolRenderingMode(.palette).foregroundStyle(shown[0], shown[1], shown[2])
                }
            }
        } else {
            Image(benchSymbol: symbol)
        }
    }
}

private extension IconMotion.Pose {
    func transform(in size: CGSize, around anchor: UnitPoint) -> ProjectionTransform {
        let center = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        return ProjectionTransform(CGAffineTransform(translationX: center.x + x * size.height, y: center.y + y * size.height)
            .rotated(by: degrees * .pi / 180)
            .scaledBy(x: scaleX, y: scaleY)
            .translatedBy(x: -center.x, y: -center.y))
    }
}

private struct PoseEffect: GeometryEffect {
    var pose: IconMotion.Pose
    let anchor: UnitPoint

    typealias Pair = AnimatablePair
    var animatableData: Pair<Pair<Double, Double>, Pair<Double, Pair<Double, Double>>> {
        get { Pair(Pair(pose.x, pose.y), Pair(pose.degrees / 90, Pair(pose.scaleX, pose.scaleY))) }
        set {
            pose = IconMotion.Pose(x: newValue.first.first, y: newValue.first.second, degrees: newValue.second.first * 90,
                                   scaleX: newValue.second.second.first, scaleY: newValue.second.second.second)
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform { pose.transform(in: size, around: anchor) }
}

/// Plays a swing once each time `plays` goes up by one: the fraction between
/// two whole numbers is how far through it is, and both ends are at rest.
struct SwingEffect: GeometryEffect {
    var plays: Double
    let to: IconMotion.Pose
    let cycles: Double
    let anchor: UnitPoint

    var animatableData: Double {
        get { plays }
        set { plays = newValue }
    }

    /// How much of the swing's furthest pose shows at a moment.
    static func amount(at plays: Double, cycles: Double) -> Double {
        let progress = plays - plays.rounded(.down)
        // Out and back peaks at 1; a longer swing dies down as it goes.
        return cycles <= 0.5 ? sin(.pi * progress) : sin(2 * .pi * cycles * progress) * (1 - progress)
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        to.part(Self.amount(at: plays, cycles: cycles)).transform(in: size, around: anchor)
    }
}
