import SwiftUI

/// What floats over the Mac app's content sits on a plate: the message box
/// and its cards, the command bar, the sidebar's meters, the small round
/// buttons over the conversation.
///
/// A plate is solid. It's the color under it a step toward the text
/// color, with a hairline, a faint lit top edge and a soft shadow: the
/// same recipe as `BenchButtonStyle`, so a button and the surface it sits
/// on look like they belong together. Nothing shows through it.
public struct Plate<S: InsettableShape>: ViewModifier {
    public enum Level: Sendable {
        /// A panel: the message box, a card, the command bar.
        case panel
        /// A small mark over the content: a round button, a pill.
        case mark
        /// A whole window of its own, like an alert. What puts it up casts
        /// the shadow, so the plate draws none.
        case window
        /// One of many in a scrolling list, as on the iPhone: the same
        /// plate under a lighter shadow, so a screen of them stays calm.
        case card
    }

    let shape: S
    /// The color of what the plate floats over. Opaque.
    let base: Color
    /// The text color, which the plate steps toward.
    let ink: Color
    let hairline: Color
    let level: Level
    @Environment(\.colorScheme) private var colorScheme

    public func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content.background {
            ZStack {
                shape.fill(base)
                    .shadow(color: .black.opacity(shadow(dark)), radius: level == .mark ? 6 : level == .card ? 8 : 14,
                            y: level == .mark ? 2 : level == .card ? 3 : 6)
                // A mark is shaded top to bottom like a button. A panel is
                // flat, so the text on it sits on one color.
                switch level {
                case .panel, .window, .card:
                    shape.fill(ink.opacity(dark ? 0.055 : 0.03))
                case .mark:
                    shape.fill(LinearGradient(colors: [ink.opacity(dark ? 0.14 : 0.05), ink.opacity(dark ? 0.09 : 0.02)],
                                              startPoint: .top, endPoint: .bottom))
                }
                shape.strokeBorder(hairline)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.07 : 0.6), .white.opacity(0)],
                                                  startPoint: .top, endPoint: .center), lineWidth: 1)
            }
        }
    }

    private func shadow(_ dark: Bool) -> Double {
        switch level {
        case .panel: dark ? 0.36 : 0.13
        case .mark: dark ? 0.3 : 0.12
        case .window: 0
        case .card: dark ? 0.2 : 0.07
        }
    }
}

extension View {
    /// Sits this view on a plate in the palette's colors. See `Plate`.
    public func plate<S: InsettableShape>(_ palette: CompanionPalette, in shape: S, level: Plate<S>.Level = .panel) -> some View {
        modifier(Plate(shape: shape, base: palette.canvas, ink: palette.ink, hairline: palette.hairline, level: level))
    }

    /// Sits this view on a plate over `base`, for places that don't draw
    /// from a palette, like the sidebar.
    public func plate<S: InsettableShape>(over base: Color, ink: Color = .primary, hairline: Color = Color.primary.opacity(0.1),
                                          in shape: S, level: Plate<S>.Level = .panel) -> some View {
        modifier(Plate(shape: shape, base: base, ink: ink, hairline: hairline, level: level))
    }
}
