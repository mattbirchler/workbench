import AppKit
import Observation

/// Whether anyone could be looking at what Workbench shows right now, so
/// background work can keep a pace to match: brisk while you're using it,
/// calmer while it's on screen behind another app, and slow or stopped
/// while every window is hidden, covered, on another Space, or the screen
/// is locked or asleep.
///
/// A phone, iPad or other Mac connected to this one counts as looking too,
/// since it shows this Mac's state live.
@Observable
final class Attention {
    static let shared = Attention()

    enum Level: Int, Comparable {
        /// Nothing of Workbench's is on screen.
        case away
        /// On screen, with another app in front.
        case glance
        /// In front and on screen.
        case focused

        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    private(set) var level: Level = .focused
    /// Another device is connected and showing this Mac's state.
    private(set) var remoteWatching = false

    /// Nobody's at this Mac: it's locked, its screen is asleep, or nothing
    /// has been typed, clicked or moved for a couple of minutes. Workbench
    /// can still be the app in front.
    var isUnattended: Bool {
        Self.isUnattended(locked: screenLocked, asleep: displaysAsleep,
                          idle: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!))
    }

    static func isUnattended(locked: Bool, asleep: Bool, idle: TimeInterval) -> Bool {
        locked || asleep || idle >= 120
    }

    @ObservationIgnored private var screenLocked = false
    @ObservationIgnored private var displaysAsleep = false
    @ObservationIgnored private var handlers: [ObjectIdentifier: @MainActor () -> Void] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var onScreenWaiters: [CheckedContinuation<Void, Never>] = []

    private init() {
        let center = NotificationCenter.default
        for name in [NSApplication.didChangeOcclusionStateNotification,
                     NSApplication.didBecomeActiveNotification,
                     NSApplication.didResignActiveNotification,
                     NSApplication.didHideNotification,
                     NSApplication.didUnhideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let sleeps: [(Notification.Name, Bool)] = [(NSWorkspace.screensDidSleepNotification, true),
                                                   (NSWorkspace.screensDidWakeNotification, false),
                                                   (NSWorkspace.willSleepNotification, true),
                                                   (NSWorkspace.didWakeNotification, false)]
        for (name, asleep) in sleeps {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.displaysAsleep = asleep
                    self?.update()
                }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screenLocked = locked
                    self?.update()
                }
            })
        }
        update()
    }

    /// The companion calls this as devices connect and disconnect.
    func setRemoteWatching(_ watching: Bool) {
        guard watching != remoteWatching else { return }
        remoteWatching = watching
        notify()
    }

    private func update() {
        let next: Level
        if screenLocked || displaysAsleep || NSApp.isHidden || !NSApp.occlusionState.contains(.visible) {
            next = .away
        } else {
            next = NSApp.isActive ? .focused : .glance
        }
        guard next != level else { return }
        level = next
        notify()
    }

    private func notify() {
        for handler in handlers.values { handler() }
        if level != .away {
            let waiters = onScreenWaiters
            onScreenWaiters = []
            for waiter in waiters { waiter.resume() }
        }
    }

    /// Returns once some of Workbench is on screen: at once if it already
    /// is. For a view's refresh loop, so it rests while nobody can see it
    /// and catches up the moment someone can.
    func untilOnScreen() async {
        guard level == .away else { return }
        await withCheckedContinuation { onScreenWaiters.append($0) }
    }

    /// The interval for background work right now: one pace while you're
    /// using Workbench, one while it's on screen behind another app, and
    /// one while nothing's on screen. `remote` stands in for `away` while
    /// another device is watching. Nil means stop for now.
    func pace(focused: TimeInterval, glance: TimeInterval?, away: TimeInterval?, remote: TimeInterval? = nil) -> TimeInterval? {
        switch level {
        case .focused: focused
        case .glance: remoteWatching ? [glance, remote].compactMap { $0 }.min() : glance
        case .away: remoteWatching ? (remote ?? away) : away
        }
    }

    fileprivate func observe(_ owner: AnyObject, _ handler: @escaping @MainActor () -> Void) {
        handlers[ObjectIdentifier(owner)] = handler
    }

    fileprivate func stopObserving(_ owner: ObjectIdentifier) {
        handlers[owner] = nil
    }
}

/// A repeating timer whose interval follows `Attention`. When the pace
/// quickens (you came back to the app, a phone connected) it fires right
/// away, so what's on screen is fresh rather than up to one old interval
/// behind.
final class PacedTimer {
    private let pace: () -> TimeInterval?
    private let action: @MainActor () -> Void
    /// Only touched on the main thread; deinit runs there too.
    nonisolated(unsafe) private var timer: Timer?

    /// - Parameter pace: the interval to use now, usually from
    ///   `Attention.shared.pace(...)`. Nil stops the timer until it changes.
    init(pace: @escaping () -> TimeInterval?, action: @escaping @MainActor () -> Void) {
        self.pace = pace
        self.action = action
        Attention.shared.observe(self) { [weak self] in self?.reschedule() }
        reschedule(firesWhenQuicker: false)
    }

    deinit {
        timer?.invalidate()
        let id = ObjectIdentifier(self)
        MainActor.assumeIsolated { Attention.shared.stopObserving(id) }
    }

    /// Looks at the pace again, as after something it depends on changed.
    func reschedule() { reschedule(firesWhenQuicker: true) }

    private func reschedule(firesWhenQuicker: Bool) {
        let old = timer?.timeInterval
        let new = pace()
        guard new != old else { return }
        timer?.invalidate()
        timer = nil
        guard let new else { return }
        let action = action
        let timer = Timer(timeInterval: new, repeats: true) { _ in MainActor.assumeIsolated { action() } }
        timer.tolerance = new * Timer.toleranceShare
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if firesWhenQuicker, new < (old ?? .infinity) { action() }
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
        Attention.shared.stopObserving(ObjectIdentifier(self))
    }
}
