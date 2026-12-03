import BenchKit
import Observation
import SwiftUI

/// What the home screen has open: the menu, and the sheets the menu and
/// the header lead to. Shared, so the drawer beside the list and the
/// header inside it open the same things.
@Observable
final class HomeUI {
    var menuShown = false
    var showsSettings = false
    var showsUsage = false
    var showsDay = false
    /// On an iPad the sidebar swaps to the list of every project in
    /// place. A phone pushes it instead.
    var showsProjects = false
    /// What was typed in the bar when its arrow was tapped, for Brain Dump
    /// to start from.
    var taskSeed = ""

    /// Closes the menu, then does what its row asked for once it's out of
    /// the way: a sheet can't come up from under a popover that's leaving.
    func afterMenu(_ action: @escaping () -> Void) {
        menuShown = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: action)
    }
}

/// The phone's list of every project, pushed from the menu.
struct ProjectsListRoute: Hashable {}

/// A round glass button's face: Back, the menu, a session's details.
struct GlassCircle: View {
    let symbol: String
    var tint: Color = PhoneTheme.ink
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(Circle())
    }
}

/// Across the top of the home list: the menu, the news in a line ("2 need
/// you"), and how much of the plan is used.
struct HomeHeader: View {
    let title: String
    let detail: String
    @Environment(HomeUI.self) private var home
    @Environment(CompanionClient.self) private var client
    @Environment(\.isSplitLayout) private var isSplit
    @Environment(\.headerTopGap) private var topGap

    var body: some View {
        @Bindable var home = home
        HStack(spacing: 12) {
            Button { home.menuShown = true } label: {
                // Two lines, the second shorter: a menu, not a list.
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().frame(width: 16, height: 2)
                    Capsule().frame(width: 10, height: 2)
                }
                .foregroundStyle(PhoneTheme.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Menu")
            // Beside a sidebar there's no room to slide the list away.
            .popover(isPresented: isSplit ? $home.menuShown : .constant(false), arrowEdge: .top) {
                // Sized by what it holds, up to a height the system can
                // shrink: a fixed one ran past a short screen's popover and
                // was cut off at both ends. The padding clears the arrow
                // and the popover's round corners.
                MenuContent()
                    .padding(.top, 14)
                    .padding(.bottom, 12)
                    .frame(idealWidth: 340, minHeight: 320, idealHeight: 580)
                    .presentationBackground(PhoneTheme.canvas)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
                if !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let usage = client.planUsage {
                UsagePill(usage: usage) { home.showsUsage = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, topGap)
        .padding(.bottom, 10)
        .background {
            // The list scrolls under the header and fades out behind it.
            LinearGradient(colors: [PhoneTheme.canvas, PhoneTheme.canvas.opacity(0)],
                           startPoint: .init(x: 0.5, y: 0.7), endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        }
        .animation(.snappy(duration: 0.25), value: title)
    }
}

/// The fullest plan limit as a ring and a number. Tap for all of them.
struct UsagePill: View {
    let usage: PlanUsage
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let limit = usage.limits.max(by: { $0.percent(at: context.date) < $1.percent(at: context.date) }) {
                Button(action: action) {
                    HStack(spacing: 7) {
                        UsageRing(limit: limit, now: context.date, size: 20, lineWidth: 3, showsPercent: false, showsPace: false)
                        Text("\(Int(limit.percent(at: context.date).rounded()))%")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(PhoneTheme.ink)
                    }
                    .padding(.leading, 11)
                    .padding(.trailing, 14)
                    .frame(height: 44)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Plan usage, \(Int(limit.percent(at: context.date).rounded())) percent of \(limit.name)")
                .accessibilityHint("Shows each limit and when it resets")
            }
        }
    }
}

/// The one bar at the foot of the list. Typing filters the list; the
/// arrow hands what you typed to Brain Dump, to start agents on it.
struct HomeBar: View {
    @Binding var query: String
    var prompt = "Search or start an agent"
    var focused: FocusState<Bool>.Binding
    /// Starts agents from what's typed. Nil where there's only searching
    /// to do: the Mac is out of reach, or it's the list of projects.
    var start: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(PhoneTheme.inkMuted)
                .accessibilityHidden(true)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(PhoneTheme.ink)
                .submitLabel(start == nil ? .search : .go)
                .focused(focused)
                .onSubmit {
                    if let start, !query.trimmingCharacters(in: .whitespaces).isEmpty { start() }
                }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .frame(width: 30, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
            if let start {
                Button(action: start) {
                    Image(systemName: "arrow.up")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(PhoneTheme.onAccent)
                        .frame(width: 40, height: 40)
                        .background(PhoneTheme.accent, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Brain Dump")
                .accessibilityHint("Starts agents on what you typed, across your projects")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(minHeight: 56)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(.snappy(duration: 0.2), value: query.isEmpty)
    }
}

/// What a session is doing, as a small mark on the corner of its icon: a
/// dot when it needs you, the turning mark while it works, a check when
/// it's done. `backdrop` is the row's own color, which rings the mark so
/// it reads as sitting on the icon.
struct SessionBadge: View {
    let activity: ActivityKind
    var backdrop: Color = PhoneTheme.canvas

    var body: some View {
        // The row says what it's doing in words.
        mark.accessibilityHidden(true)
    }

    @ViewBuilder
    private var mark: some View {
        switch activity {
        case .waiting, .attention:
            Circle()
                .fill(PhoneTheme.color(for: activity) ?? PhoneTheme.waiting)
                .frame(width: 11, height: 11)
                .padding(3)
                .background(backdrop, in: Circle())
        case .working, .remoteWorking:
            ActivityMark(activity: activity, size: 12)
                .frame(width: 20, height: 20)
                .background(backdrop, in: Circle())
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PhoneTheme.palette.done)
                .frame(width: 20, height: 20)
                .background(backdrop, in: Circle())
        case .idle:
            EmptyView()
        }
    }
}

/// A section's name in the list: quiet words, with a count beside the
/// one that's asking for you.
struct ListLabel: View {
    let title: String
    var count: Int?
    var tint: Color?
    /// Quiet words on the right, like "Last day".
    var hint: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(PhoneTheme.inkMuted)
            if let count {
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint.map { _ in PhoneTheme.ink } ?? PhoneTheme.inkMuted)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 20, minHeight: 20)
                    .background((tint ?? PhoneTheme.inkMuted).opacity(tint == nil ? 0.14 : 0.24), in: Capsule())
            }
            Spacer(minLength: 6)
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
