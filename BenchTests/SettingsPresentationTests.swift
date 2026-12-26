import AppKit
import BenchKit
import SwiftUI
import Testing
@testable import Bench

@MainActor
struct SettingsPresentationTests {
    @Test func fontMenusIncludeTheBundledFamilies() async {
        BundledFonts.register()
        let fonts = await FontCatalog.load()
        #expect(fonts.all.contains(ChatTypography.defaultTextFamily))
        #expect(fonts.monospaced.contains(ChatTypography.defaultCodeFamily))
        #expect(!fonts.monospaced.contains(ChatTypography.defaultTextFamily))
        #expect(!fonts.all.contains { $0.hasPrefix(".") })
        let monospaced = Set(fonts.monospaced)
        #expect(fonts.all.filter(monospaced.contains) == fonts.monospaced)
    }

    @Test func settingsRowStacksWhenSpaceIsTight() {
        func height(width: CGFloat) -> CGFloat {
            NSHostingView(rootView: SettingsRow(title: "Theme") {
                Color.clear.frame(width: 180, height: 24)
            }.frame(width: width)).fittingSize.height
        }
        #expect(height(width: 320) > height(width: 600))
    }

    @Test func switchContrastAcrossBuiltInThemes() {
        for theme in BuiltInTheme.all {
            let palette = CompanionPalette.settings(theme.terminalColors)
            var environment = EnvironmentValues()
            environment.colorScheme = theme.isDark ? .dark : .light
            func rgb(_ color: Color) -> TerminalColors.RGB {
                let resolved = color.resolve(in: environment)
                return .init(r: Double(resolved.red), g: Double(resolved.green), b: Double(resolved.blue))
            }
            let fill = rgb(palette.accent)
            #expect(fill.contrast(on: rgb(palette.surface)) >= 3, "Track in \(theme.name)")
            #expect(rgb(palette.onAccent).contrast(on: fill) >= 4.5, "Checkmark in \(theme.name)")
        }
    }

    /// AppKit snapshots used to lose the area behind the translucent
    /// button face when compositing the shadow, leaving white holes.
    @Test func secondaryButtonsPreserveAnOpaqueBackdrop() throws {
        let view = Button("Export…") {}
            .buttonStyle(.secondary)
            .frame(width: 140, height: 48)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 140, height: 48),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let pixel = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 3))
        #expect(pixel.alphaComponent > 0.99)
    }
}
