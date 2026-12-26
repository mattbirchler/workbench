import Foundation
import Testing
@testable import BenchKit

/// Automations: reading a schedule from what was typed, and working out
/// when it's next due.
struct AutomationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func readsHowOften() throws {
        #expect(try AutomationSchedule.parse(every: "day", at: "7:00") == AutomationSchedule(every: .day, hour: 7))
        #expect(try AutomationSchedule.parse(every: "Weekdays", at: "7:30pm") == AutomationSchedule(every: .weekday, hour: 19, minute: 30))
        #expect(try AutomationSchedule.parse(every: "monday", at: "3") == AutomationSchedule(every: .week(weekday: 2), hour: 3))
        #expect(try AutomationSchedule.parse(every: "fri", at: "18:00") == AutomationSchedule(every: .week(weekday: 6), hour: 18))
        #expect(try AutomationSchedule.parse(every: "Sundays", at: "12am") == AutomationSchedule(every: .week(weekday: 1), hour: 0))
        #expect(try AutomationSchedule.parse(every: "1st", at: "7 AM") == AutomationSchedule(every: .month(day: 1), hour: 7))
        #expect(try AutomationSchedule.parse(every: "month", at: "12pm") == AutomationSchedule(every: .month(day: 1), hour: 12))
        #expect(try AutomationSchedule.parse(every: "15", at: "9:05") == AutomationSchedule(every: .month(day: 15), hour: 9, minute: 5))
        #expect(try AutomationSchedule.parse(every: "hour", at: nil) == AutomationSchedule(every: .hour))
        #expect(try AutomationSchedule.parse(every: "hour", at: ":30") == AutomationSchedule(every: .hour, minute: 30))
    }

    @Test func refusesWhatItCantRead() {
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "fortnight", at: "7:00") }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "monster", at: "7:00") }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "day", at: nil) }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "day", at: "25:00") }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "day", at: "13pm") }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "31st", at: "7:00") }
        #expect(throws: AutomationSchedule.Problem.self) { try AutomationSchedule.parse(every: "hour", at: "75") }
    }

    @Test func findsTheNextTime() {
        // Thursday, December 17, 2026, at 10:00.
        let now = date(2026, 12, 17, 10)
        #expect(AutomationSchedule(every: .hour, minute: 30).next(after: now, calendar: calendar) == date(2026, 12, 17, 10, 30))
        #expect(AutomationSchedule(every: .day, hour: 7).next(after: now, calendar: calendar) == date(2026, 12, 18, 7))
        #expect(AutomationSchedule(every: .day, hour: 11).next(after: now, calendar: calendar) == date(2026, 12, 17, 11))
        #expect(AutomationSchedule(every: .week(weekday: 2), hour: 3).next(after: now, calendar: calendar) == date(2026, 12, 21, 3))
        #expect(AutomationSchedule(every: .month(day: 1), hour: 7).next(after: now, calendar: calendar) == date(2027, 1, 1, 7))
    }

    @Test func weekdaysSkipTheWeekend() {
        let schedule = AutomationSchedule(every: .weekday, hour: 7)
        // Friday morning, after its time: the next is Monday.
        #expect(schedule.next(after: date(2026, 12, 18, 8), calendar: calendar) == date(2026, 12, 21, 7))
        #expect(schedule.next(after: date(2026, 12, 19, 8), calendar: calendar) == date(2026, 12, 21, 7))
        #expect(schedule.next(after: date(2026, 12, 21, 6), calendar: calendar) == date(2026, 12, 21, 7))
    }

    @Test func aMissedTimeIsDueOnceHoweverManyWereMissed() {
        var automation = Automation(name: "Summary", prompt: "Summarize", projectID: UUID(),
                                    schedule: AutomationSchedule(every: .day, hour: 7), created: date(2026, 12, 14, 9))
        #expect(automation.due(at: date(2026, 12, 14, 23), calendar: calendar) == nil)
        // Three mornings later: the first missed time is the one that's due.
        let back = date(2026, 12, 17, 8, 12)
        #expect(automation.due(at: back, calendar: calendar) == date(2026, 12, 15, 7))
        automation.lastHandled = back
        #expect(automation.due(at: back.addingTimeInterval(60), calendar: calendar) == nil)
        #expect(automation.nextRun(calendar: calendar) == date(2026, 12, 18, 7))
    }

    @Test func pausedIsNeverDue() {
        var automation = Automation(name: "Summary", prompt: "Summarize", projectID: UUID(),
                                    schedule: AutomationSchedule(every: .hour), created: date(2026, 12, 14, 9))
        automation.isPaused = true
        #expect(automation.due(at: date(2026, 12, 17, 9), calendar: calendar) == nil)
        #expect(automation.nextRun(calendar: calendar) == nil)
    }

    // MARK: The last day

    @Test func runsThroughItsLastDayAndNoFurther() {
        // Thursday, December 17, 2026.
        var automation = Automation(name: "Summary", prompt: "Summarize", projectID: UUID(),
                                    schedule: AutomationSchedule(every: .day, hour: 7),
                                    lastDay: CalendarDay(year: 2026, month: 12, day: 18), created: date(2026, 12, 17, 9))
        #expect(automation.nextRun(calendar: calendar) == date(2026, 12, 18, 7))
        // Slept through it: still due the next morning, like any missed run.
        #expect(automation.due(at: date(2026, 12, 19, 1), calendar: calendar) == date(2026, 12, 18, 7))
        automation.lastHandled = date(2026, 12, 18, 7)
        #expect(automation.nextRun(calendar: calendar) == nil)
        #expect(automation.due(at: date(2026, 12, 25), calendar: calendar) == nil)
        #expect(!automation.isPastLastDay(at: date(2026, 12, 18, 23, 59), calendar: calendar))
        #expect(automation.isPastLastDay(at: date(2026, 12, 19), calendar: calendar))
    }

    @Test func startingAgainDropsALastDayThatIsOver() {
        var automation = Automation(name: "Summary", prompt: "Summarize", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 7),
                                    lastDay: CalendarDay(year: 2026, month: 12, day: 18), isPaused: true, created: date(2026, 12, 1))
        #expect(!automation.hasEnded(at: date(2026, 12, 18, 12), calendar: calendar))
        var early = automation
        early.setPaused(false, now: date(2026, 12, 17, 9), calendar: calendar)
        #expect(early.lastDay == automation.lastDay)
        #expect(automation.hasEnded(at: date(2026, 12, 20), calendar: calendar))
        automation.setPaused(false, now: date(2026, 12, 20, 9), calendar: calendar)
        #expect(automation.lastDay == nil)
        #expect(automation.nextRun(calendar: calendar) == date(2026, 12, 21, 7))
    }

    @Test func aDayIsWrittenAsADayAndNothingElseIsRead() throws {
        let day = try #require(CalendarDay("2026-12-31"))
        #expect(day == CalendarDay(year: 2026, month: 12, day: 31))
        #expect(String(decoding: try JSONEncoder().encode([day]), as: UTF8.self) == #"["2026-12-31"]"#)
        #expect(try JSONDecoder().decode([CalendarDay].self, from: Data(#"["2026-12-31"]"#.utf8)) == [day])
        #expect(CalendarDay("2027-01-01")! > day)
        for wrong in ["2026-02-30", "2026-13-01", "12-31", "12/31/2026", "26-12-31", "tomorrow", ""] {
            #expect(CalendarDay(wrong) == nil)
        }
    }

    @Test func saysWhenItEnds() {
        let now = Date.now
        func day(_ days: Int) -> CalendarDay { CalendarDay(now.addingTimeInterval(Double(days) * 86400)) }
        var automation = Automation(name: "Summary", prompt: "Summarize", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 7),
                                    lastDay: day(20), created: now)
        let ends = AutomationWording.day(day(20))
        #expect(AutomationWording.next(for: automation, hasRun: true, now: now).hasSuffix(". Ends after \(ends)"))
        automation.isPaused = true
        #expect(AutomationWording.next(for: automation, hasRun: true, now: now) == "Paused")
        automation.lastDay = day(-3)
        #expect(AutomationWording.next(for: automation, hasRun: true, now: now) == "Ended \(AutomationWording.day(day(-3)))")
        #expect(AutomationWording.day(day(0), now: now) == "today")
    }

    @Test func saysItsScheduleInWords() {
        let us = Locale(identifier: "en_US")
        #expect(AutomationSchedule(every: .hour, minute: 5).summary(calendar: calendar, locale: us) == "Every hour at :05")
        #expect(AutomationSchedule(every: .weekday, hour: 7).summary(calendar: calendar, locale: us).hasPrefix("Weekdays at 7:00"))
        #expect(AutomationSchedule(every: .week(weekday: 2), hour: 3).summary(calendar: calendar, locale: us).hasPrefix("Every Monday at 3:00"))
        #expect(AutomationSchedule(every: .month(day: 22), hour: 7).summary(calendar: calendar, locale: us).hasPrefix("The 22nd of the month at"))
        #expect(AutomationSchedule.ordinal(1) == "1st")
        #expect(AutomationSchedule.ordinal(3) == "3rd")
        #expect(AutomationSchedule.ordinal(11) == "11th")
        #expect(AutomationSchedule.ordinal(12) == "12th")
    }

    @Test func namesItselfAndItsBranches() {
        #expect(Automation.suggestedName(from: "Update the dependencies, run the tests, and open a PR.\nThen rest.") == "Update the dependencies, run the")
        #expect(Automation.suggestedName(from: "  ") == "Automation")
        let automation = Automation(name: "Morning PR summary!", prompt: "x", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 7))
        #expect(automation.branch(for: date(2026, 12, 17, 7), calendar: calendar) == "auto/morning-pr-summary-12-17")
        #expect(automation.runPrompt.hasPrefix("x\n\n(Workbench sent this on a schedule"))
    }

    @Test func itsModelAndEffortAreSavedAndPutIntoWords() throws {
        var automation = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), model: "opus", effort: .high,
                                    schedule: AutomationSchedule(every: .day, hour: 2))
        let back = try JSONDecoder().decode(Automation.self, from: JSONEncoder().encode(automation))
        #expect(back.model == "opus")
        #expect(back.effort == .high)
        #expect(automation.modelSummary(models: ModelChoice.all) == "Opus, High")
        #expect(automation.modelSummary() == "opus, High")
        automation.effort = nil
        #expect(automation.modelSummary(models: ModelChoice.all) == "Opus")
        automation.model = nil
        #expect(automation.modelSummary() == nil)
        automation.effort = .xhigh
        #expect(automation.modelSummary() == "Extra High effort")
    }

    @Test func aTypedModelOrEffortIsReadAsTheAgentNamesThem() {
        let claude = AgentCatalog.claude
        #expect(claude.model(named: "Opus") == "opus")
        #expect(claude.model(named: " sonnet ") == "sonnet")
        // A full name goes through as typed.
        #expect(claude.model(named: "claude-opus-5-5") == "claude-opus-5-5")
        #expect(claude.effort(named: "HIGH") == .high)
        #expect(claude.effort(named: "extra high") == .xhigh)
        #expect(claude.effort(named: "xhigh") == .xhigh)
        #expect(claude.effort(named: "enormous") == nil)
        let few = AgentCatalog(models: [], efforts: [.low, .high], quickCommands: [], features: [])
        #expect(few.effort(named: "max") == nil)
    }

    @Test func oneFromBeforeModelsUsesTheAgentsOwn() throws {
        let automation = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 2))
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(automation)) as? [String: Any])
        #expect(saved["model"] == nil && saved["effort"] == nil)
        // An effort level this version doesn't know is the agent's own, not a failure.
        saved["effort"] = "ludicrous"
        let back = try JSONDecoder().decode(Automation.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(back.model == nil && back.effort == nil)
    }

    @Test func aRunIsLateOnlyWhenItMatters() {
        let due = date(2026, 12, 17, 7)
        #expect(AutomationRun(automationID: UUID(), due: due, started: due.addingTimeInterval(40)).lateBy == nil)
        #expect(AutomationRun(automationID: UUID(), due: due, started: due.addingTimeInterval(4320)).lateBy == TimeInterval(4320))
    }

    // MARK: Whether a due run should start

    private var nightly: Automation {
        Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 2))
    }

    @Test func aRunOnTimeStarts() {
        let due = date(2026, 12, 17, 2)
        #expect(nightly.decide(due: due, now: due.addingTimeInterval(20), isRunning: false, percentUsed: 40) == .run)
        #expect(nightly.decide(due: due, now: due.addingTimeInterval(20), isRunning: false, percentUsed: nil) == .run)
    }

    @Test func aMissedTimeRunsOnWakingUnlessItIsTooLateOrToldToSkip() {
        let due = date(2026, 12, 17, 2)
        // Woke at 7: five hours late still runs.
        #expect(nightly.decide(due: due, now: date(2026, 12, 17, 7), isRunning: false, percentUsed: nil) == .run)
        // Woke at 9: the next run is nearer than the one it missed.
        guard case .skip(let why) = nightly.decide(due: due, now: date(2026, 12, 17, 9), isRunning: false, percentUsed: nil) else {
            Issue.record("A run 7 hours late should be skipped")
            return
        }
        #expect(why.contains("7h"))
        var strict = nightly
        strict.catchesUp = false
        #expect(strict.decide(due: due, now: date(2026, 12, 17, 2, 4), isRunning: false, percentUsed: nil) == .run)
        #expect(strict.decide(due: due, now: date(2026, 12, 17, 2, 30), isRunning: false, percentUsed: nil) != .run)
    }

    @Test func aRunWaitsItsTurnAndLeavesTheLastOfThePlanAlone() {
        let due = date(2026, 12, 17, 2)
        let now = due.addingTimeInterval(20)
        #expect(nightly.decide(due: due, now: now, isRunning: true, percentUsed: nil) == .skip("Its last run was still going."))
        #expect(nightly.decide(due: due, now: now, isRunning: false, percentUsed: 79.4) == .run)
        #expect(nightly.decide(due: due, now: now, isRunning: false, percentUsed: 91.6)
            == .skip("92% of your plan was used, and it stops at 80%."))
        var greedy = nightly
        greedy.usageLimit = nil
        #expect(greedy.decide(due: due, now: now, isRunning: false, percentUsed: 99) == .run)
    }

    @Test func anOlderFileGetsTheUsualRulesAndNoLimitStaysNoLimit() throws {
        let old = #"{"id":"4E0B1A50-6E57-4C1E-9D0A-2B0C6C1F3A11","name":"Sweep","prompt":"Sweep up","projectID":"8A6F0C2D-93B1-4E0E-8C35-0D7A6B7E4C22","schedule":{"every":{"day":{}},"hour":2,"minute":0},"place":"folder","isPaused":false,"created":0,"lastHandled":0}"#
        let read = try JSONDecoder().decode(Automation.self, from: Data(old.utf8))
        #expect(read.catchesUp)
        #expect(read.lastDay == nil)
        #expect(read.usageLimit == Automation.standardUsageLimit)
        var greedy = read
        greedy.usageLimit = nil
        greedy.pausedReason = "Paused after failing 3 times in a row."
        let back = try JSONDecoder().decode(Automation.self, from: JSONEncoder().encode(greedy))
        #expect(back.usageLimit == nil)
        #expect(back == greedy)
    }

    // MARK: For other devices

    @Test func otherDevicesGetTheLatestRunsOfEach() {
        let one = nightly, two = nightly
        let start = date(2026, 12, 1, 2)
        // Newest first, as they're kept.
        let runs = (0..<14).reversed().flatMap { day -> [AutomationRun] in
            let due = start.addingTimeInterval(Double(day) * 86400)
            return [AutomationRun(automationID: one.id, due: due, started: due, state: .finished)]
                + (day < 3 ? [AutomationRun(automationID: two.id, due: due, started: due, state: .finished)] : [])
        }
        let list = AutomationList.trimmed(automations: [one, two], runs: runs)
        #expect(list.runs(of: one.id).count == AutomationList.runsEach)
        #expect(list.runs(of: one.id).first?.due == start.addingTimeInterval(13 * 86400))
        #expect(list.runs(of: two.id).count == 3)
    }

    @Test func automationMessagesSurviveTheTrip() throws {
        // Dates cross in whole seconds.
        let due = date(2026, 12, 17, 2)
        var paused = Automation(name: "Sweep", prompt: "Sweep up", projectID: UUID(), schedule: AutomationSchedule(every: .day, hour: 2),
                                created: due)
        paused.isPaused = true
        paused.usageLimit = nil
        paused.lastDay = CalendarDay(year: 2026, month: 12, day: 31)
        let list = AutomationList(automations: [paused], runs: [AutomationRun(automationID: paused.id, due: due, started: due, note: "Done.")])
        let sent = try CompanionCoding.encoder.encode(ServerMessage.automations(list))
        guard case .automations(let got) = try CompanionCoding.decoder.decode(ServerMessage.self, from: sent) else {
            Issue.record("Not an automations message")
            return
        }
        #expect(got == list)
        let asked = try CompanionCoding.encoder.encode(ClientMessage.setAutomationPaused(id: paused.id, paused: false))
        guard case .setAutomationPaused(let id, let isPaused) = try CompanionCoding.decoder.decode(ClientMessage.self, from: asked) else {
            Issue.record("Not a pause message")
            return
        }
        #expect(id == paused.id && !isPaused)
    }
}
