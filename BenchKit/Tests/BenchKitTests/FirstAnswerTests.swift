import Dispatch
import Testing
@testable import BenchKit

@Suite("First answer")
struct FirstAnswerTests {
    /// What crashed the relay's ping: its handler ran twice.
    @Test func aSecondAnswerIsIgnored() async {
        let answered = await firstAnswer { (answer: @escaping @Sendable (Bool) -> Void) in
            answer(true)
            answer(false)
        }
        #expect(answered)
    }

    @Test func answersAtTheSameTimeResumeOnce() async {
        for _ in 0..<200 {
            let answer = await firstAnswer { (answer: @escaping @Sendable (Int) -> Void) in
                DispatchQueue.global().async {
                    DispatchQueue.concurrentPerform(iterations: 8) { answer($0) }
                }
            }
            #expect((0..<8).contains(answer))
        }
    }
}
