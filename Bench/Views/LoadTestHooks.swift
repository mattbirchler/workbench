#if DEBUG
import AppKit
import BenchKit
import QuartzCore

/// Hooks for load testing a copy of Workbench from a script, so animation
/// and scrolling costs can be measured the same way every time.
///
/// Set BENCH_LOAD_TEST=1, usually with BENCH_FAKE_CLAUDE=<script> so Claude
/// tabs run a stand-in that "works" on cue. At launch every project is
/// opened once, so each one's terminal is running. After that, the script
/// drops request files into the support folder, and each is read and
/// removed within half a second:
///
/// - `motion-request`: `full`, `calm` or `still` sets the Motion setting.
/// - `select-request`: a project's index in the list selects it.
/// - `app-request`: `hide` or `unhide`.
/// - `snapshot-request`: a PNG path. One ending in `-sidebar.png` draws only
///   the sidebar's list, since the window's materials don't draw.
/// - `scroll-request`: a label. The sidebar scrolls to the bottom and back
///   four times, one step per display frame, and a line of frame times goes
///   to `scroll-results.txt`. A label with `idle` in it times the frames
///   without scrolling. One starting with `chat` uses the chat instead.
/// - `send-request`: text the open chat sends as if typed. `big:<lines>`
///   sends a paste that many lines long. Frame times for the next two
///   seconds go to `scroll-results.txt` under the label `send`.
/// - `reorder-request`: a number of steps. With custom groups, the last
///   row of the biggest group moves up a row per step, the way a drag
///   moves it, and starts over from the bottom when it reaches the top.
///   Frame times go to `scroll-results.txt` under the label `reorder`,
///   with how long the store took over each step, and each long frame
///   with how soon after its step it came.
/// - `switch-request`: a number of steps. Each one selects the next
///   project with a tab open, as a click on its row does. Frame times go
///   to `scroll-results.txt` under the label `switch`, and the chat timing
///   log gets a "project selected" line before each, to measure from.
/// - `tabs-request`: a number of steps. Each one selects the next tab in
///   the open project, as a click on it does. Frame times go to
///   `scroll-results.txt` under the label `tabs`.
/// - `window-request`: moves projects into windows of their own and
///   back, and runs menu items against the window in front (see
///   `windowRequest`).
/// - `activity-request`: a number of steps. Each one flips an agent tab in
///   a project that isn't selected between working and done, the way a
///   background agent's hooks do. Frame times go to `scroll-results.txt`
///   under the label `activity`.
/// - `scale-request`: a backing scale, `1` or `2`. Every window is told
///   it's on a display of that scale, the way AppKit tells it after a
///   move, so one Mac can stand in for two displays. A second later,
///   `scale-results.txt` gets each layer whose picture is still at
///   another scale, or OK. `0` only checks.
@MainActor
final class LoadTestHooks: NSObject {
    private static let shared = LoadTestHooks()
    private weak var store: AppStore?
    private var link: CADisplayLink?
    private var scroll: NSScrollView?
    private var label = ""
    private var scrolls = true
    private var started: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var frame: Double = 1.0 / 60
    private var gaps: [Double] = []
    private var position: CGFloat = 0
    private var direction: CGFloat = 1
    private var trips = 0
    /// Points a second: a brisk flick.
    private let speed: CGFloat = 1400
    /// For `reorder` and `switch`: what a step does, how many are left,
    /// when the next is due, and how long each took in the store.
    private var step: (() -> Void)?
    private var stepsLeft = 0
    private var nextStep: CFTimeInterval = 0
    private var stepEvery: CFTimeInterval = 0
    private var stepCosts: [Double] = []
    /// Frames that ran long, as "ms after the step: ms the frame took".
    private var stalls: [String] = []
    private var lastStepAt: CFTimeInterval = 0

    static func start(store: AppStore) async {
        guard ProcessInfo.processInfo.environment["BENCH_LOAD_TEST"] != nil else { return }
        shared.store = store
        try? await Task.sleep(for: .seconds(2))
        let ids = store.projects.map(\.id)
        for id in ids {
            store.selectedProjectID = id
            try? await Task.sleep(for: .milliseconds(400))
        }
        store.selectedProjectID = ids.first
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { shared.poll() }
        }
    }

    /// Reads and removes a request file, returning what it said.
    private func take(_ name: String) -> String? {
        let file = BenchPaths.support.appendingPathComponent(name)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: file)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var window: NSWindow? { NSApp.windows.first { $0.isVisible && !($0 is NSPanel) } }

    private func poll() {
        if let level = take("motion-request").flatMap(MotionLevel.init(rawValue:)) {
            UserDefaults.standard.set(level.rawValue, forKey: MotionLevel.key)
        }
        if let text = take("select-request"), let index = Int(text), let store, store.projects.indices.contains(index) {
            store.selectedProjectID = store.projects[index].id
        }
        switch take("app-request") {
        case "hide": NSApp.hide(nil)
        case "unhide": NSApp.unhide(nil)
        default: break
        }
        if let path = take("snapshot-request") { snapshot(to: path) }
        if link == nil, let label = take("scroll-request") { startScroll(label) }
        if let text = take("send-request") { startSend(text) }
        if take("layout-request") != nil { dumpLayout() }
        if link == nil, let steps = take("reorder-request").flatMap(Int.init) { startReorder(steps: steps) }
        if link == nil, let steps = take("switch-request").flatMap(Int.init) { startSwitch(steps: steps) }
        if link == nil, let steps = take("activity-request").flatMap(Int.init) { startActivity(steps: steps) }
        if link == nil, let steps = take("tabs-request").flatMap(Int.init) { startTabs(steps: steps) }
        if let scale = take("scale-request").flatMap(Double.init) { changeScale(to: scale) }
        if let text = take("window-request") { windowRequest(text) }
        if let text = take("tab-request"), let index = Int(text), let store, let project = store.selectedProject,
           project.tabs.indices.contains(index) {
            store.selectTab(project.tabs[index].id, in: project.id)
        }
    }

    // MARK: Display scale

    /// What every screen says its scale is, once a request has set it.
    private static var pretendScale: CGFloat = 0

    private func changeScale(to scale: CGFloat) {
        if scale > 0 {
            if Self.pretendScale == 0,
               let method = class_getInstanceMethod(NSScreen.self, #selector(getter: NSScreen.backingScaleFactor)) {
                let pretend: @convention(block) (NSScreen) -> CGFloat = { _ in
                    MainActor.assumeIsolated { LoadTestHooks.pretendScale }
                }
                method_setImplementation(method, imp_implementationWithBlock(pretend))
            }
            Self.pretendScale = scale
            // What AppKit calls on each window when its display's scale
            // changes. Private, and only ever in a Debug build.
            let changed = NSSelectorFromString("_displayResolutionChanged")
            for window in NSApp.windows where window.responds(to: changed) { window.perform(changed) }
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            checkScale()
        }
    }

    /// Reads what each view's layers were drawn at against their window.
    private func checkScale() {
        var lines: [String] = []
        for window in NSApp.windows where window.isVisible && !(window is NSPanel) {
            guard let root = window.contentView?.layer else { continue }
            var drawn = 0
            var wrong: [String: Int] = [:]
            func walk(_ layer: CALayer, _ path: [String], _ hidden: Bool) {
                let owner = (layer.delegate as? NSView).map { String($0.className.suffix(40)) } ?? "\(type(of: layer))"
                let path = path + [owner], hidden = hidden || layer.isHidden
                if layer.contents != nil {
                    drawn += 1
                    if layer.contentsScale != window.backingScaleFactor {
                        wrong["x\(layer.contentsScale)\(hidden ? " hidden" : "") \(path.suffix(5).joined(separator: " > "))", default: 0] += 1
                    }
                }
                layer.sublayers?.forEach { walk($0, path, hidden) }
            }
            walk(root, [], false)
            lines.append("window x\(window.backingScaleFactor): \(drawn) drawn, " + (wrong.isEmpty ? "OK" : "\(wrong.values.reduce(0, +)) at another scale"))
            lines += wrong.sorted { $0.key < $1.key }.map { "  \($0.value) \($0.key)" }
        }
        // A minimized window isn't checked, and that mustn't read as OK.
        if lines.isEmpty { lines = ["no window on screen to check"] }
        let file = BenchPaths.support.appendingPathComponent("scale-results.txt")
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Project windows

    /// `window-request`, one command a line, each naming a project by its
    /// index in the list where it needs one:
    /// - `open 2`, `back 2`, `close 2`: into a window of its own, back to
    ///   the main window, or the window's close button.
    /// - `select 2`: as a click on its sidebar row.
    /// - `front 2` or `front main`: brings that window to the front.
    /// - `minimize 2` or `minimize main`: into the Dock.
    /// - `dock`: a click on the app's Dock icon.
    /// - `windows`: writes `window-list.txt`: each window and whether it's
    ///   on screen or minimized, then the items of the Window
    ///   menu and those the app adds to the Dock icon's menu.
    /// - `dock-item Workbench`: picks one of those.
    /// - `activate`: brings the app to the front, so a window can be main.
    /// - `frame 2 x y w h` or `frame main x y w h`: places a window.
    /// - `do new-shell`, `do close-tab`, `do next-tab`, `do changes`,
    ///   `do command-bar`, `do new-agent`, `do toggle`: the menu's item,
    ///   which goes to the window in front.
    /// - `press w` or `press s`: a real ⌘W or ⌘S, through the menu bar as
    ///   typed.
    /// - `item Keyboard Shortcuts`: picks the menu bar's item of that name.
    /// - `menu`: writes `menu-state.txt`: the File menu's items, with
    ///   their shortcuts.
    /// - `state`: writes `windows-state.txt`: the windowed projects, the
    ///   one in front, and which window each open terminal is in.
    private func windowRequest(_ text: String) {
        guard let store, let terminals = AppDelegate.terminals else { return }
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            guard let verb = words.first else { continue }
            let project = words.dropFirst().first.flatMap(Int.init).flatMap { store.projects.indices.contains($0) ? store.projects[$0] : nil }
            let target: NSWindow? = words.dropFirst().first == "main"
                ? NSApp.windows.first { $0.identifier?.rawValue == MainWindow.id }
                : project.flatMap { ProjectWindows.window(for: $0.id) }
            let actions = AppActions(store: store, terminals: terminals)
            switch verb {
            case "open": if let project { store.openInWindow(project.id) }
            case "back": if let project { store.moveToMainWindow(project.id) }
            case "close": target?.performClose(nil)
            case "select": if let project { store.selectedProjectID = project.id }
            case "front": target?.makeKeyAndOrderFront(nil)
            case "minimize": target?.miniaturize(nil)
            case "dock":
                // The event the Dock sends for a click on the app's icon.
                let click = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                                   targetDescriptor: NSAppleEventDescriptor(processIdentifier: getpid()),
                                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
                _ = try? click.sendEvent(options: .noReply, timeout: 1)
            case "dock-item":
                let title = words.dropFirst().joined(separator: " ")
                if let menu = NSApp.delegate?.applicationDockMenu?(NSApp), menu.indexOfItem(withTitle: title) >= 0 {
                    menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
                }
            case "windows":
                let shown = NSApp.windows.filter { !($0 is NSPanel) && ($0.canBecomeMain || $0.isMiniaturized) }.map { window in
                    "window \(window.identifier?.rawValue ?? "none") title=\(window.title) visible=\(window.isVisible) minimized=\(window.isMiniaturized) main=\(window.isMainWindow) left-out-of-menu=\(window.isExcludedFromWindowsMenu)"
                }
                let listed = NSApp.windowsMenu?.items.map { "menu \($0.title) action=\($0.action.map(NSStringFromSelector) ?? "none")" } ?? ["no window menu"]
                let dock = NSApp.delegate?.applicationDockMenu?(NSApp)?.items.map { "dock \($0.title)" } ?? ["no dock menu"]
                try? (shown + listed + dock).joined(separator: "\n").write(to: BenchPaths.support.appendingPathComponent("window-list.txt"), atomically: true, encoding: .utf8)
            case "activate": NSApp.activate(ignoringOtherApps: true)
            case "glide":
                let numbers = words.dropFirst(2).compactMap(Double.init)
                if numbers.count == 4 {
                    target?.setFrame(NSRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), display: true, animate: true)
                }
            case "type":
                // type <project> <text>: into its current tab's terminal, a key at a time. \n is Return.
                guard let project, let tab = project.selectedTab, let view = terminals.existingSession(tab.id)?.view else { break }
                let typed = words.dropFirst(2).joined(separator: " ").replacingOccurrences(of: "\\n", with: "\r")
                for (index, character) in typed.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.045 * Double(index)) { view.sendText(String(character)) }
                }
            case "rightclick", "click":
                // rightclick <x> <y> [seconds]: in the main window, from its top left. Closes the menu after.
                let numbers = words.dropFirst().compactMap(Double.init)
                guard numbers.count >= 2, let window = NSApp.windows.first(where: { $0.identifier?.rawValue == MainWindow.id }),
                      let content = window.contentView else { break }
                let point = NSPoint(x: numbers[0], y: content.bounds.height - numbers[1])
                func event(_ type: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                }
                if verb == "click" {
                    if let down = event(.leftMouseDown) { NSApp.postEvent(down, atStart: false) }
                    if let up = event(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
                    break
                }
                let stay = numbers.count > 2 ? numbers[2] : 2
                // The menu's own loop runs until it closes; the main queue still turns.
                DispatchQueue.main.asyncAfter(deadline: .now() + stay) {
                    if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
                                                     charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) {
                        NSApp.postEvent(escape, atStart: false)
                    }
                }
                if let down = event(.rightMouseDown) { NSApp.postEvent(down, atStart: false) }
            case "press":
                let codes: [String: UInt16] = ["w": 13, "s": 1]
                guard let key = words.dropFirst().first, let code = codes[key] else { break }
                if let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: key,
                                                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) {
                    NSApp.postEvent(press, atStart: false)
                }
            case "item":
                let title = words.dropFirst().joined(separator: " ")
                for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                    let index = menu.indexOfItem(withTitle: title)
                    if index >= 0 { menu.performActionForItem(at: index); break }
                }
            case "menu":
                let items = NSApp.mainMenu?.items.flatMap { menu in
                    (menu.submenu?.items ?? []).filter { menu.title == "File" || $0.keyEquivalent.lowercased() == "w" }.map { item in
                        "\(menu.title) > \(item.title) key=\(item.keyEquivalent) modifiers=\(item.keyEquivalentModifierMask.rawValue) hidden=\(item.isHidden) alternate=\(item.isAlternate) enabled=\(item.isEnabled) action=\(item.action.map(NSStringFromSelector) ?? "none")"
                    }
                } ?? []
                try? items.joined(separator: "\n").write(to: BenchPaths.support.appendingPathComponent("menu-state.txt"), atomically: true, encoding: .utf8)
            case "frame":
                let numbers = words.dropFirst(2).compactMap(Double.init)
                if numbers.count == 4 {
                    target?.setFrame(NSRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), display: true)
                }
            case "do":
                switch words.dropFirst().first {
                case "new-shell": actions.newTab(.shell)
                case "close-tab": actions.closeTab()
                case "next-tab": store.cycleTab(by: 1)
                case "changes": store.toggleChanges()
                case "command-bar": store.toggleCommandBar()
                case "new-agent": store.startNewAgent()
                case "toggle": actions.toggleProjectWindow()
                default: break
                }
            case "state":
                func index(of id: UUID?) -> String? {
                    guard let id, let at = store.projects.firstIndex(where: { $0.id == id }) else { return nil }
                    return String(at)
                }
                let windowedList: [String] = store.projects.indices.filter { store.isWindowed(store.projects[$0].id) }.map { String($0) }
                let shown: Int = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }.count
                var lines: [String] = []
                lines.append("windowed: " + windowedList.joined(separator: ","))
                lines.append("front: " + (index(of: store.frontWindowID) ?? "main"))
                lines.append("selected: " + (index(of: store.selectedProjectID) ?? "none"))
                lines.append("windows: \(shown)")
                for (index, project) in store.projects.enumerated() {
                    let tabs = project.tabs.map { tab -> String in
                        guard let view = terminals.existingSession(tab.id)?.view else { return "\(tab.kind.rawValue):none" }
                        let place = view.window.map { window in
                            window.identifier?.rawValue == MainWindow.id ? "main" : window === ProjectWindows.window(for: project.id) ? "own" : "other"
                        } ?? "off"
                        return "\(tab.kind.rawValue):\(place)"
                    }
                    let selectedTab: Int = project.tabs.firstIndex { $0.id == project.selectedTabID } ?? -1
                    let changes: Bool = store.showsChanges(in: store.isWindowed(project.id) ? project.id : nil)
                    lines.append("project \(index) \(project.name) selected-tab \(selectedTab) changes \(changes) tabs " + tabs.joined(separator: " "))
                }
                try? lines.joined(separator: "\n").write(to: BenchPaths.support.appendingPathComponent("windows-state.txt"), atomically: true, encoding: .utf8)
            default: break
            }
        }
    }

    // MARK: Steps on a timer

    private func startReorder(steps: Int) {
        guard let store, store.grouping == .custom,
              let group = store.groups.max(by: { $0.entries.count < $1.entries.count }), group.entries.count > 1,
              let entry = group.entries.last else {
            return write("reorder\tneeds custom groups, one with two rows or more")
        }
        startSteps("reorder", count: steps, every: 0.15) {
            guard let entries = store.groups.first(where: { $0.id == group.id })?.entries,
                  let at = entries.firstIndex(where: { $0.id == entry.id }) else { return }
            if at > 0 {
                store.moveGrouped(entry.id, over: entries[at - 1].id)
            } else {
                store.move(entry, toGroup: group.id)
            }
        }
    }

    private func startTabs(steps: Int) {
        guard let store, let project = store.selectedProject, project.tabs.count > 1 else {
            return write("tabs\tneeds a project with two tabs or more")
        }
        let ids = project.tabs.map(\.id)
        var index = ids.firstIndex { $0 == project.selectedTabID } ?? 0
        startSteps("tabs", count: steps, every: 0.8) {
            index = (index + 1) % ids.count
            ChatTiming.note("tab selected")
            store.selectTab(ids[index], in: project.id)
        }
    }

    private func startActivity(steps: Int) {
        guard let store, let terminals = AppDelegate.terminals else { return }
        let sessions = store.projects.filter { $0.id != store.selectedProjectID }
            .flatMap(\.tabs).compactMap { terminals.existingSession($0.id) }.filter(\.isAgent)
        guard !sessions.isEmpty else { return write("activity\tneeds an agent tab outside the selected project") }
        var index = 0
        startSteps("activity", count: steps, every: 0.5) {
            let session = sessions[index % sessions.count]
            index += 1
            session.setClaudeState(session.claudeState == .working ? .done : .working)
        }
    }

    private func startSwitch(steps: Int) {
        guard let store else { return }
        let ids = store.projects.filter { !$0.tabs.isEmpty }.map(\.id)
        guard ids.count > 1 else { return write("switch\tneeds two projects with tabs open") }
        var index = ids.firstIndex { $0 == store.selectedProjectID } ?? 0
        startSteps("switch", count: steps, every: 0.8) {
            index = (index + 1) % ids.count
            ChatTiming.note("project selected")
            store.selectedProjectID = ids[index]
        }
    }

    /// Times frames while a step runs every so often, and for a second after the last.
    private func startSteps(_ label: String, count: Int, every: CFTimeInterval, step: @escaping () -> Void) {
        self.label = label
        self.step = step
        stepsLeft = count
        stepEvery = every
        stepCosts = []
        stalls = []
        scroll = nil
        scrolls = false
        gaps = []
        last = 0
        started = CACurrentMediaTime()
        nextStep = started + 0.3
        link = window?.contentView?.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// Writes the chat scroll view's frame and each view above it, for
    /// finding a pane taller than the window.
    private func dumpLayout() {
        guard let root = window?.contentView else { return write("layout\tno window") }
        var all: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { all.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(root)
        write("layout \(ChatDebug.scrollState)")
        for scroll in all {
            let clip = scroll.contentView.bounds
            var line = "layout scroll doc=\(Int(scroll.documentView?.frame.height ?? -1)) visible=\(Int(clip.minY))-\(Int(clip.maxY))"
            var view: NSView? = scroll
            while let current = view {
                let frame = current.convert(current.bounds, to: nil)
                let name = String(describing: type(of: current))
                let fits = name.hasPrefix("NSHostingView") || name.hasPrefix("AppKitWindowHostingView")
                    ? " fits=\(Int(current.fittingSize.width))x\(Int(current.fittingSize.height))" : ""
                line += " | \(name.prefix(60)) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))\(fits)"
                view = current.superview
            }
            write(line)
        }
    }

    private func startSend(_ request: String) {
        var text = request
        if request.hasPrefix("big:"), let lines = Int(request.dropFirst(4)) {
            text = (1...lines).map { "Line \($0): the quick brown fox jumps over the lazy dog and keeps on running past the fence" }
                .joined(separator: "\n")
        }
        NotificationCenter.default.post(name: .loadTestSend, object: text)
        // Frames are only timed when nothing else is; a locked screen
        // never ends the last timing, and sending shouldn't wait on it.
        guard link == nil else { return }
        label = "send"
        scroll = nil
        scrolls = false
        gaps = []
        last = 0
        started = CACurrentMediaTime()
        link = window?.contentView?.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    private func snapshot(to path: String) {
        var view = window?.contentView
        if path.hasSuffix("-sidebar.png"), let root = view { view = Self.sidebarScroll(in: root)?.documentView }
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: Scrolling

    private func startScroll(_ label: String) {
        self.label = label
        let chat = label.hasPrefix("chat")
        guard let view = window?.contentView, let found = chat ? Self.chatScroll(in: view) : Self.sidebarScroll(in: view) else {
            return write("\(label)\tno \(chat ? "chat" : "sidebar") scroll view")
        }
        scroll = found
        scrolls = !label.contains("idle")
        position = 0
        direction = 1
        trips = 0
        gaps = []
        last = 0
        started = CACurrentMediaTime()
        if scrolls {
            found.contentView.scroll(to: .zero)
            found.reflectScrolledClipView(found.contentView)
        }
        link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// The tallest scroll view at the window's leading edge that can scroll.
    private static func sidebarScroll(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.frame.height > scroll.contentView.bounds.height + 50 {
                let frame = scroll.convert(scroll.bounds, to: nil)
                if frame.minX < 40 && frame.width < 450 { found.append(scroll) }
            }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.max { $0.frame.height < $1.frame.height }
    }

    /// The widest scroll view away from the window's leading edge that can scroll.
    private static func chatScroll(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.frame.height > scroll.contentView.bounds.height + 50 {
                let frame = scroll.convert(scroll.bounds, to: nil)
                if frame.minX >= 40 && frame.width >= 450 { found.append(scroll) }
            }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    @objc private func tick(_ link: CADisplayLink) {
        if let step {
            frame = link.duration > 0 ? link.duration : frame
            let now = CACurrentMediaTime()
            if last > 0 {
                let gap = (link.timestamp - last) * 1000
                gaps.append(gap)
                if gap > 12, lastStepAt > 0 { stalls.append(String(format: "%.0f:%.0f", (now - lastStepAt) * 1000, gap)) }
            }
            last = link.timestamp
            if stepsLeft > 0, now >= nextStep {
                if !stalls.isEmpty, stalls.last != "|" { stalls.append("|") }
                stepsLeft -= 1
                nextStep = now + stepEvery
                lastStepAt = now
                step()
                stepCosts.append((CACurrentMediaTime() - now) * 1000)
            } else if stepsLeft == 0, now >= nextStep + 1 {
                finish()
            }
            return
        }
        if label == "send" {
            frame = link.duration > 0 ? link.duration : frame
            if last > 0 { gaps.append((link.timestamp - last) * 1000) }
            last = link.timestamp
            if CACurrentMediaTime() - started > 2 { finish() }
            return
        }
        guard let scroll, let document = scroll.documentView else { return finish() }
        frame = link.duration > 0 ? link.duration : frame
        let step = last > 0 ? link.timestamp - last : frame
        if last > 0 { gaps.append(step * 1000) }
        last = link.timestamp
        guard scrolls else {
            if CACurrentMediaTime() - started > 4 { finish() }
            return
        }
        let bottom = max(0, document.frame.height - scroll.contentView.bounds.height)
        position += direction * speed * CGFloat(step)
        if position >= bottom { position = bottom; direction = -1; trips += 1 }
        if position <= 0, direction < 0 { position = 0; direction = 1; trips += 1 }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: position))
        scroll.reflectScrolledClipView(scroll.contentView)
        // A long chat would take minutes to cross four times.
        if trips >= 4 || CACurrentMediaTime() - started > 8 { finish() }
    }

    /// Writes frames, mean, percentiles and worst gap in ms, gaps longer
    /// than one and a half frames, and frames the screen showed twice.
    private func finish() {
        link?.invalidate()
        link = nil
        defer { scroll = nil }
        if step != nil {
            step = nil
            let costs = stepCosts.sorted()
            write(String(format: "%@ steps\tcount=%d\tavg=%.2f\tp50=%.2f\tmax=%.2f", label, costs.count,
                         costs.reduce(0, +) / Double(max(1, costs.count)), costs.isEmpty ? 0 : costs[costs.count / 2], costs.last ?? 0))
            write("\(label) long frames (ms after the step:ms long)\t" + stalls.joined(separator: " "))
        }
        let sorted = gaps.sorted()
        guard let worst = sorted.last else { return write("\(label)\tno frames") }
        let frameMS = frame * 1000
        let at = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] }
        let dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / frameMS).rounded()) - 1) }
        write(String(format: "%@\tframes=%d\tavg=%.2f\tp50=%.2f\tp95=%.2f\tp99=%.2f\tmax=%.2f\tslow=%d\tdropped=%d\tdocHeight=%.0f",
                     label, sorted.count, sorted.reduce(0, +) / Double(sorted.count), at(0.5), at(0.95), at(0.99), worst,
                     gaps.filter { $0 > frameMS * 1.5 }.count, dropped, scroll?.documentView?.frame.height ?? 0))
    }

    private func write(_ line: String) {
        NSLog("Bench: load test %@", line)
        let file = BenchPaths.support.appendingPathComponent("scroll-results.txt")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }
}
#endif

#if DEBUG
extension Notification.Name {
    /// A load test asking the open chat to send this text (the object).
    static let loadTestSend = Notification.Name("BenchLoadTestSend")
}
#endif
