import BenchKit
import SwiftUI

/// One line of `/status`: what it is, and its value.
struct ChatStatusRow: Identifiable, Equatable {
    var label: String
    var value: String
    var id: String { label }
}

extension ChatStatusRow {
    /// What a session says about itself, on this Mac or another.
    static func about(_ session: CompanionSession) -> [ChatStatusRow] {
        var rows: [ChatStatusRow] = []
        if let model = session.model {
            rows.append(ChatStatusRow(label: "Model", value: model + (session.effortLevel.map { ", \($0.name.lowercased()) effort" } ?? "")))
        }
        if let mode = session.permissionMode.flatMap(PermissionMode.init(rawValue:)) {
            rows.append(ChatStatusRow(label: "Permissions", value: mode.name))
        }
        if let tokens = session.contextTokens, let window = session.contextWindow, window > 0 {
            rows.append(ChatStatusRow(label: "Context", value: "\(ContextUsage.short(tokens)) of \(ContextUsage.short(window)) tokens (\(tokens * 100 / window)%)"))
        }
        return rows
    }

    /// A line for each plan limit: how much is used and when it resets.
    static func about(_ usage: PlanUsage, at now: Date) -> [ChatStatusRow] {
        usage.limits.map { limit in
            let used = limit.isSpend ? limit.summary(at: now) : "\(Int(limit.percent(at: now).rounded()))% used"
            return ChatStatusRow(label: limit.name, value: used + (limit.timeLeft(at: now).map { ", resets in \($0)" } ?? ""))
        }
    }
}

/// The installed Claude Code's version, asked for once and kept.
@MainActor @Observable
final class ClaudeCodeVersion {
    static let shared = ClaudeCodeVersion()
    private(set) var version: String?
    @ObservationIgnored private var asked = false

    /// The version if it's known, and a look for it if it hasn't been asked for.
    func current() -> String? {
        if !asked {
            asked = true
            Task {
                version = await Task.detached(priority: .utility) { Self.read() }.value
            }
        }
        return version
    }

    /// "2.1.325" out of "2.1.325 (Claude Code)".
    nonisolated private static func read() -> String? {
        Tools.resolveIfNeeded()
        guard let claude = Tools.path("claude") else { return nil }
        return Tools.run(claude, ["--version"], environment: Tools.environment)?
            .split(whereSeparator: \.isWhitespace).first.map(String.init)
    }
}

/// What `/status` shows (and `/usage`, for a session on another Mac), above the message box: the session's model,
/// account and setup. Claude Code shows this in a dialog in its terminal;
/// Workbench already knows all of it. It isn't part of the conversation,
/// and closing it lets it go.
struct ChatStatusCard: View {
    @Environment(\.companionPalette) private var palette
    @Environment(\.dockCardStyle) private var style
    var title = "Status"
    var symbol = "info.circle"
    let rows: [ChatStatusRow]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(benchSymbol: symbol)
                    .foregroundStyle(palette.accent)
                Text(title)
                    .font(style.title)
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(benchSymbol: "xmark")
                        .font(style.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .foregroundStyle(palette.inkMuted)
                .keyboardShortcut(.cancelAction)
                .help("Close")
                .accessibilityLabel("Close \(title.lowercased())")
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(palette.inkMuted)
                            .gridColumnAlignment(.leading)
                        Text(row.value)
                            .foregroundStyle(palette.ink)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .font(style.body)
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: style.radius ?? 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: style.radius ?? 20, style: .continuous)
            .strokeBorder(palette.accent.opacity(0.45), lineWidth: style.borderWidth ?? 1.5))
        .accessibilityElement(children: .contain)
    }
}
