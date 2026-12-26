import BenchKit
import SwiftUI
import WidgetKit

// Live Activities reached the Mac in the macOS 27.3 SDK (Xcode 27.3, Swift
// 6.4.4). An older Xcode still has to build this target, since the app
// embeds it, so there it builds an extension with nothing in it.
#if compiler(>=6.4.4)
import ActivityKit

@main
struct BenchMacWidgets: WidgetBundle {
    var body: some Widget {
        if #available(macOS 27.3, *) {
            MacDashboardActivityWidget()
        }
    }
}

/// Every session on this Mac as a Live Activity: counts in the menu bar
/// (or the Dynamic Island on a MacBook that has one), and the roster when
/// it's opened. The marks and colors are the phone dashboard's
/// (DashboardViews); the layout is the Mac's own.
@available(macOS 27.3, *)
struct MacDashboardActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DashboardAttributes.self) { context in
            MacRoster(context: context)
        } dynamicIsland: { context in
            let state = context.state
            let look = DashboardLook.island(context.attributes)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    MacIslandSummary(state: state, isStale: context.isStale)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .environment(\.dashboardLook, look)
                }
            } compactLeading: {
                Group {
                    if state.waiting > 0 {
                        DashboardCount(activity: "waiting", count: state.waiting)
                    } else if state.working > 0 {
                        DashboardCount(activity: "working", count: state.working)
                    } else {
                        DashboardCount(activity: "done", count: state.done)
                    }
                }
                .environment(\.dashboardLook, look)
            } compactTrailing: {
                Group {
                    if state.waiting > 0, state.working > 0 {
                        DashboardCount(activity: "working", count: state.working)
                    }
                }
                .environment(\.dashboardLook, look)
            } minimal: {
                DashboardGlyph(activity: state.waiting > 0 ? "waiting" : state.working > 0 ? "working" : "done", size: 14)
                    .environment(\.dashboardLook, look)
            }
        }
    }
}

extension DashboardLook {
    /// On the Mac the roster sits on the system's own panel, light or
    /// dark, so the text follows it and only the state colors are ours.
    static func mac(scheme: ColorScheme) -> DashboardLook {
        var look = DashboardLook.standard
        look.background = .clear
        look.ink = .primary
        if scheme == .light {
            // The amber and green are too pale for words on a light panel.
            look.waitingInk = Color(red: 0.6, green: 0.4, blue: 0.0)
        }
        return look
    }
}

/// The roster, opened from the menu bar: what needs you as a card of its
/// own, then a row per session.
@available(macOS 27.3, *)
private struct MacRoster: View {
    let context: ActivityViewContext<DashboardAttributes>
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        MacRosterRows(state: context.state, isStale: context.isStale)
            .foregroundStyle(.primary)
            // The system sizes the roster to what's in it, which can leave
            // it narrow, and changing width as the rows change. Ask for
            // all the room the menu bar gives it (408 points).
            .frame(idealWidth: MacRosterMetrics.width, maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .environment(\.dashboardLook, .mac(scheme: scheme))
    }
}

/// The Mac's text styles are small ones (a footnote is 10 points), fine in
/// a window and too small up here. The roster sets its own sizes.
private enum MacRosterMetrics {
    static let name = Font.system(size: 13.5, weight: .semibold)
    static let question = Font.system(size: 14, weight: .medium)
    static let detail = Font.system(size: 12.5)
    static let small = Font.system(size: 12)
    static let icon: CGFloat = 28
    static let badge: CGFloat = 15
    /// Where a row's words start: past the icon and the gap after it.
    static let textInset: CGFloat = icon + 10
    /// The roster's width, less its padding.
    static let width: CGFloat = 408 - 28
}

/// Every session: the ones that need you first, as cards, then the rest.
private struct MacRosterRows: View {
    @Environment(\.dashboardLook) private var look
    let state: DashboardAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(state.rows.filter(\.needsYou)) { row in
                MacWaitingCard(row: row)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(state.rows.filter { !$0.needsYou }) { row in
                    MacRosterRow(row: row)
                }
                if state.rows.isEmpty {
                    DashboardNothing().font(MacRosterMetrics.detail)
                }
                if let footer {
                    Text(footer)
                        .font(MacRosterMetrics.small)
                        .foregroundStyle(look.muted)
                        .padding(.leading, state.rows.isEmpty ? 0 : MacRosterMetrics.textInset)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var footer: String? {
        if isStale { return "Workbench hasn't updated this in a while" }
        guard state.more > 0 else { return nil }
        return state.more == 1 ? "1 more session in Workbench" : "\(state.more) more sessions in Workbench"
    }
}

/// A session that needs you: its question in full, on a tinted card.
private struct MacWaitingCard: View {
    @Environment(\.dashboardLook) private var look
    let row: DashboardRow

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                MacProjectIcon(row: row, size: MacRosterMetrics.icon)
                HStack(spacing: 5) {
                    Text(row.project).font(MacRosterMetrics.name)
                    Text("needs you").font(MacRosterMetrics.detail).foregroundStyle(look.waitingInk)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                MacTimer(since: row.since)
            }
            Text(row.text)
                .font(MacRosterMetrics.question)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, MacRosterMetrics.textInset)
        }
        .padding(10)
        .background(look.waiting.opacity(0.13), in: shape)
        .overlay(shape.strokeBorder(look.waiting.opacity(0.35), lineWidth: 1))
    }
}

/// A session that's working or done: name and time, then what it's doing,
/// then how far through its checklist it is.
private struct MacRosterRow: View {
    @Environment(\.dashboardLook) private var look
    let row: DashboardRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MacProjectIcon(row: row, size: MacRosterMetrics.icon)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.project)
                        .font(MacRosterMetrics.name)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    trailing
                }
                Text(row.text)
                    .font(MacRosterMetrics.detail)
                    .foregroundStyle(look.muted)
                    .lineLimit(1)
                if let done = row.stepsDone, let total = row.stepsTotal, total > 0 {
                    MacProgress(done: done, total: total, tint: look.color(for: row.activity))
                        .padding(.top, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if row.kind == .done {
            Group {
                switch row.checks {
                case "passing": Label("Checks pass", benchSymbol: "checkmark.seal.fill").foregroundStyle(look.color(for: "done"))
                case "failing": Label("Checks fail", benchSymbol: "xmark.seal.fill").foregroundStyle(.red)
                case "pending": Text("Checks running").foregroundStyle(look.muted)
                default: Text("Done").foregroundStyle(look.muted)
                }
            }
            .font(MacRosterMetrics.small.weight(.medium))
            .labelStyle(.titleAndIcon)
        } else {
            MacTimer(since: row.since)
        }
    }
}

/// How long it's been at it, counting up.
private struct MacTimer: View {
    @Environment(\.dashboardLook) private var look
    let since: Date?

    var body: some View {
        if let since {
            Text(timerInterval: since...Date.distantFuture, countsDown: false)
                .font(MacRosterMetrics.small.monospacedDigit())
                .foregroundStyle(look.muted)
                .multilineTextAlignment(.trailing)
                // Room for an hour and more: "1:02:33".
                .frame(width: 52, alignment: .trailing)
        }
    }
}

/// A checklist as a thin bar and which step it's on.
private struct MacProgress: View {
    @Environment(\.dashboardLook) private var look
    let done: Int
    let total: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(look.ink.opacity(0.1))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint)
                        .scaleEffect(x: min(1, Double(done) / Double(total)), y: 1, anchor: .leading)
                }
                .frame(height: 4)
            Text(done >= total ? "\(total) of \(total) done" : "Step \(done + 1) of \(total)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(look.muted)
                .fixedSize()
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) steps done")
    }
}

/// The expanded Dynamic Island on a MacBook that has one: whatever needs
/// you, or else what's working, then the counts.
private struct MacIslandSummary: View {
    @Environment(\.dashboardLook) private var look
    let state: DashboardAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let row = state.rows.first {
                HStack(spacing: 10) {
                    MacProjectIcon(row: row, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.needsYou ? "\(row.project) needs you" : row.project)
                            .font(.system(size: 14, weight: .semibold))
                        Text(row.text)
                            .font(.system(size: 13))
                            .foregroundStyle(look.muted)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
            } else {
                DashboardNothing().font(MacRosterMetrics.detail)
            }
            HStack(spacing: 14) {
                count("working", state.working, "working")
                count("waiting", state.waiting, state.waiting == 1 ? "needs you" : "need you")
                count("done", state.done, "done")
                Spacer(minLength: 0)
                if isStale {
                    Text("Not updating").font(MacRosterMetrics.small).foregroundStyle(look.muted)
                }
            }
        }
        .foregroundStyle(look.ink)
    }

    @ViewBuilder
    private func count(_ activity: String, _ count: Int, _ words: String) -> some View {
        if count > 0 {
            HStack(spacing: 5) {
                DashboardGlyph(activity: activity, size: 13)
                Text("\(count) \(words)").font(MacRosterMetrics.small)
            }
        }
    }
}

/// The project's icon, from the file the app left for it (DashboardIcons),
/// or a lettered tile when there's none to read, with a badge for how the
/// session stands.
private struct MacProjectIcon: View {
    @Environment(\.dashboardLook) private var look
    let row: DashboardRow
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                let hue = IconTint.tileHue(for: row.project)
                LinearGradient(colors: [Color(hue: hue, saturation: 0.5, brightness: 0.85),
                                        Color(hue: (hue + 0.04).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.6)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay {
                        Text(row.project.prefix(1).uppercased())
                            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .overlay(alignment: .bottomTrailing) {
            MacStatusBadge(activity: row.activity, size: MacRosterMetrics.badge)
                .offset(x: 4, y: 4)
        }
        .padding(.trailing, 2)
        .accessibilityHidden(true)
    }

    private var image: NSImage? {
        guard let name = row.icon, let folder = DashboardIcons.folder else { return nil }
        return NSImage(contentsOf: folder.appendingPathComponent(name))
    }
}

/// How a session stands, as a small solid dot: Claude's mark for working,
/// a raised hand for waiting, a check for done.
private struct MacStatusBadge: View {
    @Environment(\.dashboardLook) private var look
    let activity: String
    let size: CGFloat

    var body: some View {
        let color = look.color(for: activity)
        Group {
            switch activity {
            case "waiting", "attention":
                Image(benchSymbol: "hand.raised.fill").font(.system(size: size * 0.55, weight: .bold))
            case "done":
                Image(benchSymbol: "checkmark").font(.system(size: size * 0.55, weight: .heavy))
            default:
                Text("✻\u{FE0E}").font(.system(size: size * 0.78, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(color, in: Circle())
        .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
    }
}

#else

@main
struct BenchMacWidgets: WidgetBundle {
    var body: some Widget {
        NoWidget()
    }
}

struct NoWidget: Widget {
    var body: some WidgetConfiguration {
        EmptyWidgetConfiguration()
    }
}

#endif
