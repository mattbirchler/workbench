import AppKit
import BenchKit
import SwiftUI

/// What the short, one-time animations share: a commit sealing the change
/// bar, a new agent branching off its project, and merged worktrees tucking
/// away. Each plays once and leaves nothing behind, so Full and Calm both
/// show them. Still, and the system's Reduce Motion, just switch.
@MainActor
enum Flourish {
    /// Nobody sees one while Workbench is in the background, and by the
    /// time they're back it's old news.
    static func plays(_ level: MotionLevel) -> Bool { level != .still && isInFront }

    static var isInFront: Bool {
        #if DEBUG
        // A test copy rarely gets to be the app in front.
        if ProcessInfo.processInfo.environment["BENCH_FLOURISH_SLOWDOWN"] != nil { return true }
        #endif
        return NSApp.isActive
    }

    static var slowdown: Double { FlourishPace.slowdown }
}
