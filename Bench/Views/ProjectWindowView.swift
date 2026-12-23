import AppKit
import BenchKit
import SwiftUI

/// A project in a window of its own: its tabs and its right panel, as in
/// the main window, without the sidebar (see `ProjectWindows`).
///
/// The project's terminals, pages and kept chats each have one view, which
/// belongs to its session and not to a window. They can only be in one
/// place, so a project with its own window is never also the main
/// window's (`AppStore.selectedProjectID` sees to that), and this view
/// shows nothing the moment the project stops being windowed, before the
/// main window takes those views up.
struct ProjectWindowView: View {
    @Environment(AppStore.self) private var store
    let projectID: UUID
    /// The right panel was hidden because the window got narrow, and
    /// comes back when it widens (as `AppStore.fitWindow` does it).
    @State private var fitHidChanges = false
    @State private var lastWidth: CGFloat?
    @State private var isNarrow = false

    var body: some View {
        Group {
            if store.isWindowed(projectID), let project = store.project(projectID) {
                ProjectDetailView(project: project)
                    .terminalChromeBackground()
                    .inspector(isPresented: showsChanges) {
                        LocalInspector(project: project)
                            .placedNotMeasured()
                            .inspectorColumnWidth(min: 260, ideal: 320, max: 600)
                    }
                    // This window's kept chats (see KeptChats).
                    .overlay { ChatDeck() }
            } else {
                Color.clear
                    .terminalChromeBackground()
            }
        }
        .terminalColorScheme()
        .background(AppearanceSweep())
        .background(ControlTabCycler { offset in
            guard store.isWindowed(projectID) else { return false }
            store.cycleTab(by: offset, in: projectID)
            return true
        })
        .overlay {
            ZStack {
                if store.showsCommandBar(in: projectID) {
                    CommandBarOverlay()
                }
            }
            .animation(.easeOut(duration: 0.12), value: store.showsCommandBar(in: projectID))
        }
        .sheet(isPresented: Binding(
            get: { store.newAgentParentID != nil && store.newAgentWindowID == projectID },
            set: { if !$0 { store.newAgentParentID = nil; store.newAgentIssue = nil } }
        )) {
            if let id = store.newAgentParentID, let parent = store.project(id) {
                NewAgentSheet(parent: parent, issue: store.newAgentIssue)
            }
        }
        .background(TrafficLightsPlacement())
        .background(WindowTracker(projectID: projectID, store: store))
        .environment(\.projectWindowID, projectID)
        .environment(\.isNarrowWindow, isNarrow)
        .frame(minWidth: WindowChrome.minWindowWidth, minHeight: 500)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fit(width: $0) }
    }

    private var showsChanges: Binding<Bool> {
        Binding(get: { store.showsChanges(in: projectID) }, set: { shows in
            // The split view writes the same value back now and then; only
            // a real change counts as you choosing.
            guard shows != store.showsChanges(in: projectID) else { return }
            fitHidChanges = false
            store.setShowsChanges(shows, in: projectID)
        })
    }

    /// Tucks the right panel away as the window narrows past the main
    /// window's breakpoint, and brings it back as it widens again.
    private func fit(width: CGFloat) {
        let old = lastWidth ?? .infinity
        lastWidth = width
        isNarrow = width < WindowChrome.narrowWindowWidth
        let limit = AppStore.hidesChangesBelow
        if old >= limit, width < limit, store.showsChanges(in: projectID) {
            withAnimation(Theme.Motion.layout) { store.setShowsChanges(false, in: projectID) }
            fitHidChanges = true
        } else if old < limit, width >= limit, fitHidChanges {
            withAnimation(Theme.Motion.layout) { store.setShowsChanges(true, in: projectID) }
            fitHidChanges = false
        }
    }
}

/// Tells the store which window is in front, and when a project's own
/// window closes. Put behind the content of the main window (`projectID`
/// nil) and of each project's window.
///
/// "In front" is the main window in AppKit's sense, not the key one: a
/// popover or the command bar's field takes the keys without the window
/// under it stepping back. Windows that aren't one of these (What's New,
/// Send Feedback) don't count, so commands still go to the project you
/// were last in.
struct WindowTracker: NSViewRepresentable {
    let projectID: UUID?
    let store: AppStore

    func makeNSView(context: Context) -> TrackerView { TrackerView(projectID: projectID, store: store) }
    func updateNSView(_ view: TrackerView, context: Context) {}

    final class TrackerView: NSView {
        private let projectID: UUID?
        private weak var store: AppStore?
        private var observers: [NSObjectProtocol] = []
        private var wasInWindow = false

        init(projectID: UUID?, store: AppStore) {
            self.projectID = projectID
            self.store = store
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            let projectID = projectID
            guard let window else {
                // Taken out of its window. If the window went without
                // saying so, the project mustn't be left belonging to it.
                if let projectID, wasInWindow {
                    DispatchQueue.main.async { [weak store] in
                        if let window = ProjectWindows.window(for: projectID), window.isVisible || window.isMiniaturized { return }
                        ProjectWindows.note(nil, for: projectID)
                        store?.windowClosed(projectID)
                    }
                }
                wasInWindow = false
                return
            }
            wasInWindow = true
            if let projectID {
                // No window was asked for (say, one the system brought
                // back by itself): there's nothing for it to show.
                guard store?.isWindowed(projectID) == true else {
                    DispatchQueue.main.async { [weak window] in window?.close() }
                    return
                }
                ProjectWindows.note(window, for: projectID)
                // Each is a window of its own, not a tab in another's.
                window.tabbingMode = .disallowed
                observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        ProjectWindows.note(nil, for: projectID)
                        self?.store?.windowClosed(projectID)
                    }
                })
            }
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.store?.windowCameForward(projectID) }
            })
            // Coming back to Workbench doesn't always say which window is
            // main again, so ask.
            observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window?.isMainWindow == true else { return }
                    self.store?.windowCameForward(projectID)
                }
            })
            if window.isMainWindow { store?.windowCameForward(projectID) }
        }
    }
}

/// Toasts for a window, shown only while it's the one in front, so one
/// doesn't appear in the main window and a project's at once.
private struct WindowToasts: ViewModifier {
    @Environment(AppStore.self) private var store
    let windowID: UUID?

    func body(content: Content) -> some View {
        content.showsToasts(isFront: store.frontWindowID == windowID)
    }
}

extension View {
    /// `windowID` is the project whose window this is, or nil for the
    /// main window.
    func showsToasts(inWindow windowID: UUID?) -> some View { modifier(WindowToasts(windowID: windowID)) }
}
