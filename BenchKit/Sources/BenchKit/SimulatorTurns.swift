import Foundation

/// Whose turn it is to use simulators.
///
/// Each simulator takes gigabytes of memory and a good share of the
/// processor, so a few agents testing at once can bring a Mac to a halt.
/// Only so many agents get to use them at a time. The rest wait, and go
/// in the order they first asked.
///
/// A turn is an agent's, not a simulator's: whoever has it can run an
/// iPhone and an iPad side by side. Agents forget to say when they're
/// done, so a turn also ends by itself once it has gone unused.
///
/// This is only the bookkeeping. It's told the time and what each agent is
/// up to, so all of it can be tested.
public struct SimulatorTurns: Equatable, Sendable {
    /// What an agent is up to, for telling whether it's finished.
    public enum Activity: Equatable, Sendable {
        /// Its tab was closed, or the agent in it quit.
        case gone
        /// A build or a test run is going in its tab right now.
        case building
        /// In the middle of a turn, or waiting for an answer.
        case working
        /// It has said what it had to say and stopped.
        case resting
    }

    public struct Holder: Equatable, Sendable {
        public var tab: UUID
        public var since: Date
        public var lastUsed: Date
    }

    public struct Waiter: Equatable, Sendable {
        public var tab: UUID
        public var since: Date
        public var lastAsked: Date
    }

    /// How many agents can use simulators at once. Nil is as many as like.
    public var limit: Int?
    /// Longest turn first.
    public private(set) var holders: [Holder] = []
    /// In the order they'll go.
    public private(set) var waiters: [Waiter] = []

    public init(limit: Int? = 1) { self.limit = limit }

    /// How long a turn lasts unused while its agent works, with a
    /// simulator running. As long as one command can take in Claude Code.
    public static let workingGrace: TimeInterval = 600
    /// The same once the agent has stopped, or when no simulator is
    /// running. Long enough to think between commands.
    public static let restingGrace: TimeInterval = 120
    /// An agent asks every couple of seconds while it waits. One that
    /// hasn't for this long isn't waiting, and nobody waits behind it.
    static let askingWindow: TimeInterval = 15
    /// How long an agent that was turned away keeps its place.
    static let placeWindow: TimeInterval = 900

    /// Asks for a turn, or carries on with one. Returns whether it has it.
    /// An agent that's turned away is in line from then on.
    public mutating func ask(_ tab: UUID, at now: Date) -> Bool {
        if let index = holders.firstIndex(where: { $0.tab == tab }) {
            holders[index].lastUsed = now
            return true
        }
        let ahead = waiters.prefix { $0.tab != tab }.count { isAsking($0, at: now) }
        if let limit, holders.count + ahead >= limit {
            if let index = waiters.firstIndex(where: { $0.tab == tab }) {
                waiters[index].lastAsked = now
            } else {
                waiters.append(Waiter(tab: tab, since: now, lastAsked: now))
            }
            return false
        }
        waiters.removeAll { $0.tab == tab }
        holders.append(Holder(tab: tab, since: now, lastUsed: now))
        return true
    }

    /// Notes that whoever has a turn is still using it. Nothing for others.
    public mutating func use(_ tab: UUID, at now: Date) {
        if let index = holders.firstIndex(where: { $0.tab == tab }) { holders[index].lastUsed = now }
    }

    /// Gives up a turn, or a place in line. Returns the turn, if it had one.
    @discardableResult
    public mutating func finish(_ tab: UUID) -> Holder? {
        let turn = holders.first { $0.tab == tab }
        holders.removeAll { $0.tab == tab }
        waiters.removeAll { $0.tab == tab }
        return turn
    }

    /// Ends the turns that are over, and drops whoever stopped waiting.
    public mutating func tidy(at now: Date, anyRunning: Bool, activity: (UUID) -> Activity) {
        holders = holders.compactMap { holder in
            var holder = holder
            let grace: TimeInterval
            switch activity(holder.tab) {
            case .gone: return nil
            case .building:
                holder.lastUsed = now
                return holder
            case .working: grace = anyRunning ? Self.workingGrace : Self.restingGrace
            case .resting: grace = Self.restingGrace
            }
            return now.timeIntervalSince(holder.lastUsed) < grace ? holder : nil
        }
        waiters.removeAll { now.timeIntervalSince($0.lastAsked) > Self.placeWindow || activity($0.tab) == .gone }
    }

    /// How many agents go before this one.
    public func ahead(of tab: UUID, at now: Date) -> Int {
        waiters.prefix { $0.tab != tab }.count { isAsking($0, at: now) }
    }

    /// Whether an agent is waiting right now, not just remembered.
    public func isAsking(_ waiter: Waiter, at now: Date) -> Bool {
        now.timeIntervalSince(waiter.lastAsked) <= Self.askingWindow
    }
}
