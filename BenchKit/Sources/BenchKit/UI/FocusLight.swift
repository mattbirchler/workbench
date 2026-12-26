import SwiftUI

extension View {
    /// Runs a short light once around a message box as it takes the cursor:
    /// the quick version of the one that plays while an agent starts.
    ///
    /// `isOff` keeps it from playing, for when the starting light has the
    /// border or nothing should move. `plays` is asked as the cursor
    /// arrives, for a box that also gets it without anyone reaching for it.
    public func focusLight(isFocused: Bool, isOff: Bool, plays: @escaping () -> Bool = { true }, color: LoopColor, sendInset: CGFloat, cornerRadius: CGFloat) -> some View {
        modifier(FocusLight(isFocused: isFocused, isOff: isOff, playsNow: plays, color: color, sendInset: sendInset, cornerRadius: cornerRadius))
    }
}

/// When the cursor arriving counts as coming to the box.
struct FocusArrival {
    /// A box can lose the cursor and take it straight back, as the iPhone's
    /// does when Return on a hardware keyboard sends. You never left.
    static let blink: TimeInterval = 0.4
    private var left: Date?

    /// Takes a change of focus, and says whether the light should play.
    mutating func changed(to isFocused: Bool, at now: Date = .now) -> Bool {
        guard isFocused else {
            left = now
            return false
        }
        return left.map { now.timeIntervalSince($0) > Self.blink } ?? true
    }
}

private struct FocusLight: ViewModifier {
    let isFocused: Bool
    let isOff: Bool
    let playsNow: () -> Bool
    let color: LoopColor
    let sendInset: CGFloat
    let cornerRadius: CGFloat
    @State private var arrival = FocusArrival()
    @State private var plays = 0
    @State private var isPlaying = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPlaying, !isOff {
                    StartingLoop(focus: color, sendInset: sendInset, cornerRadius: cornerRadius)
                        .id(plays)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity.animation(.easeOut(duration: 0.15)))
                }
            }
            .onChange(of: isFocused) { _, isFocused in
                let arrived = arrival.changed(to: isFocused)
                if arrived, !isOff, playsNow() {
                    plays += 1
                    isPlaying = true
                }
            }
            // The starting light took over, so there's nothing to come back to.
            .onChange(of: isOff) { _, isOff in
                if isOff { isPlaying = false }
            }
            .task(id: plays) {
                guard isPlaying else { return }
                try? await Task.sleep(for: .seconds(StartingLoop.Pace.focus.ending))
                if !Task.isCancelled { isPlaying = false }
            }
    }
}
