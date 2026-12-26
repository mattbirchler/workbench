import BenchKit
import Foundation
import Testing
@testable import Bench

/// Automations: starting what's due, following each run until its agent
/// stops, and keeping all of it across a relaunch.
@MainActor
struct AutomationsTests {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("automations-\(UUID().uuidString).json")
    private let project = UUID()
    private let created = Date(timeIntervalSince1970: 1_800_000_000)

    private func hourly(_ name: String = "Sweep") -> Automation {
        Automation(name: name, prompt: "Sweep up", projectID: project, schedule: AutomationSchedule(every: .hour))
    }

    /// A list whose runs "start" by being written down, and whose agents
    /// stand however `sights` says.
    private func automations() -> (Automations, started: () -> [String], sights: (AutomationSight) -> Void) {
        let automations = Automations(file: file)
        var started: [String] = []
        var sight = AutomationSight.working
        automations.start = { automation, _ in
            started.append(automation.name)
            return Automations.Started(projectID: UUID(), tabID: UUID(), branch: "auto/\(automation.name.lowercased())")
        }
        automations.look = { _ in sight }
        return (automations, { started }, { sight = $0 })
    }

    @Test func startsWhatIsDueAndOnlyOnce() async {
        let (automations, started, _) = automations()
        automations.add(hourly(), now: created)
        await automations.tick(now: created.addingTimeInterval(60))
        #expect(started().isEmpty)
        // Five hours on, as after a night asleep: one run, not five.
        let later = created.addingTimeInterval(5 * 3600)
        await automations.tick(now: later)
        await automations.tick(now: later.addingTimeInterval(30))
        #expect(started() == ["Sweep"])
        let run = automations.runs.first
        #expect(run?.state == .running)
        #expect(run?.branch == "auto/sweep")
        #expect(run?.lateBy != nil)
    }

    @Test func aPausedOneWaitsAndComingBackStartsFresh() async {
        let (automations, started, _) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        automations.setPaused(true, id: sweep.id)
        await automations.tick(now: created.addingTimeInterval(3 * 3600))
        #expect(started().isEmpty)
        // What was due while it was paused stays missed.
        let back = created.addingTimeInterval(3 * 3600 + 60)
        automations.setPaused(false, id: sweep.id, now: back)
        await automations.tick(now: back.addingTimeInterval(30))
        #expect(started().isEmpty)
        await automations.tick(now: back.addingTimeInterval(3600))
        #expect(started() == ["Sweep"])
    }

    @Test func followsARunUntilItsAgentStops() async {
        let (automations, _, sights) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        let now = created.addingTimeInterval(3600)
        await automations.tick(now: now)
        sights(.waiting)
        await automations.tick(now: now.addingTimeInterval(30))
        #expect(automations.lastRun(of: sweep.id)?.needsYou == true)
        #expect(automations.lastRun(of: sweep.id)?.state == .running)
        sights(.stopped(said: "Swept 3 files."))
        await automations.tick(now: now.addingTimeInterval(60))
        let run = automations.lastRun(of: sweep.id)
        #expect(run?.state == .finished)
        #expect(run?.needsYou == false)
        #expect(run?.note == "Swept 3 files.")
        #expect(run?.ended == now.addingTimeInterval(60))
    }

    @Test func anAgentThatNeverStartsFailsTheRunAfterAWhile() async {
        let (automations, _, sights) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        sights(.starting)
        let now = created.addingTimeInterval(3600)
        await automations.tick(now: now)
        await automations.tick(now: now.addingTimeInterval(60))
        #expect(automations.lastRun(of: sweep.id)?.state == .running)
        await automations.tick(now: now.addingTimeInterval(Automations.startAllowance + 30))
        #expect(automations.lastRun(of: sweep.id)?.state == .failed)
    }

    @Test func aRunThatCantStartSaysWhy() async {
        let (automations, _, _) = automations()
        automations.start = { _, _ in throw Automations.Problem(message: "Its project is no longer in Workbench.") }
        let sweep = hourly()
        automations.add(sweep, now: created)
        let run = await automations.runNow(sweep.id, now: created)
        #expect(run?.state == .failed)
        #expect(run?.note == "Its project is no longer in Workbench.")
    }

    @Test func runningOneNowLeavesItsScheduleAlone() async {
        let (automations, started, _) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        let next = automations.automation(sweep.id)?.nextRun()
        await automations.runNow(sweep.id, now: created.addingTimeInterval(120))
        #expect(started() == ["Sweep"])
        #expect(automations.automation(sweep.id)?.nextRun() == next)
    }

    @Test func aNewScheduleCountsFromNow() async {
        let (automations, started, _) = automations()
        var sweep = hourly()
        automations.add(sweep, now: created)
        // Hours pass unseen, then the schedule changes: the old one's
        // missed time doesn't fire under the new one.
        let later = created.addingTimeInterval(4 * 3600)
        sweep.schedule = AutomationSchedule(every: .hour, minute: 30)
        automations.update(sweep, now: later)
        await automations.tick(now: later.addingTimeInterval(10))
        #expect(started().isEmpty)
    }

    @Test func keepsEverythingAcrossARelaunch() async {
        let (automations, _, _) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        await automations.tick(now: created.addingTimeInterval(3600))
        let again = Automations(file: file)
        #expect(again.all.map(\.name) == ["Sweep"])
        #expect(again.runs.count == 1)
        #expect(again.runs.first?.automationID == sweep.id)
        again.remove(sweep.id)
        #expect(Automations(file: file).all.isEmpty)
        #expect(Automations(file: file).runs.isEmpty)
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: The safety rules

    @Test func skipsARunWhileTheLastIsStillGoing() async {
        let (automations, started, sights) = automations()
        let sweep = hourly()
        automations.add(sweep, now: created)
        await automations.tick(now: created.addingTimeInterval(3600))
        // Still working an hour on.
        await automations.tick(now: created.addingTimeInterval(2 * 3600))
        #expect(started() == ["Sweep"])
        #expect(automations.runs.first?.state == .skipped)
        #expect(automations.runs.first?.note == "Its last run was still going.")
        // Once it stops, the next one starts.
        sights(.stopped(said: "Done."))
        await automations.tick(now: created.addingTimeInterval(3 * 3600))
        #expect(started() == ["Sweep", "Sweep"])
    }

    @Test func skipsARunWhenThePlanIsNearlySpent() async {
        let (automations, started, _) = automations()
        var used = 85.0
        automations.percentUsed = { _ in used }
        automations.add(hourly(), now: created)
        await automations.tick(now: created.addingTimeInterval(3600))
        #expect(started().isEmpty)
        #expect(automations.runs.first?.state == .skipped)
        used = 20
        await automations.tick(now: created.addingTimeInterval(2 * 3600))
        #expect(started() == ["Sweep"])
    }

    @Test func runNowIgnoresTheRules() async {
        let (automations, started, _) = automations()
        automations.percentUsed = { _ in 99 }
        let sweep = hourly()
        automations.add(sweep, now: created)
        await automations.runNow(sweep.id, now: created.addingTimeInterval(60))
        #expect(started() == ["Sweep"])
    }

    @Test func pausesItselfAfterThreeFailuresAndSaysWhy() async {
        let automations = Automations(file: file)
        struct Broken: LocalizedError { var errorDescription: String? { "No such project." } }
        automations.start = { _, _ in throw Broken() }
        var told: [String] = []
        automations.announce = { title, _ in told.append(title) }
        let sweep = hourly()
        automations.add(sweep, now: created)
        for hour in 1...2 { await automations.tick(now: created.addingTimeInterval(Double(hour) * 3600)) }
        #expect(automations.automation(sweep.id)?.isPaused == false)
        await automations.tick(now: created.addingTimeInterval(3 * 3600))
        #expect(automations.automation(sweep.id)?.isPaused == true)
        #expect(automations.automation(sweep.id)?.pausedReason == "Paused after failing 3 times in a row.")
        #expect(told == ["“Sweep” didn't start", "“Sweep” didn't start", "“Sweep” is paused"])
        // Turning it back on clears the reason.
        automations.setPaused(false, id: sweep.id, now: created.addingTimeInterval(4 * 3600))
        #expect(automations.automation(sweep.id)?.pausedReason == nil)
    }

    @Test func clearsAwayTheLastRunWhenItLeftNothingBehind() async {
        let (automations, _, sights) = automations()
        var tidied: [UUID] = []
        var leftNothing = false
        automations.tidy = { run in
            tidied.append(run.id)
            return leftNothing
        }
        let sweep = hourly()
        automations.add(sweep, now: created)
        await automations.tick(now: created.addingTimeInterval(3600))
        sights(.stopped(said: "Nothing to do."))
        await automations.tick(now: created.addingTimeInterval(3660))
        let first = automations.runs[0]
        #expect(tidied.isEmpty)
        // The next run asks, and the first keeps its place when it has work in it.
        await automations.tick(now: created.addingTimeInterval(2 * 3600))
        #expect(tidied == [first.id])
        #expect(automations.runs.first { $0.id == first.id }?.projectID != nil)
        sights(.stopped(said: "Nothing to do."))
        await automations.tick(now: created.addingTimeInterval(2 * 3600 + 60))
        let second = automations.runs[0]
        leftNothing = true
        await automations.tick(now: created.addingTimeInterval(3 * 3600))
        #expect(tidied.last == second.id)
        let cleared = automations.runs.first { $0.id == second.id }
        #expect(cleared?.projectID == nil)
        #expect(cleared?.note == "Nothing to do.")
    }

    // MARK: The last day

    @Test func switchesItselfOffOnceItsLastDayIsOver() async {
        let (automations, started, _) = automations()
        var sweep = hourly()
        sweep.lastDay = CalendarDay(created)
        automations.add(sweep, now: created)
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: created))!
        await automations.tick(now: midnight.addingTimeInterval(-60))
        #expect(automations.automation(sweep.id)?.isPaused == false)
        let runs = started().count
        await automations.tick(now: midnight.addingTimeInterval(2 * 3600))
        #expect(started().count == runs)
        // Off, with its last day and history kept, and still off later.
        let ended = automations.automation(sweep.id)
        #expect(ended?.hasEnded(at: midnight) == true)
        #expect(ended?.lastDay == sweep.lastDay)
        #expect(ended?.pausedReason == nil)
        #expect(Automations(file: file).automation(sweep.id)?.isPaused == true)
        await automations.tick(now: midnight.addingTimeInterval(9 * 3600))
        #expect(started().count == runs)
    }

    @Test func anEndedOneStartsAgainWithANewLastDay() async {
        let (automations, started, _) = automations()
        var sweep = hourly()
        sweep.lastDay = CalendarDay(created)
        automations.add(sweep, now: created)
        let later = created.addingTimeInterval(10 * 86400)
        await automations.tick(now: later)
        var again = automations.automation(sweep.id)!
        #expect(again.isPaused)
        // Its prompt can change while it's off, but it can't come back on a day that's gone.
        again.prompt = "Sweep twice"
        #expect(automations.save(again, now: later) == nil)
        again.isPaused = false
        #expect(automations.save(again, now: later)?.contains("already passed") == true)
        again.lastDay = CalendarDay(later.addingTimeInterval(7 * 86400))
        #expect(automations.save(again, now: later) == nil)
        // What was due while it was off stays missed.
        let before = started().count
        await automations.tick(now: later.addingTimeInterval(1))
        #expect(started().count == before)
        await automations.tick(now: later.addingTimeInterval(3600))
        #expect(started().count == before + 1)
    }

    // MARK: Saving, from the sheet or another device

    @Test func savingChecksTheNameAndKeepsWhatThisMacKnows() async {
        let (automations, _, _) = automations()
        let sweep = hourly()
        #expect(automations.save(sweep, now: created) == nil)
        #expect(automations.save(hourly("sweep"), now: created)?.contains("already an automation") == true)
        var blank = hourly("Other")
        blank.prompt = "  "
        #expect(automations.save(blank, now: created) != nil)
        #expect(automations.all.count == 1)
        // Another device sends it back with its own idea of the dates.
        await automations.tick(now: created.addingTimeInterval(3600))
        var edited = sweep
        edited.prompt = "Sweep twice"
        edited.lastHandled = .distantPast
        edited.created = .distantPast
        #expect(automations.save(edited, now: created.addingTimeInterval(3700)) == nil)
        let saved = automations.automation(sweep.id)
        #expect(saved?.prompt == "Sweep twice")
        #expect(saved?.created == created)
        #expect(saved?.lastHandled == created.addingTimeInterval(3600))
    }

    @Test func aBlankNameIsTakenFromThePromptOnSaving() {
        let (automations, _, _) = automations()
        var unnamed = hourly("")
        unnamed.prompt = "Summarize the open pull requests and what needs me."
        #expect(automations.save(unnamed, now: created) == nil)
        #expect(automations.all.first?.name == "Summarize the open pull requests")
    }
}

/// The New Automation sheet: what's picked becomes a schedule, and an
/// automation opened for editing comes back as it was.
@MainActor
struct AutomationDraftTests {
    @Test func whatIsPickedBecomesASchedule() {
        var draft = AutomationDraft(projectID: UUID())
        #expect(draft.schedule == AutomationSchedule(every: .weekday, hour: 7))
        draft.often = .week
        draft.weekday = 6
        draft.hour = 18
        #expect(draft.schedule == AutomationSchedule(every: .week(weekday: 6), hour: 18))
        draft.often = .month
        draft.monthDay = 15
        #expect(draft.schedule == AutomationSchedule(every: .month(day: 15), hour: 18))
        draft.often = .hour
        draft.minute = 30
        #expect(draft.schedule == AutomationSchedule(every: .hour, minute: 30))
    }

    @Test func aRunsModelAndEffortGoToItsAgentAsFlags() {
        func typed(_ provider: any AgentProvider, model: String? = "opus", effort: EffortLevel? = .high) -> String {
            let tab = UUID()
            defer { AgentSessions.forget(tabID: tab) }
            return AgentSessions.launch(tabID: tab, folder: "/tmp", prompt: "x", provider: provider, model: model, effort: effort).input
        }
        #expect(typed(Agents.claude).contains(" --model 'opus' --effort high "))
        #expect(typed(Agents.codex).contains(#" -m 'opus' -c 'model_reasoning_effort="high"' "#))
        #expect(typed(Agents.antigravity).contains(" --model 'opus' --effort high "))
        // Only what was asked for: the rest is the agent's own.
        #expect(typed(Agents.claude, model: nil).contains(" --effort high "))
        #expect(!typed(Agents.claude, model: nil).contains("--model"))
        for agent in Agents.all {
            let plain = typed(agent, model: nil, effort: nil)
            #expect(!plain.contains("--model") && !plain.contains(" -m ") && !plain.contains("effort"))
        }
    }

    @Test func aTabKeepsItsModelUntilItsAgentStarts() throws {
        var tab = TabRecord(kind: .agent, initialPrompt: "Sweep up")
        tab.launchModel = "opus"
        tab.launchEffort = .max
        let back = try JSONDecoder().decode(TabRecord.self, from: JSONEncoder().encode(tab))
        #expect(back.launchModel == "opus")
        #expect(back.launchEffort == .max)
    }

    @Test func editingStartsFromWhatWasSaved() {
        for schedule in [AutomationSchedule(every: .hour, minute: 15), AutomationSchedule(every: .day, hour: 9, minute: 30),
                         AutomationSchedule(every: .weekday, hour: 7), AutomationSchedule(every: .week(weekday: 2), hour: 3),
                         AutomationSchedule(every: .month(day: 22), hour: 12)] {
            let saved = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), agent: AgentID(rawValue: "codex"),
                                   schedule: schedule, place: .folder)
            let draft = AutomationDraft(saved)
            #expect(draft.schedule == schedule)
            #expect(draft.place == .folder)
            #expect(draft.agent == saved.agent)
            #expect(draft.resolvedName == "Sweep")
        }
    }

    @Test func theSheetKeepsItsModelAndDropsOneTheAgentDoesntHave() {
        let saved = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), model: "opus", effort: .xhigh,
                               schedule: AutomationSchedule(every: .day, hour: 7))
        var draft = AutomationDraft(saved)
        #expect(draft.automation.model == "opus")
        #expect(draft.automation.effort == .xhigh)
        // Still Claude: nothing changes.
        draft.keepOnly(whatIsIn: .claude)
        #expect(draft.model == "opus" && draft.effort == .xhigh)
        // Another agent, with its own models and fewer effort levels.
        draft.keepOnly(whatIsIn: AgentCatalog(models: [ModelChoice(alias: "gpt", name: "GPT")], efforts: [.low, .high], quickCommands: [], features: []))
        #expect(draft.model == nil && draft.effort == nil)
        #expect(draft.automation.model == nil && draft.automation.effort == nil)
    }

    @Test func anEndedOneTurnsBackOnOnlyWithANewEndDate() {
        let past = CalendarDay(Date.now.addingTimeInterval(-5 * 86400))
        let saved = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 7),
                               lastDay: past, isPaused: true)
        // Changing something else leaves it off.
        var draft = AutomationDraft(saved)
        draft.prompt = "Sweep twice"
        #expect(!draft.restarts)
        #expect(draft.automation.isPaused)
        #expect(draft.automation.lastDay == past)
        // The switch opens it with a new date filled in.
        let again = AutomationDraft(restarting: saved).automation
        #expect(!again.isPaused)
        #expect(again.lastDay == AutomationDraft.monthFromNow)
        draft.lastDay = nil
        #expect(draft.restarts)
        // One you paused yourself stays paused, whatever its end date.
        var paused = saved
        paused.lastDay = nil
        var other = AutomationDraft(paused)
        other.lastDay = AutomationDraft.monthFromNow
        #expect(other.automation.isPaused)
    }

    @Test func aBlankNameComesFromThePrompt() {
        var draft = AutomationDraft(projectID: UUID())
        draft.prompt = "Summarize the open pull requests and what needs me."
        draft.name = "  "
        #expect(draft.resolvedName == "Summarize the open pull requests")
    }

    @Test func saysHowARunWent() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        var run = AutomationRun(automationID: UUID(), due: due, started: due.addingTimeInterval(10))
        #expect(AutomationWords.outcome(of: run) == "Running now")
        run.needsYou = true
        #expect(AutomationWords.outcome(of: run) == "Needs you")
        run.state = .finished
        run.note = "Opened #58.\nAll tests pass."
        #expect(AutomationWords.outcome(of: run) == "Opened #58.")
        run.state = .failed
        run.note = "Its project is no longer in Workbench."
        #expect(AutomationWords.outcome(of: run) == "Didn't start. Its project is no longer in Workbench.")
        let late = AutomationRun(automationID: UUID(), due: due, started: due.addingTimeInterval(72 * 60), state: .finished, note: "Done.")
        #expect(AutomationWords.outcome(of: late).hasPrefix("Ran 1h 12m late. Done."))
    }
}
