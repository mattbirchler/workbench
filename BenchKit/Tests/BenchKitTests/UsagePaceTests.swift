import Foundation
import Testing
@testable import BenchKit

struct UsagePaceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A weekly limit `fraction` of the way through its window.
    private func week(_ percent: Double, through fraction: Double) -> PlanLimit {
        PlanLimit(id: "seven_day", name: "This week", shortName: "Week", percent: percent,
                  resetsAt: now.addingTimeInterval(PlanLimit.week * (1 - fraction)), window: PlanLimit.week)
    }

    private func level(_ limit: PlanLimit) -> UsageColor.Level { UsageColor.level(for: limit, at: now) }

    @Test func onPaceLateInTheWeekIsFine() {
        // 80% used, 90% through: you'd end near 89%.
        #expect(level(week(80, through: 0.9)) == .fine)
    }

    @Test func aLittleAheadIsWarm() {
        // 60% used halfway: you'd end at 120%.
        #expect(level(week(60, through: 0.5)) == .warm)
    }

    @Test func wellAheadIsHot() {
        // 70% a third of the way in: you'd end at 210%.
        #expect(level(week(70, through: 1.0 / 3)) == .hot)
    }

    @Test func boundaries() {
        // Exactly on pace stays fine, exactly 125% stays warm.
        #expect(level(week(50, through: 0.5)) == .fine)
        #expect(level(week(50.5, through: 0.5)) == .warm)
        #expect(level(week(62.5, through: 0.5)) == .warm)
        #expect(level(week(63, through: 0.5)) == .hot)
    }

    @Test func fullIsHotEvenOnPace() {
        #expect(level(week(100, through: 0.99)) == .hot)
        #expect(level(week(100, through: 0.01)) == .hot)
    }

    @Test func earlyInTheWindowStaysQuiet() {
        // 3% in the first hour of the week projects to over 500%.
        #expect(level(week(3, through: 1.0 / 168)) == .fine)
        #expect(level(week(19.9, through: 0.05)) == .fine)
        #expect(level(week(20, through: 0.05)) == .hot)
    }

    @Test func noTimeElapsedYet() {
        #expect(level(week(10, through: 0)) == .fine)
        #expect(level(week(30, through: 0)) == .hot)
    }

    @Test func noResetTimeFallsBackToFixedThresholds() {
        func unknown(_ percent: Double) -> PlanLimit {
            PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: percent, resetsAt: nil, window: PlanLimit.fiveHours)
        }
        #expect(level(unknown(49)) == .fine)
        #expect(level(unknown(50)) == .warm)
        #expect(level(unknown(80)) == .warm)
        #expect(level(unknown(81)) == .hot)
    }

    @Test func zeroWindowFallsBackToFixedThresholds() {
        let limit = PlanLimit(id: "x", name: "X", shortName: "X", percent: 60, resetsAt: now.addingTimeInterval(60), window: 0)
        #expect(level(limit) == .warm)
    }

    @Test func aWindowThatResetIsFine() {
        let limit = PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: 95,
                              resetsAt: now.addingTimeInterval(-60), window: PlanLimit.fiveHours)
        #expect(level(limit) == .fine)
    }

    @Test func fiveHourAndPerModelUseTheSameRule() {
        let fiveHour = PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: 60,
                                 resetsAt: now.addingTimeInterval(PlanLimit.fiveHours / 2), window: PlanLimit.fiveHours)
        #expect(level(fiveHour) == .warm)
        var model = week(30, through: 0.5)
        model.isPerModel = true
        #expect(level(model) == .fine)
    }

    @Test func budgetedSpendFollowsPace() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let mid = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        let onPace = PlanLimit.monthSpend(dollars: 400, budget: 1000, now: mid, calendar: calendar)
        #expect(UsageColor.level(for: onPace, at: mid) == .fine)
        let ahead = PlanLimit.monthSpend(dollars: 900, budget: 1000, now: mid, calendar: calendar)
        #expect(UsageColor.level(for: ahead, at: mid) == .hot)
        let unbudgeted = PlanLimit.monthSpend(dollars: 900, budget: nil, now: mid, calendar: calendar)
        #expect(UsageColor.level(for: unbudgeted, at: mid) == .fine)
    }

    @Test func fixedScaleByPercent() {
        #expect(UsageColor.level(for: 0) == .fine)
        #expect(UsageColor.level(for: 49.9) == .fine)
        #expect(UsageColor.level(for: 50) == .warm)
        #expect(UsageColor.level(for: 81) == .hot)
    }
}
