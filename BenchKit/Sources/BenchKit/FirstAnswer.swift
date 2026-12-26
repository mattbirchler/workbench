import Synchronization

/// Waits for the first answer from a callback that might be called more
/// than once, and ignores the rest. `URLSessionWebSocketTask.sendPing` is
/// one: crash reports show it calling its handler twice for one ping, and
/// resuming a continuation twice crashes the app.
func firstAnswer<Answer: Sendable>(_ start: (@escaping @Sendable (Answer) -> Void) -> Void) async -> Answer {
    await withCheckedContinuation { continuation in
        let waiting = Mutex<CheckedContinuation<Answer, Never>?>(continuation)
        start { answer in
            let first = waiting.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }
            first?.resume(returning: answer)
        }
    }
}
