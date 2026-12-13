import Foundation
import Synchronization

/// A knock on a Mac's door when it won't connect, to tell a Mac that's
/// awake with Workbench closed from one that's asleep or off the network.
nonisolated enum MacProbe {
    enum Answer: Sendable, Equatable {
        /// Workbench answered.
        case workbench
        /// The Mac answered, but nothing is behind the door: Workbench
        /// isn't open there.
        case macOnly
        case nothing
    }

    /// The address to knock on, for a Mac that's reached through
    /// Tailscale. Nil for one that's only on the home network or the
    /// relay, where there's no telling the two apart.
    static func address(host: String) -> URL? {
        guard host != "demo", !host.hasSuffix(".local-only.workbench") else { return nil }
        if host.hasPrefix("ws://") || host.hasPrefix("wss://") { return URL(string: host) }
        return URL(string: "wss://\(host)/ws")
    }

    /// Opens a WebSocket and pings it. Workbench's server only speaks
    /// WebSocket, so plain HTTP can't tell "Workbench is up" from "nothing
    /// is there": Tailscale Serve answers 502 to both.
    static func knock(_ url: URL) async -> Answer {
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        let slot = Mutex<CheckedContinuation<Answer, Never>?>(nil)
        let finish: @Sendable (Answer) -> Void = { answer in
            slot.withLock { continuation in
                continuation?.resume(returning: answer)
                continuation = nil
            }
        }
        let answer = await withCheckedContinuation { (continuation: CheckedContinuation<Answer, Never>) in
            slot.withLock { $0 = continuation }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { finish(.nothing) }
            task.sendPing { error in
                guard let error = error as NSError? else { return finish(.workbench) }
                // Serve answered, but had nothing to hand the connection to.
                finish(error.code == NSURLErrorBadServerResponse ? .macOnly : .nothing)
            }
        }
        task.cancel(with: .normalClosure, reason: nil)
        return answer
    }
}
