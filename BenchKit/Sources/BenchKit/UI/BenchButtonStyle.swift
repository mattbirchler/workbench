import SwiftUI

/// The app's shaped buttons: one look in five roles and four sizes, so a
/// main action is drawn the same way wherever it sits.
///
/// Each is a rounded rectangle whose corner grows with its height, shaded
/// a little from top to bottom with a lit top edge and a small shadow, so
/// it reads as raised. All of them answer the pointer the same way: a
/// touch brighter under it, dimmed and sunk a little while pressed, and
/// faded when they can't be used.
///
/// Chips, tabs, list rows and text links aren't these: they keep
/// `.pressable` and their own shapes.
public struct BenchButtonStyle: ButtonStyle {
    public enum Role: Sendable {
        /// The main action in a spot. Filled in the accent.
        case primary
        /// Anything beside it, like Cancel. A faint fill and an outline.
        case secondary
        /// No shape until the pointer is over it, like Back or Skip.
        case quiet
        /// Removes something. Tinted red.
        case destructive
        /// Allow, in the waiting amber.
        case answer
    }

    public enum Size: Sendable {
        /// 22 points tall: the sidebar and dense panels.
        case small
        /// 28: sheets, panels and the chat.
        case regular
        /// 34: tiles, empty states and onboarding.
        case large
        /// 40: the one main action on a page.
        case hero

        public var height: CGFloat {
            switch self {
            case .small: 22
            case .regular: 28
            case .large: 34
            case .hero: 40
            }
        }

        public var radius: CGFloat {
            switch self {
            case .small: 6
            case .regular: 8
            case .large: 10
            case .hero: 12
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .small: 11
            case .regular: 12
            case .large: 13
            case .hero: 14
            }
        }

        var padding: CGFloat {
            switch self {
            case .small: 9
            case .regular: 12
            case .large: 16
            case .hero: 22
            }
        }
    }

    let role: Role
    /// Nil takes the size from the view's `controlSize`.
    let size: Size?
    /// A primary button's color, when it isn't the palette's accent.
    let fill: Color?
    /// The label's color, when it isn't the role's own.
    let ink: Color?
    /// How much bigger than usual the text around it is drawn.
    let scale: CGFloat
    /// As wide as it's allowed, for a button that fills a row or a column.
    let fullWidth: Bool
    /// Where the label sits in a button wider than it.
    let alignment: Alignment
    /// The space on each side of the label, when it isn't the size's own.
    let padding: CGFloat?

    public init(_ role: Role, _ size: Size? = nil, fill: Color? = nil, ink: Color? = nil, scale: CGFloat = 1,
                fullWidth: Bool = false, alignment: Alignment = .center, padding: CGFloat? = nil) {
        self.role = role
        self.size = size
        self.fill = fill
        self.ink = ink
        self.scale = scale
        self.fullWidth = fullWidth
        self.alignment = alignment
        self.padding = padding
    }

    public func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    public static let pressedOpacity = 0.8
    public static let pressedScale = 0.97
    public static let disabledOpacity = 0.4

    /// A view, so it can know whether the pointer is over it.
    private struct Face: View {
        let style: BenchButtonStyle
        let configuration: Configuration
        @Environment(\.companionPalette) private var palette
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @Environment(\.colorScheme) private var colorScheme
        @State private var isHovering = false

        private var size: Size {
            if let size = style.size { return size }
            return switch controlSize {
            case .mini, .small: .small
            case .regular: .regular
            case .large: .large
            case .extraLarge: .hero
            @unknown default: .regular
            }
        }

        private var isFilled: Bool { style.role == .primary || style.role == .answer }

        private var ink: Color {
            if let ink = style.ink { return ink }
            return switch style.role {
            case .primary: palette.onAccent
            case .secondary: palette.ink
            case .quiet: isHovering && isEnabled ? palette.ink : palette.inkMuted
            case .destructive: StatusColors.failed.color
            case .answer: Color.black.opacity(0.85)
            }
        }

        var body: some View {
            let size = size
            let pressed = configuration.isPressed && isEnabled
            let shape = RoundedRectangle(cornerRadius: size.radius * min(style.scale, 1.15), style: .continuous)
            configuration.label
                .playsIcons(hovering: isHovering && isEnabled, pressed: pressed)
                .font(.interface(size: (size.fontSize * style.scale).rounded(.toNearestOrEven),
                              weight: isFilled ? .semibold : .medium))
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.horizontal, style.padding ?? size.padding)
                .frame(maxWidth: style.fullWidth ? .infinity : nil, minHeight: (size.height * style.scale).rounded(),
                       alignment: style.alignment)
                .background { plate(shape, size: size) }
                .contentShape(shape)
                .opacity(isEnabled ? (pressed ? BenchButtonStyle.pressedOpacity : 1) : BenchButtonStyle.disabledOpacity)
                .scaleEffect(pressed ? BenchButtonStyle.pressedScale : 1)
                // Down at once, back up a little slower, as `.pressable` does.
                .animation(pressed ? .easeOut(duration: 0.06) : .easeOut(duration: 0.18), value: pressed)
                .animation(.easeOut(duration: 0.12), value: isHovering)
                .onHover { isHovering = $0 }
        }

        /// What's drawn behind the label.
        @ViewBuilder
        private func plate(_ shape: RoundedRectangle, size: Size) -> some View {
            let hovering = isHovering && isEnabled
            switch style.role {
            case .primary, .answer:
                let color = style.role == .answer ? palette.waiting : (style.fill ?? palette.accent)
                let hero = size == .hero
                shape.fill(color.gradient)
                    .brightness(hovering ? 0.05 : 0)
                    .shadow(color: .black.opacity(0.28), radius: hero ? 2.5 : 1, y: hero ? 2 : 1)
                    .overlay { litEdge(shape, strength: style.role == .answer ? 0.4 : colorScheme == .dark ? 0.5 : 0.22) }
            case .secondary where colorScheme == .light:
                // A tinted ink fill reads as sunk in on a light page, and a
                // crisp shadow under an outline doubles the bottom edge. So
                // light mode gets a white face, brighter at the top, with
                // one even outline and a soft shadow around it.
                ZStack {
                    shape.fill(.black)
                        .shadow(color: .black.opacity(0.09), radius: 1.5, y: 1)
                        .clipShape(Outside(face: shape), style: FillStyle(eoFill: true))
                    shape.fill(LinearGradient(colors: [.white.opacity(hovering ? 1 : 0.9), .white.opacity(hovering ? 0.85 : 0.7)],
                                              startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(palette.ink.opacity(0.1), lineWidth: 0.75)
                }
            case .secondary:
                let ink = palette.ink
                ZStack {
                    // Only the part of the shadow that falls outside the
                    // button: its fill is see-through, and a whole shadow
                    // would darken it from behind.
                    shape.fill(.black)
                        .shadow(color: .black.opacity(0.16), radius: 0.75, y: 1)
                        .clipShape(Outside(face: shape), style: FillStyle(eoFill: true))
                    shape.fill(LinearGradient(colors: [ink.opacity(hovering ? 0.14 : 0.09), ink.opacity(hovering ? 0.09 : 0.04)],
                                              startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(palette.hairline)
                }
            case .quiet:
                shape.fill(palette.ink.opacity(hovering ? 0.06 : 0))
            case .destructive:
                shape.fill(StatusColors.failed.color.opacity(hovering ? 0.2 : 0.13))
            }
        }

        /// Clip the shadow to the area outside the button. Erasing its
        /// middle with destinationOut can also erase the panel underneath
        /// when AppKit flattens the view into a bitmap.
        private struct Outside: Shape {
            let face: RoundedRectangle

            func path(in rect: CGRect) -> Path {
                var path = Path(rect.insetBy(dx: -6, dy: -6))
                path.addPath(face.path(in: rect))
                return path
            }
        }

        /// A highlight along the top, fading out by the middle.
        private func litEdge(_ shape: RoundedRectangle, strength: Double) -> some View {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(strength), .white.opacity(0)],
                                              startPoint: .top, endPoint: .center), lineWidth: 1)
        }
    }
}

extension ButtonStyle where Self == BenchButtonStyle {
    /// One of the app's shaped buttons. See `BenchButtonStyle`.
    public static func bench(_ role: BenchButtonStyle.Role, _ size: BenchButtonStyle.Size? = nil, fill: Color? = nil,
                             ink: Color? = nil, scale: CGFloat = 1, fullWidth: Bool = false,
                             alignment: Alignment = .center) -> BenchButtonStyle {
        BenchButtonStyle(role, size, fill: fill, ink: ink, scale: scale, fullWidth: fullWidth, alignment: alignment)
    }
}
