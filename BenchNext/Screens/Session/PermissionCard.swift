import BenchKit
import SwiftUI

/// The agent is asking to run a tool: the Mac's permission dock, stacked
/// for a phone. Return allows it once and Escape denies, the same keys as
/// in the terminal. The answer is bound to this request: if it changes
/// before the answer arrives, the Mac does nothing.
struct PermissionCard: View {
    let session: CompanionSession
    let mac: MacState
    let request: String
    /// Puts the message box back, to say something else instead.
    let replyInstead: () -> Void
    @Environment(\.companionPalette) private var palette
    /// How tall the command is when laid out at the card's width.
    @State private var commandHeight: CGFloat = 0

    /// About seven lines of a command before it scrolls.
    private static let commandLimit: CGFloat = 132

    /// The whole command when the Mac has it. Otherwise "git push" out of
    /// "Running git push", so the command reads as one.
    private var command: String? {
        if let whole = session.command, !whole.isEmpty { return whole }
        guard let action = session.action else { return nil }
        return action.hasPrefix("Running ") ? String(action.dropFirst("Running ".count)) : action
    }

    private var title: String {
        session.action?.hasPrefix("Running ") == true
            ? "\(session.agentTitle) wants to run a command"
            : (session.question ?? "\(session.agentTitle) needs your permission")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SessionScreen.dockRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "checkmark.shield")
                    .font(.body)
                    .foregroundStyle(palette.waiting)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let since = session.since {
                    ActiveTimer(since: since, activity: .waiting).font(.footnote)
                }
            }
            if let command {
                // All of it, before you allow it: a long command scrolls
                // rather than hiding its later lines. Sized from the text's
                // own height, since a frame with only a most-height takes
                // all it's offered.
                ScrollView {
                    Text(command)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { commandHeight = $0 }
                }
                .scrollDisabled(commandHeight <= Self.commandLimit)
                .frame(height: min(max(commandHeight, 16), Self.commandLimit))
                .accessibilityLabel("Command: \(command)")
            }
            // Allow first, then Deny: the same order as the Mac.
            HStack(spacing: 10) {
                Button("Allow") { answer(true) }
                    .buttonStyle(.bench(.answer, .hero, scale: DK.buttonScale, fullWidth: true))
                    .keyboardShortcut(.return, modifiers: [])
                    .accessibilityHint("Answers yes, once")
                Button("Deny") { answer(false) }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityHint("\(session.agentTitle) stops and waits for you to say what to do instead")
            }
            if session.canReply {
                Button("Reply instead", action: replyInstead)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .padding(.vertical, -6)
                    .accessibilityHint("Shows the message box")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(palette.waiting.opacity(0.1), in: shape)
        .background(palette.surface, in: shape)
        .overlay(shape.strokeBorder(palette.waiting.opacity(0.5)))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func answer(_ allow: Bool) {
        mac.perform(.answer(sessionID: session.id, requestID: request, allow: allow), chat: session.id)
        Haptics.tap()
    }
}
