import BenchKit
import SwiftUI

extension Brand {
    /// The site's display face at a size given for the default text size,
    /// scaled to the size chosen in Settings › Appearance like `Font.ui`.
    @MainActor
    static func display(size: CGFloat, weight: CGFloat = 650) -> Font {
        displayFont(size: (size * InterfaceText.shared.scale).rounded(.toNearestOrEven), weight: weight)
    }

    /// The tracking that goes with `display(size:)`.
    @MainActor
    static func displayTracking(size: CGFloat) -> CGFloat {
        tracking(size: size * InterfaceText.shared.scale)
    }
}
