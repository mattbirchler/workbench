import BenchKit
import SwiftUI

/// The small marks Linear draws beside a ticket, drawn the way Linear
/// draws them so a list of tickets here reads like the one there: the
/// status circle, the priority bars and the label pills.

extension Color {
    /// A color from Linear's hex ("#f2c94c"), or nil if it isn't one.
    init?(linearHex: String?) {
        guard var text = linearHex?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

enum LinearColors {
    /// Linear's violet, for its tab's icon.
    static let brand = Color(light: Color(.sRGB, red: 0.35, green: 0.36, blue: 0.80), dark: Color(.sRGB, red: 0.51, green: 0.53, blue: 0.94))

    /// How bright a hex color is, 0 to 1.
    private static func luminance(_ hex: String?) -> Double? {
        guard var text = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255, g = Double((value >> 8) & 0xFF) / 255, b = Double(value & 0xFF) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// A status's color: Linear's own, unless it would vanish against the
    /// background (Linear's "Todo" is nearly white), and a stand-in by
    /// kind when Linear gave none.
    static func state(hex: String?, type: String, dark: Bool) -> Color {
        if let color = Color(linearHex: hex), let light = luminance(hex), dark ? light > 0.22 : light < 0.72 {
            return color
        }
        switch type {
        case "started": return Color(light: Color(.sRGB, red: 0.80, green: 0.58, blue: 0.05), dark: Color(.sRGB, red: 0.95, green: 0.79, blue: 0.30))
        case "completed": return Color(.sRGB, red: 0.37, green: 0.42, blue: 0.82)
        default: return Color(light: Color(white: 0.52), dark: Color(white: 0.62))
        }
    }
}

/// A ticket's status as Linear's circle: dashed for the backlog, empty for
/// what's next, part filled for work under way, ticked when done.
struct LinearStatusIcon: View {
    @Environment(\.colorScheme) private var scheme
    let state: String
    let type: String
    var hex: String?
    var size: CGFloat = 14

    var body: some View {
        let color = LinearColors.state(hex: hex, type: type, dark: scheme == .dark)
        let line = max(1.5, size / 8.5)
        ZStack {
            switch type {
            case "backlog", "triage":
                Circle().inset(by: line / 2)
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round, dash: [size * 0.1, size * 0.2]))
            case "started":
                Circle().inset(by: line / 2).stroke(color, lineWidth: line)
                LinearStatusPie(fraction: fraction).fill(color).padding(line * 2)
            case "completed", "canceled", "duplicate":
                Circle().fill(color)
                Image(benchSymbol: type == "completed" ? "checkmark" : "xmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
            default:
                Circle().inset(by: line / 2).stroke(color, lineWidth: line)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(state)
    }

    /// How far along work under way is. Linear fills more of the circle
    /// for each later status; a review is nearly there.
    private var fraction: Double {
        state.localizedCaseInsensitiveContains("review") ? 0.75 : 0.5
    }
}

/// A slice of a circle from twelve o'clock, for a status under way.
private nonisolated struct LinearStatusPie: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: min(rect.width, rect.height) / 2, startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// A ticket's priority as Linear draws it: an orange box for urgent, one
/// to three bars for low to high, and three dashes for none.
struct LinearPriorityIcon: View {
    /// 0 for none, then 1 (urgent) to 4 (low).
    let priority: Int
    var size: CGFloat = 14

    var body: some View {
        Group {
            switch priority {
            case 1:
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color(.sRGB, red: 0.96, green: 0.45, blue: 0.16))
                    .overlay {
                        Image(benchSymbol: "exclamationmark")
                            .font(.system(size: size * 0.62, weight: .heavy))
                            .foregroundStyle(.white)
                    }
            case 2, 3, 4:
                let filled = 5 - priority
                HStack(alignment: .bottom, spacing: size * 0.11) {
                    ForEach(1...3, id: \.self) { bar in
                        RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
                            .fill(Color.primary.opacity(bar <= filled ? 0.62 : 0.2))
                            .frame(width: size * 0.2, height: size * (0.3 + 0.2 * CGFloat(bar - 1)))
                    }
                }
                .frame(width: size, height: size * 0.78, alignment: .bottom)
            default:
                HStack(spacing: size * 0.11) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
                            .fill(Color.primary.opacity(0.32))
                            .frame(width: size * 0.2, height: size * 0.11)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch priority {
        case 1: "Urgent priority"
        case 2: "High priority"
        case 3: "Medium priority"
        case 4: "Low priority"
        default: "No priority"
        }
    }
}

/// A label, or the Linear project, as a pill with an outline: a dot in the
/// label's color, or a symbol, then the name.
struct LinearPill: View {
    let text: String
    /// The dot's color. Nil for a pill with a symbol or nothing.
    var dot: Color?
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let dot {
                Circle().fill(dot).frame(width: 7, height: 7)
            } else if let symbol {
                Image(benchSymbol: symbol)
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            Text(text)
                .font(.ui(size: Theme.TypeScale.meta, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(Capsule(style: .circular).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
        .fixedSize()
    }
}

extension LinearIssue {
    /// A label's color, gray when Linear gave none.
    func labelColor(_ label: String) -> Color {
        Color(linearHex: labelColors?[label]) ?? Color(white: 0.6)
    }
}
