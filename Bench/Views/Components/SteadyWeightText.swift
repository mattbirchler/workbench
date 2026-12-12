import SwiftUI

/// Text that goes bolder when it's selected without getting wider: it
/// always takes the room of its heaviest weight, so the things beside it
/// (the next tab, a row's badges) never shift when the selection moves.
struct SteadyWeightText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    var heaviest: Font.Weight = .semibold

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text).font(.ui(size: size, weight: heaviest)).hidden()
            Text(text).font(.ui(size: size, weight: weight))
        }
    }
}
