import AppKit
import BenchKit
import SwiftUI

/// How big the app's own text is: the sidebar, tabs, panels, Settings and
/// everything else outside a conversation. Chosen in Settings › Appearance.
/// The chat has a size of its own (`ChatTypography`), and the terminal uses
/// the Ghostty config.
@MainActor
@Observable
final class InterfaceText {
    static let shared = InterfaceText()
    static let scaleKey = "interfaceTextScale"

    enum Size: Double, CaseIterable, Identifiable {
        case smaller = 0.9
        case standard = 1
        case larger = 1.15
        case largest = 1.3

        var id: Double { rawValue }
        var title: String {
            switch self {
            case .smaller: "Smaller"
            case .standard: "Default"
            case .larger: "Larger"
            case .largest: "Largest"
            }
        }
    }

    static let fontKey = "interfaceFont"

    /// The website's body face, bundled with the app. The interface uses it
    /// until you pick another font, System included.
    static let defaultFamily = "Instrument Sans"

    var size: Size {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: Self.scaleKey) }
    }

    /// The chosen family, or nil for the system font. Saved as "" for the
    /// system font, so that choice isn't mistaken for never having chosen,
    /// which means `defaultFamily`.
    var family: String? {
        didSet {
            UserDefaults.standard.set(family ?? "", forKey: Self.fontKey)
            drawnFamily = Self.usable(family)
            InterfaceFont.shared.family = drawnFamily
        }
    }

    /// `family` when it can be drawn, worked out when it's set rather than
    /// for each of the hundreds of `Font.ui` calls in a pass.
    private(set) var drawnFamily: String?

    /// 1 is the usual size.
    var scale: CGFloat { size.rawValue }

    private init() {
        BundledFonts.register()
        let defaults = UserDefaults.standard
        let chosen: String? = switch defaults.string(forKey: Self.fontKey) {
        case nil: Self.defaultFamily
        case "": nil
        case let family: family
        }
        // Before `size`: once every property has a value, setting one runs
        // its didSet, which would save the default as if you'd chosen it.
        family = chosen
        let drawn = Self.usable(chosen)
        drawnFamily = drawn
        // The shared views BenchKit draws for the interface use it too.
        InterfaceFont.shared.family = drawn
        size = Size(rawValue: defaults.double(forKey: Self.scaleKey)) ?? .standard
    }

    /// The family, if it's installed. One that's been removed falls back to
    /// the system font without forgetting the choice.
    private static func usable(_ family: String?) -> String? {
        guard let family, NSFontManager.shared.availableMembers(ofFontFamily: family)?.isEmpty == false else { return nil }
        return family
    }
}

/// The fonts in the app's bundle, made usable by name in this process and
/// listed in the font menus beside the Mac's own.
@MainActor
enum BundledFonts {
    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        let plexMono = ["Regular", "Italic", "Medium", "MediumItalic", "SemiBold", "SemiBoldItalic", "Bold", "BoldItalic"]
            .map { "IBMPlexMono-\($0)" }
        for name in ["InstrumentSans", "InstrumentSans-Italic"] + plexMono {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Font {
    /// The interface font at a size given for the default text size, scaled
    /// to the size chosen in Settings › Appearance. Used in a view's body,
    /// the view redraws when either choice changes. A monospaced or rounded
    /// design is always the system's, since other families don't have one.
    static func ui(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        let text = InterfaceText.shared
        let size = (size * text.scale).rounded(.toNearestOrEven)
        if let family = text.drawnFamily, design == nil || design == .default {
            return .custom(family, fixedSize: size).weight(weight ?? .regular)
        }
        return .system(size: size, weight: weight, design: design)
    }
}
