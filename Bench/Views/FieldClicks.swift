import AppKit
import SwiftUI

/// Remembers the last click on a text field, to tell a cursor you put there
/// from one the app did: opening a chat or switching tabs also focuses its
/// message box.
@MainActor
final class FieldClicks {
    private var last: TimeInterval?

    func clicked(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) { last = time }

    /// Whether a click is what just brought the cursor. It arrives a moment
    /// after the click does.
    func broughtCursor(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        last.map { time - $0 < 1 } ?? false
    }
}

/// Goes behind a text field and notes the clicks on it. It only watches:
/// the field still gets every one.
struct FieldClickWatcher: NSViewRepresentable {
    let clicks: FieldClicks

    func makeNSView(context: Context) -> WatcherView { WatcherView(clicks: clicks) }
    func updateNSView(_ view: WatcherView, context: Context) { view.clicks = clicks }
    static func dismantleNSView(_ view: WatcherView, coordinator: ()) { view.stop() }

    final class WatcherView: NSView {
        var clicks: FieldClicks
        private var monitor: Any?

        init(clicks: FieldClicks) {
            self.clicks = clicks
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) {
                    clicks.clicked()
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
