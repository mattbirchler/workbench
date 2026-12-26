import Foundation

extension Timer {
    /// How late a repeating timer may fire, as a share of its interval.
    /// A little slack lets macOS fire several apps' timers in one wakeup
    /// instead of waking the CPU for each, which saves energy.
    static let toleranceShare = 0.1

    /// A repeating timer on the current run loop, with tolerance set.
    static func repeating(every interval: TimeInterval, _ block: @escaping @Sendable (Timer) -> Void) -> Timer {
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true, block: block)
        timer.tolerance = interval * toleranceShare
        return timer
    }
}
