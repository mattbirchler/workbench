#if os(macOS)
import AppKit
import QuartzCore
import Testing
@testable import BenchKit

@MainActor
struct ChatMotionTests {
    /// Check the animations actually installed on the layers. A display
    /// link can tick at 120 Hz even with a 30 fps cap on a layer.
    @Test func chatEffectsFollowTheDisplayWhileSidebarPulsesStayLimited() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 320, height: 80)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LayerMotion.MotionView(frame: frame)
        window.contentView = view

        func animations(_ kind: LayerMotion.Kind, key: String) throws -> [CAAnimation] {
            view.update(kind: kind, cornerRadius: 12)
            view.layoutSubtreeIfNeeded()
            let layers = try #require(view.layer?.sublayers)
            let animations = layers.compactMap { $0.animation(forKey: key) }
            #expect(!animations.isEmpty)
            return animations
        }

        let border = try animations(.beam(.blue), key: "run")
        #expect(border.allSatisfy { $0.preferredFrameRateRange == .default })
        let chat = try animations(.pulse(.blue, dot: 8, ring: 16, ringTo: 16, opacity: 0.28, opacityTo: 0.12,
                                         period: 2.2, followsDisplay: true), key: "pulse")
        #expect(chat.first?.preferredFrameRateRange == .default)
        let sidebar = try animations(.pulse(.blue, dot: 8, ring: 8, ringTo: 16, opacity: 0.35, opacityTo: 0,
                                            period: 1.4), key: "pulse")
        #expect(sidebar.first?.preferredFrameRateRange.maximum == 30)
    }

    @Test func followOnlyGlidesForSmallGrowthAtTheSameWidth() {
        let old = CGSize(width: 320, height: 100)
        let next = CGSize(width: 320, height: 120)
        #expect(ReplyGrowth.shouldGlide(from: old, to: next))
        #expect(!ReplyGrowth.shouldGlide(from: nil, to: old))
        #expect(!ReplyGrowth.shouldGlide(from: old, to: nil))
        #expect(!ReplyGrowth.shouldGlide(from: next, to: old))
        #expect(!ReplyGrowth.shouldGlide(from: old, to: CGSize(width: 200, height: 120)))
        #expect(!ReplyGrowth.shouldGlide(from: old, to: CGSize(width: 320, height: 900)))
    }
}
#endif
