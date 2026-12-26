import SwiftUI

extension View {
    /// Says while the pointer is held down on a row that acts on a tap
    /// rather than being a button, so the row can answer the press and not
    /// only the release. It only watches: the tap, a drag that starts on
    /// the row, and the buttons inside it all work as before.
    func onPressing(_ changed: @escaping (Bool) -> Void) -> some View {
        onLongPressGesture(minimumDuration: 600, maximumDistance: 12, perform: {}, onPressingChanged: changed)
    }

    /// The timing for a pressed fill: down at once, back up a little
    /// slower, like the app's buttons.
    func pressAnimation(_ isPressed: Bool) -> some View {
        animation(.easeOut(duration: isPressed ? 0.06 : 0.18), value: isPressed)
    }
}
