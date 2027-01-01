import AppKit
import BenchKit
import Observation

/// Agents taking turns with simulators.
///
/// A hook asks before an agent runs a command that starts one (see
/// `AgentHookCommands.simulatorTurn`). With a turn free, the agent gets it
/// and never notices. Otherwise the command is held back, and the agent is
/// told to carry on with something else and run `bench simulator wait`.
///
/// Who goes next is worked out in `SimulatorTurns`. This feeds it what the
/// agents are up to. Turns aren't saved: after a restart, agents still at
/// it take a new one with their next command.
@Observable
final class SimulatorQueue {
    static let shared = SimulatorQueue()
    /// How many agents can use simulators at once. 0 is no limit.
    static let limitKey = "simulatorTurnLimit"
    static let standardLimit = 1
    static let choices = [1, 2, 3, 4, 0]

    static func name(_ limit: Int) -> String { limit == 0 ? "No limit" : "\(limit)" }

    private(set) var turns = SimulatorTurns()
    /// What an agent is called, or nil once its tab is closed.
    @ObservationIgnored var name: ((UUID) -> String?)?
    /// Whether an agent is working, resting or gone.
    @ObservationIgnored var activity: ((UUID) -> SimulatorTurns.Activity)?
    @ObservationIgnored private var lastLook = Date.distantPast
    @ObservationIgnored private var running: [Simulator] = []
    @ObservationIgnored private var building: Set<UUID> = []

    private init() {}

    private var limit: Int? {
        let saved = UserDefaults.standard.object(forKey: Self.limitKey) as? Int ?? Self.standardLimit
        return saved > 0 ? saved : nil
    }

    // MARK: What the hook and `bench simulator` ask

    /// Before an agent runs something. Returns why it can't, or nil to go ahead.
    func check(tab: UUID, event: String) async -> String? {
        guard let command = SimulatorCommand.inHookEvent(event), limit != nil else { return nil }
        guard command == .starts else {
            update { $0.use(tab, at: .now) }
            return nil
        }
        if await ask(tab) { return nil }
        return "Workbench held this command back: it starts a simulator, and other agents are using them. \(whoIsAhead(of: tab)) "
            + "This Mac can't run every agent's simulators at once, so agents take turns.\n"
            + "You're in line. Run `bench simulator wait`, in the background if you can: it finishes when it's your turn, and then "
            + "you can run this command again. Until then, do work that doesn't need a simulator. "
            + "Don't start one another way, and don't shut down one you didn't start."
    }

    /// Takes a turn if there's one to take.
    func ask(_ tab: UUID) async -> Bool {
        await refresh()
        var got = false
        update { got = $0.ask(tab, at: .now) }
        return got
    }

    func finish(_ tab: UUID) async -> SimulatorTurns.Holder? {
        await refresh(force: true)
        var turn: SimulatorTurns.Holder?
        update { turn = $0.finish(tab) }
        return turn
    }

    /// "Using them now: feat/login (Recipes) for 4m. 2 agents are ahead of you."
    func whoIsAhead(of tab: UUID) -> String {
        let now = Date()
        let names = turns.holders.map { "\(label($0.tab)) for \(Self.duration(since: $0.since, now: now))" }
        let ahead = turns.ahead(of: tab, at: now)
        var text = names.isEmpty ? "" : "Using them now: \(names.joined(separator: ", "))."
        if ahead > 0 { text += "\(text.isEmpty ? "" : " ")\(ahead == 1 ? "1 agent is" : "\(ahead) agents are") ahead of you." }
        return text
    }

    func label(_ tab: UUID) -> String { name?(tab) ?? "a closed tab" }

    /// "4m", or "<1m", since "just now" doesn't fit after "for".
    static func duration(since: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(since)
        return seconds < 60 ? "<1m" : Simulator.duration(seconds)
    }

    /// Whether anyone has a turn or is waiting for one. An agent has its
    /// turn while its tests are still building, before a simulator is up.
    var isBusy: Bool { turns.limit != nil && !(turns.holders.isEmpty && turns.waiters.isEmpty) }

    /// The simulators running as of the last look.
    var simulators: [Simulator] { running }

    // MARK: Keeping up

    /// Ends the turns that are over. Looking through the Mac's processes
    /// is quick, but several agents waiting each ask every few seconds,
    /// so they share a look.
    func refresh(force: Bool = false) async {
        if force || Date().timeIntervalSince(lastLook) > 1.5 {
            lastLook = .now
            let known = Dictionary(running.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            (running, building) = await Task.detached(priority: .utility) {
                (SimulatorScanner.scan(known: known), SimulatorScanner.tabsBuilding())
            }.value
        }
        update { turns in
            turns.tidy(at: .now, anyRunning: !running.isEmpty) { tab in
                let doing = activity?(tab) ?? .working
                return doing != .gone && building.contains(tab) ? .building : doing
            }
        }
    }

    /// Changes the turns, telling SwiftUI only when something did change.
    private func update(_ change: (inout SimulatorTurns) -> Void) {
        var next = turns
        next.limit = limit
        change(&next)
        if next != turns { turns = next }
    }
}

nonisolated extension SimulatorScanner {
    /// The tabs with an Xcode or Gradle build going in them, tests
    /// included. macOS hides which tab `xcodebuild` itself is from, but
    /// the agent that ran it is a few parents up and doesn't.
    static func tabsBuilding() -> Set<UUID> {
        var tabs: Set<UUID> = []
        for pid in allProcessIDs() {
            let name = processName(pid)
            if name == "java" {
                guard arguments(of: pid).contains(where: { $0.contains("GradleWrapperMain") || $0.contains("gradle-wrapper.jar") }) else { continue }
            } else if name != "xcodebuild" {
                continue
            }
            var current = pid
            for _ in 0..<12 where current > 1 {
                if let tab = ProcessDetails.read(current)?.tabID {
                    tabs.insert(tab)
                    break
                }
                guard let parent = details(of: current)?.pbi_ppid else { break }
                current = pid_t(parent)
            }
        }
        return tabs
    }
}
