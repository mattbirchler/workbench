import SwiftUI

extension View {
    /// For a number that changes in place (a section's count, "3/7"): its
    /// digits roll to the new value rather than swapping in one frame.
    func rolls(with value: some Equatable) -> some View {
        contentTransition(.numericText())
            .animation(Theme.Motion.state, value: value)
    }

    /// For a word that changes in place ("Working" to "Done", the step
    /// under way): the old one fades into the new.
    func fades(with value: some Equatable) -> some View {
        contentTransition(.opacity)
            .animation(Theme.Motion.state, value: value)
    }
}
