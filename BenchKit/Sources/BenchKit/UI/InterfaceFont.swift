import Observation
import SwiftUI

/// The family the Mac app draws its own interface in, for the shared views
/// it uses outside a conversation (checklists, buttons, empty states). Set
/// by the app; nil, the system font, everywhere it isn't. Views that read
/// it in their body redraw when it changes.
@MainActor
@Observable
public final class InterfaceFont {
    public static let shared = InterfaceFont()

    public var family: String?

    private init() {}
}

extension Font {
    /// The interface font at exactly this size: the app's chosen family, or
    /// the system font when none is set.
    @MainActor
    public static func interface(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard let family = InterfaceFont.shared.family else { return .system(size: size, weight: weight) }
        return .custom(family, fixedSize: size).weight(weight)
    }
}
