import SwiftUI

/// The pace of the short, one-time animations both apps share.
@MainActor
public enum FlourishPace {
    /// BENCH_FLOURISH_SLOWDOWN=<times> stretches them, to look at frames.
    public static let slowdown: Double = {
        #if DEBUG
        if let times = ProcessInfo.processInfo.environment["BENCH_FLOURISH_SLOWDOWN"].flatMap(Double.init) { return max(1, times) }
        #endif
        return 1
    }()
}

extension Animation {
    /// This, at a flourish's pace: as it is, unless a test slows them down.
    @MainActor public var flourish: Animation { speed(1 / FlourishPace.slowdown) }
}

/// How a commit plays: solid color crosses the bar's stripes, then the
/// counts under it settle and the commit joins the list.
@MainActor
public enum CommitSeal {
    public static let seconds = 0.24
    static var wipe: Animation { Animation.easeInOut(duration: seconds).flourish }
    public static var settle: Animation { Animation.smooth(duration: 0.22).flourish }
}

/// A commit's row settling into the list, from just above its place.
public struct CommitArrival: Transition {
    public init() {}

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(y: phase == .willAppear ? -8 : 0)
    }
}

/// The green that fades off a commit that has just been made.
public struct CommitWash: View {
    let color: Color
    @State private var isOver = false

    public init(color: Color) { self.color = color }

    public var body: some View {
        color
            .opacity(isOver ? 0 : 0.22)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(Animation.easeOut(duration: 0.5).flourish) { isOver = true }
            }
    }
}
