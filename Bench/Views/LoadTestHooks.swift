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
/// - `activity-request`: a number of steps. Each one flips an agent tab in
///   a project that isn't selected between working and done, the way a
///   background agent's hooks do. Frame times go to `scroll-results.txt`
///   under the label `activity`.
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
        if let text = take("tab-request"), let index = Int(text), let store, let project = store.selectedProject,
           project.tabs.indices.contains(index) {
            store.selectTab(project.tabs[index].id, in: project.id)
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
