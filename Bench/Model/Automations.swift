import AppKit
import BenchKit
import Observation

/// How a run's agent stands, as the scheduler sees it.
enum AutomationSight: Equatable {
    /// Its tab is there but the agent hasn't taken the prompt yet.
    case starting
    case working
    /// It's asking you something.
    case waiting
    case stopped(said: String?)
    /// Its tab or worktree is gone.
    case gone
}

/// Your automations: prompts Workbench sends to an agent on a schedule,
/// and what became of each run. Saved in Workbench's folder.
///
/// Every half minute, and when the Mac wakes, each automation is asked
/// whether a time has passed since it was last looked at. One that's due
/// starts an ordinary agent (`AutomationRunner`), and the run is followed
/// until that agent stops. Nothing wakes a sleeping Mac, so a time missed
/// in its sleep runs when it wakes, once, however many were missed.
@Observable
final class Automations {
    /// Where a run's agent is.
    struct Started {
        var projectID: UUID
        var tabID: UUID?
        var branch: String?
    }

    struct Problem: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    private(set) var all: [Automation] = []
    /// Newest first.
    private(set) var runs: [AutomationRun] = []

    /// Starts a run's agent. Set by the app; tests set their own.
    @ObservationIgnored var start: ((Automation, _ due: Date) async throws -> Started)?
    /// How a run's agent stands now.
    @ObservationIgnored var look: ((AutomationRun) -> AutomationSight)?
    /// How much of the plan a run of this automation would draw on is
    /// used, 0 to 100, or nil when there's no plan to speak of.
    @ObservationIgnored var percentUsed: ((Automation) -> Double?)?
    /// Tells you something went wrong while you weren't looking: a title
    /// and a line under it.
    @ObservationIgnored var announce: ((String, String) -> Void)?
    /// Removes a finished run's worktree when it holds nothing: no
    /// changes, and no commits of its own. Says whether it did.
    @ObservationIgnored var tidy: ((AutomationRun) async -> Bool)?

    /// How long a run may sit without its agent taking the prompt before
    /// it's given up on: the agent's program is missing, or never started.
    static let startAllowance: TimeInterval = 300
    static let keptRuns = 300

    private struct Saved: Codable {
        var automations: [Automation]
        var runs: [AutomationRun]
    }

    private static let defaultFile = BenchPaths.support.appendingPathComponent("automations.json")
    private let file: URL
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var isTicking = false

    init(file: URL = Automations.defaultFile) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let saved = try? decoder.decode(Saved.self, from: data) {
            all = saved.automations
            runs = saved.runs
        } else {
            BenchPaths.setAside(file)
        }
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Saved(automations: all, runs: runs)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: The list

    func automation(_ id: UUID) -> Automation? { all.first { $0.id == id } }

    /// An automation's runs, newest first.
    func runs(of id: UUID) -> [AutomationRun] { runs.filter { $0.automationID == id } }

    func lastRun(of id: UUID) -> AutomationRun? { runs.first { $0.automationID == id } }

    /// Adds one. Its first run is the first time due from now.
    func add(_ automation: Automation, now: Date = .now) {
        var automation = automation
        automation.lastHandled = now
        all.append(automation)
        write()
    }

    /// Saves changes to one. A changed schedule counts from now, so the
    /// old schedule's missed time doesn't fire under the new one.
    func update(_ automation: Automation, now: Date = .now) {
        guard let index = all.firstIndex(where: { $0.id == automation.id }) else { return }
        var automation = automation
        // So does one that's being turned back on.
        if automation.schedule != all[index].schedule || (all[index].isPaused && !automation.isPaused) { automation.lastHandled = now }
        all[index] = automation
        write()
    }

    /// Adds an automation, or replaces the one with its id, as the sheet
    /// here and other devices do. Returns what's wrong with it, if anything.
    @discardableResult
    func save(_ automation: Automation, now: Date = .now) -> String? {
        var automation = automation
        automation.name = automation.name.trimmingCharacters(in: .whitespacesAndNewlines)
        automation.prompt = automation.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if automation.prompt.isEmpty { return "Say what the automation should do." }
        if automation.name.isEmpty { automation.name = Automation.suggestedName(from: automation.prompt) }
        if all.contains(where: { $0.id != automation.id && $0.name.caseInsensitiveCompare(automation.name) == .orderedSame }) {
            return "There's already an automation called “\(automation.name)”. Give this one another name."
        }
        if !automation.isPaused, automation.isPastLastDay(at: now) {
            return "That end date has already passed. Pick today or later."
        }
        if let existing = self.automation(automation.id) {
            // When it was made, and what it has already run, are this Mac's to say.
            automation.created = existing.created
            automation.lastHandled = existing.lastHandled
            if automation.isPaused != existing.isPaused || !automation.isPaused { automation.pausedReason = nil }
            update(automation, now: now)
        } else {
            automation.created = now
            automation.pausedReason = nil
            add(automation, now: now)
        }
        return nil
    }

    /// Pauses one, or starts it again (`Automation.setPaused`).
    func setPaused(_ paused: Bool, id: UUID, now: Date = .now) {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].isPaused != paused else { return }
        all[index].setPaused(paused, now: now)
        write()
    }

    /// Removes one and its history. Agents its runs started stay.
    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        runs.removeAll { $0.automationID == id }
        write()
    }

    // MARK: Running

    /// Looks at the clock: settles the runs whose agents have stopped,
    /// then starts whatever is due, then ends what's past its last day.
    func tick(now: Date = .now) async {
        guard !isTicking else { return }
        isTicking = true
        defer { isTicking = false }
        settle(now: now)
        for automation in all {
            guard let due = automation.due(at: now) else { continue }
            if let index = all.firstIndex(where: { $0.id == automation.id }) { all[index].lastHandled = now }
            write()
            let running = runs.contains { $0.automationID == automation.id && $0.state == .running }
            switch automation.decide(due: due, now: now, isRunning: running, percentUsed: percentUsed?(automation)) {
            case .run:
                await begin(automation, due: due, now: now)
            case .skip(let why):
                // Skipped at the time it was looked at, which is when you'd have seen it run.
                record(AutomationRun(automationID: automation.id, due: due, started: now, state: .skipped, note: why, ended: now))
            }
        }
        endFinished(now: now)
    }

    /// Switches off the ones whose last day is over. They stay in the
    /// list, to start again with a new one.
    private func endFinished(now: Date) {
        let over = all.indices.filter { !all[$0].isPaused && all[$0].isPastLastDay(at: now) }
        guard !over.isEmpty else { return }
        for index in over { all[index].setPaused(true, now: now) }
        write()
    }

    /// Runs one now, whatever its schedule says, and leaves the schedule
    /// as it was.
    @discardableResult
    func runNow(_ id: UUID, now: Date = .now) async -> AutomationRun? {
        guard let automation = automation(id) else { return nil }
        return await begin(automation, due: now, now: now)
    }

    @discardableResult
    private func begin(_ automation: Automation, due: Date, now: Date) async -> AutomationRun {
        // The run before this one, if it left nothing behind, makes way.
        if let last = runs.first(where: { $0.automationID == automation.id && $0.state != .skipped }),
           last.state == .finished, last.branch != nil, last.projectID != nil, await tidy?(last) == true {
            var cleared = last
            cleared.projectID = nil
            cleared.tabID = nil
            record(cleared)
        }
        var run = AutomationRun(automationID: automation.id, due: due, started: now)
        record(run)
        do {
            guard let start else { throw Problem(message: "Workbench isn't ready to start agents yet.") }
            let started = try await start(automation, due)
            run.projectID = started.projectID
            run.tabID = started.tabID
            run.branch = started.branch
        } catch {
            run.state = .failed
            run.note = error.localizedDescription
            run.ended = now
        }
        record(run)
        if run.state == .failed { pauseIfItKeepsFailing(automation.id) }
        return run
    }

    /// Pauses an automation whose last few runs all failed to start, so
    /// it doesn't go on failing every time unseen.
    private func pauseIfItKeepsFailing(_ id: UUID) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let name = all[index].name
        let why = lastRun(of: id)?.note ?? ""
        let recent = runs(of: id).filter { $0.state != .skipped }.prefix(Automation.failuresBeforePausing)
        guard recent.count == Automation.failuresBeforePausing, recent.allSatisfy({ $0.state == .failed }),
              !all[index].isPaused else {
            announce?("“\(name)” didn't start", why)
            return
        }
        all[index].isPaused = true
        all[index].pausedReason = "Paused after failing \(Automation.failuresBeforePausing) times in a row."
        write()
        announce?("“\(name)” is paused", "It failed \(Automation.failuresBeforePausing) times in a row. \(why)")
    }

    /// Adds a run, or replaces the one with its id.
    private func record(_ run: AutomationRun) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) {
            runs[index] = run
        } else {
            runs.insert(run, at: 0)
            if runs.count > Self.keptRuns { runs.removeLast(runs.count - Self.keptRuns) }
        }
        write()
    }

    /// Marks the runs whose agents have stopped as finished, with what
    /// each agent last said.
    private func settle(now: Date) {
        guard let look else { return }
        for run in runs where run.state == .running {
            var changed = run
            switch look(run) {
            case .starting:
                guard now.timeIntervalSince(run.started) > Self.startAllowance else { continue }
                changed.state = .failed
                changed.note = "The agent never started. Open its tab to see why."
                changed.ended = now
            case .working:
                changed.needsYou = false
            case .waiting:
                changed.needsYou = true
            case .stopped(let said):
                changed.state = .finished
                changed.needsYou = false
                changed.note = said.map(Self.shortened)
                changed.ended = now
            case .gone:
                changed.state = .finished
                changed.needsYou = false
                changed.note = "Its tab was closed before it finished."
                changed.ended = now
            }
            if changed != run { record(changed) }
            if changed.state == .failed { pauseIfItKeepsFailing(run.automationID) }
        }
    }

    /// The first few lines of what an agent said, for a row in a list.
    static func shortened(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 400 ? String(trimmed.prefix(400)) + "…" : trimmed
    }

    /// "today at 7:00 AM", "Monday at 3:00 AM", "Jan 4 at 7:00 AM".
    static func when(_ date: Date, now: Date = .now) -> String { AutomationWording.when(date, now: now) }

    /// Starts looking at the clock. The first look waits a few seconds,
    /// so tabs from before a restart are back before anything is judged.
    func begin() {
        guard timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickSoon() }
        }
        timer.tolerance = 5
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickSoon() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.tickSoon() }
    }

    private func tickSoon() {
        Task { await tick() }
    }
}

/// Starts an automation's run as an ordinary agent, and reads how it's
/// getting on.
enum AutomationRunner {
    static func start(_ automation: Automation, due: Date, store: AppStore, terminals: TerminalManager) async throws -> Automations.Started {
        guard let project = store.project(automation.projectID) else {
            throw Automations.Problem(message: "Its project is no longer in Workbench.")
        }
        if let wanted = automation.agent, !Agents.offered.contains(where: { $0.id == wanted }) {
            throw Automations.Problem(message: "Its agent, \(wanted.rawValue), isn't set up on this Mac.")
        }
        let prompt = automation.runPrompt
        switch automation.place {
        case .branch:
            let parent = store.project(store.rootID(of: project.id)) ?? project
            guard FileManager.default.fileExists(atPath: parent.url.appendingPathComponent(".git").path) else {
                throw Automations.Problem(message: "\(parent.name) isn't a git repository, so there's no branch to make. Have it run in the project folder instead.")
            }
            let branch = await Worktrees.unusedBranch(automation.branch(for: due), repo: parent.url)
            let base = await AgentLauncher.preferredBase(repo: parent.url)
            let id = try await AgentLauncher.start(parent: parent, branch: branch, base: base, prompt: prompt,
                                                   files: parent.setupFiles ?? Worktrees.suggestedSetupFiles(repo: parent.url),
                                                   command: parent.setupCommand, select: false, savesSetup: false,
                                                   store: store, terminals: terminals, agent: automation.agent,
                                                   model: automation.model, effort: automation.effort)
            Analytics.capture(.agentStarted, ["kind": "automation", "count": 1, "from_phone": false, "from_command": false,
                                              "agent": (automation.agent ?? Agents.standard.id).rawValue])
            return Automations.Started(projectID: id, tabID: store.project(id)?.tabs.first { $0.kind == .agent }?.id, branch: branch)
        case .folder:
            // A new tab in the project, behind whichever tab is in front.
            let front = project.selectedTabID
            guard let tab = store.addTab(.agent, to: project.id, prompt: prompt, title: automation.name, agent: automation.agent,
                                         model: automation.model, effort: automation.effort) else {
                throw Automations.Problem(message: "Couldn't open a tab in \(project.name).")
            }
            if let front { store.selectTab(front, in: project.id) }
            if let now = store.project(project.id) { _ = terminals.session(for: tab, in: now) }
            return Automations.Started(projectID: project.id, tabID: tab.id, branch: nil)
        }
    }

    /// Removes a finished run's worktree when nothing would be lost: its
    /// agent has stopped, you aren't looking at it, and it has no changes
    /// and no commits of its own. A pushed branch with commits stays: it
    /// may have a pull request open.
    static func tidy(_ run: AutomationRun, store: AppStore, terminals: TerminalManager, snapshots: CompanionSnapshots) async -> Bool {
        guard let projectID = run.projectID, let project = store.project(projectID), project.isWorktree,
              let branch = project.branch, !store.isOnScreen(projectID) else { return false }
        let busy = project.tabs.contains { tab in
            guard tab.kind == .agent, let live = CompanionSnapshots.session(for: tab, terminals: terminals) else { return false }
            return [.working, .remoteWorking, .waiting].contains(live.activity)
        }
        guard !busy, await !Worktrees.hasUncommittedChanges(project.url),
              let own = await GitClient(root: project.url).optionalString(
                  ["rev-list", "--count", "HEAD", "--not", "--exclude=refs/heads/\(branch)", "--branches",
                   "--exclude=refs/remotes/*/\(branch)", "--remotes"]),
              Int(own) == 0 else { return false }
        return (try? await snapshots.removeAgent(projectID: projectID)) == true
    }

    static func sight(of run: AutomationRun, store: AppStore, terminals: TerminalManager) -> AutomationSight {
        guard let projectID = run.projectID, let project = store.project(projectID), let tabID = run.tabID,
              let tab = project.tabs.first(where: { $0.id == tabID }) else { return .gone }
        guard let live = CompanionSnapshots.session(for: tab, terminals: terminals) else { return .starting }
        // Asking before it starts, like whether to trust a new folder.
        if terminals.startupPrompt(tabID: tabID) != nil { return .waiting }
        switch live.activity {
        case .working, .remoteWorking:
            return .working
        case .waiting, .attention:
            return .waiting
        case .idle, .done:
            // Idle with no stop since the run began is a tab still coming up.
            guard let stopped = live.stoppedAt, stopped >= run.started else { return .starting }
            let said = CompanionSnapshots.transcriptPath(tabID: tabID, terminals: terminals)
                .flatMap(AgentStateWatcher.lastAssistantMessage).map { MarkdownPlain.line($0, limit: 220) } ?? live.summary
            return .stopped(said: said)
        }
    }
}
