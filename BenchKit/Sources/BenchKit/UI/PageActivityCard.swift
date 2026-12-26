import SwiftUI

/// Above the message box in an agent's conversation: the agent is using a
/// browser tab on the Mac (with Stop), or wants to (with the answers). The
/// tab's own bar and card on the Mac say the same things.
public struct PageActivityCard: View {
    @Environment(\.companionPalette) private var palette
    @Environment(\.dockCardStyle) private var style
    public let activity: PageActivity
    /// How much bigger than usual the text around it is drawn.
    private let scale: CGFloat
    private let answer: (PageAnswer) -> Void
    /// Nil where the agent can't be stopped from here.
    private let stop: (() -> Void)?

    public init(activity: PageActivity, scale: CGFloat = 1, answer: @escaping (PageAnswer) -> Void, stop: (() -> Void)?) {
        self.activity = activity
        self.scale = scale
        self.answer = answer
        self.stop = stop
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.radius ?? 20, style: .continuous)
        let tint = activity.asks ? palette.waiting : palette.working
        Group {
            if activity.asks { question } else { using }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(tint.opacity(0.1), in: shape)
        .background(palette.surface, in: shape)
        .overlay(shape.strokeBorder(tint.opacity(0.5), lineWidth: style.borderWidth ?? 1))
        .accessibilityElement(children: .contain)
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(benchSymbol: "globe")
                    .foregroundStyle(palette.waiting)
                VStack(alignment: .leading, spacing: 3) {
                    Text(activity.title)
                        .font(style.title)
                        .foregroundStyle(palette.ink)
                    Text(activity.site)
                        .font(style.caption.monospaced())
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(activity.explanation)
                        .font(style.caption)
                        .foregroundStyle(palette.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            // One row where they fit, else stacked with the main one first.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    deny
                    Spacer(minLength: 8)
                    always
                    once
                }
                VStack(spacing: 8) {
                    once
                    always
                    deny
                }
                .buttonStyle(.bench(.secondary, .regular, scale: scale, fullWidth: true))
            }
        }
    }

    private var once: some View {
        Button("Allow Once") { answer(.once) }
            .buttonStyle(.bench(.answer, .regular, scale: scale))
    }

    @ViewBuilder private var always: some View {
        if activity.offersAlways {
            Button("Always for \(activity.projectName)") { answer(.always) }
                .buttonStyle(.bench(.secondary, .regular, scale: scale))
                .lineLimit(1)
        }
    }

    private var deny: some View {
        Button("Deny") { answer(.deny) }
            .buttonStyle(.bench(.secondary, .regular, scale: scale))
    }

    private var using: some View {
        HStack(spacing: 10) {
            Image(benchSymbol: "globe")
                .foregroundStyle(palette.working)
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(style.title)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text([activity.step, activity.site.isEmpty ? nil : activity.site].compactMap(\.self).joined(separator: " · "))
                    .font(style.caption)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if let stop {
                Button("Stop", action: stop)
                    .buttonStyle(.bench(.secondary, .regular, scale: scale))
                    .accessibilityLabel("Stop \(activity.agent)")
            }
        }
    }
}
