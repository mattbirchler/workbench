import SwiftUI

/// The one card: the theme's panel color, a hairline and the card radius.
/// Settings, Usage and the Overview draw their groups on it.
struct CardBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(UsagePanel.fill)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Fill.hairline))
    }
}

extension View {
    /// Sets this view on the app's card.
    func card() -> some View {
        background(CardBackground())
    }
}
