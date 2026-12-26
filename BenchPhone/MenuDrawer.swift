import BenchKit
import SwiftUI

/// Slides the screen aside to show the menu under it, the way the home
/// list's menu button asks. A swipe in from the left edge pulls it open
/// under the finger (on the home list only, so it never fights the back
/// swipe), and a tap or a swipe left on the screen puts it away.
struct MenuDrawerHost<Content: View>: View {
    @Binding var isShown: Bool
    /// Whether the edge swipe opens the menu: false on pushed screens.
    var canSwipeOpen = true
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the finger has moved the screen while dragging, nil otherwise.
    @State private var drag: CGFloat?

    /// How far the screen moves over, and so how wide the menu is.
    private let reveal: CGFloat = 316

    /// 0 closed, 1 open, in between while a finger drags it.
    private var progress: CGFloat {
        let base: CGFloat = isShown ? 1 : 0
        guard let drag else { return base }
        return min(1, max(0, base + drag / reveal))
    }

    var body: some View {
        let progress = progress
        ZStack(alignment: .leading) {
            // A step below the canvas, so the screen reads as lifted off it.
            PhoneTheme.canvas
                .overlay(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.06))
                .ignoresSafeArea()
            if isShown || progress > 0 {
                MenuContent()
                    .frame(width: reveal - 6)
                    .opacity(progress)
                    .offset(x: -24 * (1 - progress))
            }
            content
                .overlay {
                    if isShown {
                        // Anywhere on the screen puts the menu away.
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture { isShown = false }
                            .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                                .onChanged { drag = min(0, $0.translation.width) }
                                .onEnded { settle(translation: $0.translation.width, predicted: $0.predictedEndTranslation.width) })
                            .accessibilityLabel("Close Menu")
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .gesture(EdgeSwipe(isEnabled: canSwipeOpen && !isShown) { phase, translation, velocity in
                    switch phase {
                    case .changed: drag = max(0, translation)
                    case .ended: settle(translation: translation, predicted: translation + velocity * 0.25)
                    case .cancelled: settle(translation: 0, predicted: 0)
                    }
                })
                .background(PhoneTheme.canvas.ignoresSafeArea())
                .mask {
                    RoundedRectangle(cornerRadius: 36 * progress, style: .continuous).ignoresSafeArea()
                }
                .shadow(color: .black.opacity(0.25 * progress), radius: 24, y: 8)
                .opacity(1 - 0.3 * progress)
                .scaleEffect(1 - 0.08 * progress, anchor: .leading)
                .offset(x: reveal * progress)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.34, extraBounce: 0.04), value: isShown)
        .animation(drag == nil ? (reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.34, extraBounce: 0.04)) : .interactiveSpring, value: drag)
        .sensoryFeedback(.impact(weight: .light), trigger: isShown)
    }

    /// Where the menu ends up when the finger lifts: past halfway, or
    /// flicked that way, and it goes the rest of the way.
    private func settle(translation: CGFloat, predicted: CGFloat) {
        let base: CGFloat = isShown ? 1 : 0
        let landing = base + predicted / reveal
        let open = landing > 0.5
        drag = nil
        if open != isShown { isShown = open }
    }
}

/// A pan that starts at the screen's left edge, from UIKit so taps and
/// scrolling near the edge carry on as before.
private struct EdgeSwipe: UIGestureRecognizerRepresentable {
    enum Phase { case changed, ended, cancelled }
    var isEnabled: Bool
    var action: (Phase, CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = .left
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        let view = recognizer.view?.window
        let translation = recognizer.translation(in: view).x
        let velocity = recognizer.velocity(in: view).x
        switch recognizer.state {
        case .began, .changed: action(.changed, translation, velocity)
        case .ended: action(.ended, translation, velocity)
        case .cancelled, .failed: action(.cancelled, translation, velocity)
        default: break
        }
    }
}

/// The menu: which Mac this is, then the places that aren't a session.
/// Shown in the drawer on a phone and in a popover on an iPad.
struct MenuContent: View {
    @Environment(CompanionClient.self) private var client
    @Environment(PairingStore.self) private var pairing
    @Environment(Navigator.self) private var navigator
    @Environment(ActivityManager.self) private var activities
    @Environment(HomeUI.self) private var home
    @Environment(\.isSplitLayout) private var isSplit
    @State private var reachability = MacReachability()

    /// How many automations are running now, when any are.
    private var automationsValue: String? {
        let running = (client.automations?.runs ?? []).filter { $0.state == .running }.count
        return running > 0 ? "\(running) running" : nil
    }

    private var otherMacs: [PairingInfo] {
        pairing.macs.filter { $0.host != pairing.info?.host }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            macHeader
                .padding(.bottom, 22)
            ScrollView {
                VStack(spacing: 0) {
                    MenuRow(symbol: "tray", title: "Sessions", value: sessionsValue.text, valueTint: sessionsValue.tint) {
                        home.showsProjects = false
                        home.menuShown = false
                    }
                    MenuRow(symbol: "folder", title: "Projects", value: projectCount) {
                        home.menuShown = false
                        if isSplit {
                            home.showsProjects = true
                        } else {
                            navigator.path.append(ProjectsListRoute())
                        }
                    }
                    if client.canShowDay {
                        MenuRow(symbol: "square.grid.2x2", title: "Overview") {
                            home.afterMenu { navigator.openOverview(isSplit: isSplit) }
                        }
                    }
                    if client.canAutomate, !client.isShowingSaved {
                        MenuRow(symbol: "clock", title: "Automations", value: automationsValue) {
                            home.afterMenu { navigator.showsAutomations = true }
                        }
                    }
                    if client.canSendTasks, !client.isShowingSaved {
                        MenuRow(symbol: "brain", title: "Brain Dump") {
                            home.afterMenu { navigator.showsSendTasks = true }
                        }
                    }
                    if client.canPickUpTickets, !client.isShowingSaved {
                        MenuRow(symbol: "ticket", title: "Pick Up Tickets") {
                            home.afterMenu { navigator.showsPickUpTickets = true }
                        }
                    }
                    if activities.isAvailable {
                        MenuRow(symbol: "platter.filled.bottom.iphone", title: "Live Activity",
                                value: activities.isShowing ? "Showing" : "Off",
                                valueTint: activities.isShowing ? PhoneTheme.accent : nil) {
                            if activities.isShowing { activities.hideDashboard() } else { activities.showDashboard() }
                        }
                        .accessibilityHint(activities.isShowing ? "Removes the Live Activity from the Lock Screen" : "Shows your agents in a Live Activity on the Lock Screen")
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            Spacer(minLength: 12)
            if let usage = client.planUsage {
                UsageLine(usage: usage) { home.afterMenu { home.showsUsage = true } }
                    .padding(.bottom, otherMacs.isEmpty ? 0 : 16)
            }
            ForEach(otherMacs, id: \.host) { mac in
                Button {
                    home.menuShown = false
                    pairing.select(host: mac.host)
                } label: {
                    HStack(spacing: 12) {
                        Image(benchSymbol: "laptopcomputer")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(PhoneTheme.inkMuted)
                            .frame(width: 40, height: 40)
                            .background(PhoneTheme.surface, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pairing.name(for: mac.host))
                                .font(.system(.callout, design: .rounded, weight: .semibold))
                                .foregroundStyle(PhoneTheme.ink)
                                .lineLimit(1)
                            Text(describe(mac.host))
                                .font(.footnote)
                                .foregroundStyle(PhoneTheme.inkMuted)
                        }
                        Spacer(minLength: 6)
                        Image(benchSymbol: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PhoneTheme.inkMuted)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Switches to this Mac")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .task(id: pairing.macs.map(\.host)) { reachability.check(otherMacs) }
    }

    /// The Mac you're looking at, and the way into Settings.
    private var macHeader: some View {
        HStack(spacing: 12) {
            Image(benchSymbol: "laptopcomputer")
                .font(.title3.weight(.medium))
                .foregroundStyle(PhoneTheme.ink)
                .frame(width: 48, height: 48)
                .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                        .padding(3)
                        .background(PhoneTheme.canvas, in: Circle())
                        .offset(x: 4, y: 4)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(client.macName ?? pairing.info.map { pairing.name(for: $0.host) } ?? "Your Mac")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button { home.afterMenu { home.showsSettings = true } } label: {
                PlateCircle(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var statusColor: Color {
        if client.isShowingSaved { return PhoneTheme.inkMuted }
        switch client.status {
        case .connected: return PhoneTheme.palette.done
        case .connecting: return PhoneTheme.waiting
        case .disconnected: return PhoneTheme.inkMuted
        }
    }

    private var statusText: String {
        if client.isShowingSaved { return client.hasFailedToReach ? "Asleep or offline" : "Connecting…" }
        switch client.status {
        case .connecting: return "Connecting…"
        case .disconnected: return "Not connected"
        case .connected:
            let count = client.snapshot?.projects.flatMap(\.sessions).count ?? 0
            return count == 0 ? "Connected" : count == 1 ? "1 session" : "\(count) sessions"
        }
    }

    private var sessionsValue: (text: String?, tint: Color?) {
        guard !client.isShowingSaved, let sessions = client.snapshot?.projects.flatMap(\.sessions) else { return (nil, nil) }
        let waiting = sessions.filter { $0.activity == .waiting || $0.activity == .attention }.count
        if waiting > 0 { return (waiting == 1 ? "1 needs you" : "\(waiting) need you", PhoneTheme.palette.ink(for: .waiting)) }
        let working = sessions.filter { $0.activity == .working || $0.activity == .remoteWorking }.count
        return (working > 0 ? "\(working) working" : nil, nil)
    }

    private var projectCount: String? {
        client.snapshot.map { "\($0.topLevel.count)" }
    }

    private func describe(_ host: String) -> String {
        switch reachability.states[host] {
        case .bench: "Available"
        case .macOnly: "Online, Workbench not open"
        case .offline: "Asleep or offline"
        case .checking, nil: "Checking…"
        }
    }
}

/// One place in the menu: a symbol, its name, and a word about it.
private struct MenuRow: View {
    let symbol: String
    let title: String
    var value: String?
    var valueTint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(benchSymbol: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PhoneTheme.ink)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(.title3, design: .default, weight: .medium))
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(valueTint ?? PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The plan limit most at risk of running out, as a bar, at the foot of
/// the menu.
private struct UsageLine: View {
    let usage: PlanUsage
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let limit = usage.mostAtRisk(at: context.date) {
                let percent = limit.percent(at: context.date)
                Button(action: action) {
                    VStack(spacing: 9) {
                        GeometryReader { proxy in
                            Capsule().fill(PhoneTheme.ink.opacity(0.12))
                            Capsule().fill(PhoneTheme.accent)
                                .frame(width: max(6, proxy.size.width * min(1, percent / 100)))
                        }
                        .frame(height: 6)
                        HStack {
                            Text(limit.isSpend ? limit.summary(at: context.date) : "\(limit.name) · \(Int(percent.rounded()))%")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PhoneTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if let left = limit.timeLeft(at: context.date) {
                                Text("Resets in \(left)")
                                    .font(.subheadline)
                                    .foregroundStyle(PhoneTheme.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Plan usage")
                .accessibilityHint("Shows each limit and when it resets")
            }
        }
    }
}
