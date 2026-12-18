import AppKit
import SwiftUI

/// Ctrl-Tab and Ctrl-Shift-Tab step through the project's tabs whatever
/// tab you're in. A terminal knew these keys already (they're Ghostty's),
/// but a chat's message box took them as typing, so the keys worked in a
/// shell tab and then stopped once you landed on Claude.
enum ControlTab {
    /// 1 for the next tab, -1 for the one before, nil for any other key.
    static func offset(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Int? {
        guard keyCode == 48 else { return nil }
        let mods = modifiers.intersection([.control, .shift, .option, .command])
        switch mods {
        case .control: return 1
        case [.control, .shift]: return -1
        default: return nil
        }
    }

    /// Option-Tab and Option-Shift-Tab step through the sidebar's projects
    /// the same way. 1, -1, or nil for any other key.
    static func projectOffset(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Int? {
        guard keyCode == 48 else { return nil }
        let mods = modifiers.intersection([.control, .shift, .option, .command])
        switch mods {
        case .option: return 1
        case [.option, .shift]: return -1
        default: return nil
        }
    }
}

/// Put behind the main window's content: catches Ctrl-Tab and Option-Tab
/// there before the focused view does, and only in that window, so a sheet,
/// popover or other window keeps the keys. The terminal and the message box
/// would otherwise take Option-Tab as typing.
struct ControlTabCycler: NSViewRepresentable {
    /// Steps the tabs by the offset, or returns false to let the key through.
    let cycle: (Int) -> Bool
    /// Steps the sidebar's projects by the offset, the same way.
    let cycleProjects: (Int) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) {
        view.cycle = cycle
        view.cycleProjects = cycleProjects
    }

    final class MonitorView: NSView {
        var cycle: (Int) -> Bool = { _ in false }
        var cycleProjects: (Int) -> Bool = { _ in false }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil
                else { return event }
                if let offset = ControlTab.offset(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                    return self.cycle(offset) ? nil : event
                }
                if let offset = ControlTab.projectOffset(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                    return self.cycleProjects(offset) ? nil : event
                }
                return event
            }
        }
    }
}
