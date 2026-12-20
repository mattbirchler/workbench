import AppKit
import Observation
import SwiftUI
import BenchKit

/// Short, non-blocking notices shown centered at the top of the window
/// (or over a modal sheet that triggers one). Call `Toasts.shared.show(...)`
/// or `Toasts.shared.copy(...)` from anywhere.
///
/// Distinct toasts stack up to three deep, newest on top; toasts that share a
/// `dedupeKey` (such as rapid copy actions) replace in place so repeated clicks
/// stay tidy. Hovering a toast pauses its timer and clicking dismisses it.
///
/// A toast only leaves on its own once there is a sign someone could have
/// read it: Workbench is the active app and the mouse or keyboard was used
/// while the toast was up (or just before it arrived). Otherwise it waits,
/// and gets its full reading time again once the user is back.
@MainActor
@Observable
final class Toasts {
    static let shared = Toasts()

    /// Visual tone and default reading time for a toast. Text stays primary for
    /// contrast; only the icon well (and warning/error borders) take the tint.
    enum Tone: Equatable, Sendable {
        case neutral
        case success
        case merged
        case warning
        case error

        var defaultSymbol: String {
            switch self {
            case .neutral: "checkmark"
            case .success: "checkmark.circle.fill"
            case .merged: "arrow.triangle.merge"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "xmark.circle.fill"
            }
        }

        var defaultDuration: Duration {
            switch self {
            case .neutral: .seconds(2.2)
            case .success: .seconds(6.0)
            case .merged: .seconds(6.4)
            case .warning, .error: .seconds(8.0)
            }
        }
    }

    struct Toast: Equatable, Identifiable {
        let id: UUID
        var message: String
        var subtitle: String?
        var symbol: String
        var tone: Tone
        var dedupeKey: String?
        /// Bumped whenever an existing toast with the same `dedupeKey` updates
        /// in place, so the card can give a subtle pulse.
        var revision: Int = 0
    }

    static let maxVisible = 3

    private(set) var items: [Toast] = []
    /// The newest visible toast, if any.
    var current: Toast? { items.first }

    /// Active sheet hosts, in presentation order. When a sheet that hosts
    /// toasts is open, it renders the stack so toasts appear over the sheet
    /// instead of behind it on the main window.
    private(set) var sheetHosts: [UUID] = []

    /// Posts VoiceOver announcements when a toast appears. Tests turn this off.
    var announcesAccessibility = true

    /// Waits before auto-dismissing a toast. Tests replace this so timer
    /// behavior is deterministic regardless of main-actor load.
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// Whether the user looks present: Workbench is the active app and there
    /// was mouse or keyboard input within the given window. Tests replace this.
    var userWasActive: @MainActor (_ within: Duration) -> Bool = { window in
        guard NSApp?.isActive == true else { return false }
        // ~0 is kCGAnyInputEventType: any mouse, keyboard or trackpad input.
        guard let anyInput = CGEventType(rawValue: ~0) else { return true }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return .seconds(idle) < window
    }

    /// Input this long before a toast arrived still counts as having seen it.
    static let presenceSlack: Duration = .seconds(5)
    /// How often a toast that outlived its timer checks for the user's return.
    static let presencePoll: Duration = .milliseconds(400)

    private var hideTasks: [UUID: Task<Void, Never>] = [:]
    private var durations: [UUID: Duration] = [:]
    private var hoveredIDs: Set<UUID> = []

    init() {}

    func show(
        _ message: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        tone: Tone = .neutral,
        dedupeKey: String? = nil,
        for duration: Duration? = nil
    ) {
        let cleanSubtitle = subtitle.flatMap { text -> String? in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let resolvedSymbol = symbol ?? tone.defaultSymbol
        let resolvedDuration = duration ?? tone.defaultDuration

        if let dedupeKey, let index = items.firstIndex(where: { $0.dedupeKey == dedupeKey }) {
            let existingID = items[index].id
            items[index].message = message
            items[index].subtitle = cleanSubtitle
            items[index].symbol = resolvedSymbol
            items[index].tone = tone
            items[index].revision += 1
            if index != 0 {
                let updated = items.remove(at: index)
                items.insert(updated, at: 0)
            }
            durations[existingID] = resolvedDuration
            scheduleDismiss(id: existingID, after: resolvedDuration)
            announce(message, subtitle: cleanSubtitle)
            return
        }

        let toast = Toast(
            id: UUID(),
            message: message,
            subtitle: cleanSubtitle,
            symbol: resolvedSymbol,
            tone: tone,
            dedupeKey: dedupeKey
        )
        items.insert(toast, at: 0)
        durations[toast.id] = resolvedDuration
        scheduleDismiss(id: toast.id, after: resolvedDuration)

        while items.count > Self.maxVisible, let evicted = items.last {
            dismiss(evicted.id)
        }
        announce(message, subtitle: cleanSubtitle)
    }

    func dismiss(_ id: UUID) {
        hideTasks.removeValue(forKey: id)?.cancel()
        durations.removeValue(forKey: id)
        hoveredIDs.remove(id)
        items.removeAll { $0.id == id }
    }

    func dismissAll() {
        for task in hideTasks.values { task.cancel() }
        hideTasks.removeAll()
        durations.removeAll()
        hoveredIDs.removeAll()
        items.removeAll()
    }

    /// Hovering pauses auto-dismiss; leaving gives a brief grace period before
    /// the toast fades away.
    func setHovered(_ hovering: Bool, id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if hovering {
            hoveredIDs.insert(id)
            hideTasks.removeValue(forKey: id)?.cancel()
        } else {
            hoveredIDs.remove(id)
            let remaining = durations[id] ?? Tone.neutral.defaultDuration
            scheduleDismiss(id: id, after: min(remaining, .seconds(1.5)))
        }
    }

    func registerSheetHost(_ id: UUID) {
        if !sheetHosts.contains(id) {
            sheetHosts.append(id)
        }
    }

    func unregisterSheetHost(_ id: UUID) {
        sheetHosts.removeAll { $0 == id }
    }

    func shouldRender(hostID: UUID, isSheet: Bool) -> Bool {
        if isSheet {
            return sheetHosts.last == hostID
        }
        return sheetHosts.isEmpty
    }

    private func scheduleDismiss(id: UUID, after duration: Duration) {
        hideTasks.removeValue(forKey: id)?.cancel()
        guard !hoveredIDs.contains(id) else { return }
        let sleep = self.sleep
        hideTasks[id] = Task { [weak self] in
            var wait = duration
            while true {
                try? await sleep(wait)
                guard !Task.isCancelled, let self else { return }
                if self.userWasActive(wait + Self.presenceSlack) {
                    self.dismiss(id)
                    return
                }
                // Nobody was around to read it. Hold until there is fresh
                // input in Workbench, then give the full reading time again.
                repeat {
                    try? await sleep(Self.presencePoll)
                    guard !Task.isCancelled else { return }
                } while !self.userWasActive(Self.presencePoll * 2)
                wait = self.durations[id] ?? duration
            }
        }
    }

    private func announce(_ message: String, subtitle: String?) {
        guard announcesAccessibility else { return }
        let announcement = subtitle.map { "\(message). \($0)" } ?? message
        AccessibilityNotification.Announcement(announcement).post()
    }
}

extension Toasts {
    /// Puts text on the clipboard and confirms it, replacing any previous copy
    /// toast in place so repeated copies don't pile up.
    func copy(_ text: String, saying message: String, symbol: String = "doc.on.doc") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show(message, symbol: symbol, tone: .neutral, dedupeKey: "copy")
    }

    /// Confirms that one or more agents were started, naming their projects in
    /// the subtitle when known.
    func startedAgents(count: Int, in projects: [String] = []) {
        var unique: [String] = []
        for name in projects where !name.isEmpty && !unique.contains(name) {
            unique.append(name)
        }
        let subtitle: String? = switch unique.count {
        case 0: nil
        case 1...3: unique.formatted(.list(type: .and))
        default: "\(unique.prefix(2).joined(separator: ", ")), and \(unique.count - 2) more"
        }
        show(count == 1 ? "Started 1 agent" : "Started \(count) agents",
             subtitle: subtitle,
             symbol: "sparkles",
             tone: .success,
             dedupeKey: "agents-started")
    }
}

extension View {
    /// Draws the toast stack centered at the top of the window, cleanly below
    /// the 40pt top band. Put it once on the window's root (after overlays like
    /// the picture viewer so toasts float above them too).
    /// With more than one window, `isFront` keeps them to the one in front.
    func showsToasts(in toasts: Toasts = .shared, isFront: Bool = true) -> some View {
        overlay(alignment: .top) {
            ToastHost(toasts: toasts, isSheet: false, topInset: WindowChrome.bandHeight + 8, isFront: isFront)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    /// Draws the toast stack inside a modal sheet that can trigger toasts while
    /// open, taking over from the main window host until the sheet closes.
    func showsSheetToasts(in toasts: Toasts = .shared) -> some View {
        overlay(alignment: .top) {
            ToastHost(toasts: toasts, isSheet: true, topInset: 14)
        }
    }
}

private struct ToastHost: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let toasts: Toasts
    let isSheet: Bool
    let topInset: CGFloat
    var isFront = true
    @State private var hostID = UUID()

    private var visible: [Toasts.Toast] {
        isFront && toasts.shouldRender(hostID: hostID, isSheet: isSheet) ? toasts.items : []
    }

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            ForEach(visible) { toast in
                ToastCardView(toast: toast,
                              onHover: { toasts.setHovered($0, id: toast.id) },
                              onDismiss: { toasts.dismiss(toast.id) })
                    .transition(cardTransition)
            }
        }
        .frame(maxWidth: 340, alignment: .center)
        .padding(.top, topInset)
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24), value: visible)
        .onAppear {
            if isSheet { toasts.registerSheetHost(hostID) }
        }
        .onDisappear {
            if isSheet { toasts.unregisterSheetHost(hostID) }
        }
    }

    private var cardTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
        )
    }
}

private struct ToastCardView: View {
    let toast: Toasts.Toast
    let onHover: (Bool) -> Void
    let onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var bumped = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(benchSymbol: toast.symbol)
                .font(.ui(size: 12, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(iconFill))
                .contentTransition(.symbolEffect(.replace))

            VStack(alignment: .leading, spacing: 1) {
                Text(toast.message)
                    .font(.ui(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = toast.subtitle {
                    Text(subtitle)
                        .font(.ui(size: Theme.TypeScale.meta))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Image(benchSymbol: "xmark")
                .font(.ui(size: 9, weight: .semibold))
                .foregroundStyle(isHovering ? .primary : .tertiary)
                .frame(width: 18, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovering ? Theme.Fill.hover : .clear)
                )
                .animation(Theme.Motion.hover, value: isHovering)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        // A solid card: whatever is behind a toast (a diff, a terminal) must
        // never show through its words.
        .background(shape.fill(TerminalTheme.shared.sheetField))
        .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
        .scaleEffect(bumped ? 1.025 : 1)
        .contentShape(shape)
        .onHover { over in
            isHovering = over
            onHover(over)
        }
        .onTapGesture(perform: onDismiss)
        .help("Click to dismiss")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismiss")
        .accessibilityAction(.default, onDismiss)
        .onChange(of: toast.revision) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.snappy(duration: 0.14)) { bumped = true }
            Task {
                try? await Task.sleep(for: .milliseconds(140))
                withAnimation(.snappy(duration: 0.16)) { bumped = false }
            }
        }
    }

    private var iconColor: Color {
        switch toast.tone {
        case .neutral: .primary
        case .success: Theme.Status.done
        case .merged: Theme.Status.merged
        case .warning: Theme.Status.waiting
        case .error: Theme.Status.failed
        }
    }

    private var iconFill: Color {
        switch toast.tone {
        case .neutral: Color.primary.opacity(0.07)
        case .success: Theme.Status.fill(Theme.Status.done)
        case .merged: Theme.Status.fill(Theme.Status.merged)
        case .warning: Theme.Status.fill(Theme.Status.waiting)
        case .error: Theme.Status.fill(Theme.Status.failed)
        }
    }

    private var borderColor: Color {
        switch toast.tone {
        case .warning: Theme.Status.waiting.opacity(0.32)
        case .error: Theme.Status.failed.opacity(0.36)
        case .neutral, .success, .merged: Theme.Fill.hairline
        }
    }
}
