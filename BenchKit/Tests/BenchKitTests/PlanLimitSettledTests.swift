import Foundation
import Testing
@testable import BenchKit

/// Which of several readings of one plan limit is shown (BIR-719: the
/// 5-hour number read 99%, then 74%, then 100% a message later).
struct PlanLimitSettledTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A 5-hour limit that resets `hours` from now.
    private func fiveHour(_ percent: Double, resetsIn hours: Double = 2) -> PlanLimit {
        PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: percent,
                  resetsAt: now.addingTimeInterval(hours * 3600), window: PlanLimit.fiveHours)
    }

    private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    @Test func theSessionWhoseNumbersChangedLastWins() {
        // An idle session still says 74% from an hour ago. The busy one reached 99% a minute ago.
        let settled = PlanLimit.settled(sessions: [(fiveHour(99), ago(1)), (fiveHour(74), ago(60))], others: [])
        #expect(settled?.percent == 99)
    }

    @Test func aSessionThatSawTheNumberDropIsBelieved() {
        let settled = PlanLimit.settled(sessions: [(fiveHour(99), ago(30)), (fiveHour(12), ago(1))], others: [])
        #expect(settled?.percent == 12)
    }

    @Test func theAccountOnlyWinsWithMoreUsedInTheSameWindow() {
        let sessions = [(limit: fiveHour(40), changed: ago(5))]
        #expect(PlanLimit.settled(sessions: sessions, others: [fiveHour(39)])?.percent == 40)
        #expect(PlanLimit.settled(sessions: sessions, others: [fiveHour(46)])?.percent == 46)
    }

    @Test func aLaterWindowWinsWhateverItsNumber() {
        // Every session's numbers are from a window that has since reset.
        let sessions = [(limit: fiveHour(99, resetsIn: -1), changed: ago(90))]
        let settled = PlanLimit.settled(sessions: sessions, others: [fiveHour(3, resetsIn: 4.5)])
        #expect(settled?.percent == 3)
    }

    @Test func anEarlierWindowNeverWins() {
        let sessions = [(limit: fiveHour(3, resetsIn: 4.5), changed: ago(2))]
        let settled = PlanLimit.settled(sessions: sessions, others: [fiveHour(99, resetsIn: -1)])
        #expect(settled?.percent == 3)
    }

    @Test func resetTimesAFewSecondsApartAreOneWindow() {
        var account = fiveHour(41)
        account.resetsAt = account.resetsAt?.addingTimeInterval(-0.4)
        #expect(!account.supersedes(fiveHour(42)))
        #expect(account.supersedes(fiveHour(40)))
    }

    @Test func withNoSessionsTheOthersDecide() {
        #expect(PlanLimit.settled(sessions: [], others: [fiveHour(20), fiveHour(25)])?.percent == 25)
        #expect(PlanLimit.settled(sessions: [], others: []) == nil)
    }
}
