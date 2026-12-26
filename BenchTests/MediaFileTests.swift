import AppKit
import BenchKit
import Foundation
import Testing
@testable import Bench

/// What a file tab shows as media, and how big it draws an image.
struct MediaFileTests {
    @Test func knowsMediaByExtension() {
        #expect(MediaKind(path: "clips/Demo.MP4") == .video)
        #expect(MediaKind(path: "run.webm") == .video)
        #expect(MediaKind(path: "chime.wav") == .audio)
        #expect(MediaKind(path: "/tmp/report.pdf") == .pdf)
        #expect(MediaKind(path: "icon.png") == nil)
    }

    @Test func typeScriptIsNotVideo() {
        #expect(MediaKind(path: "src/index.ts") == nil)
        #expect(MediaKind(path: "src/index.mts") == nil)
    }

    @Test func aBigImageShrinksToFit() {
        // 20 points clear on each side.
        #expect(ImageFit.scale(image: CGSize(width: 2000, height: 500), in: CGSize(width: 1040, height: 1040)) == 0.5)
        #expect(ImageFit.scale(image: CGSize(width: 500, height: 2000), in: CGSize(width: 1040, height: 1040)) == 0.5)
    }

    @Test func aSmallImageKeepsItsSizeButADrawingGrows() {
        let icon = CGSize(width: 100, height: 100), space = CGSize(width: 440, height: 640)
        #expect(ImageFit.scale(image: icon, in: space) == 1)
        #expect(ImageFit.scale(image: icon, in: space, enlarges: true) == 4)
    }

    @Test func doubleClickAlwaysZoomsIn() {
        #expect(ImageFit.zoomed(from: 0.25) == 1)
        #expect(ImageFit.zoomed(from: 1) == 2)
        #expect(ImageFit.zoomed(from: 4) == 8)
    }

    @Test func aMissingFileHasNoStamp() {
        #expect(FileStamp(URL(fileURLWithPath: "/nowhere/clip.mp4")) == nil)
    }

    @MainActor @Test func zoomingAndResizing() throws {
        let view = ZoomingImageScrollView()
        view.setFrameSize(NSSize(width: 540, height: 540))
        let image = NSImage(size: NSSize(width: 1000, height: 1000), flipped: false) { _ in true }
        view.show(image, enlarges: false)
        let picture = try #require(view.documentView)
        #expect(picture.frame.width == 500)
        // In the middle, with the same space on every side.
        #expect(view.contentView.bounds.origin == NSPoint(x: -20, y: -20))

        // Fitting follows the tab's size.
        view.setFrameSize(NSSize(width: 290, height: 540))
        #expect(picture.frame.width == 250)

        // Actual size, with the clicked spot staying put.
        view.setFrameSize(NSSize(width: 540, height: 540))
        let spot = NSPoint(x: 250, y: 250)
        let before = view.contentView.convert(spot, from: picture)
        view.toggle(around: spot)
        #expect(view.scale == 1)
        #expect(picture.frame.width == 1000)
        let after = view.contentView.convert(NSPoint(x: 500, y: 500), from: picture)
        #expect(abs((after.x - view.contentView.bounds.minX) - (before.x + 20)) < 1)

        // Zoomed, it keeps its size as the tab changes, until it's toggled back.
        view.setFrameSize(NSSize(width: 440, height: 440))
        #expect(picture.frame.width == 1000)
        view.toggle(around: spot)
        #expect(picture.frame.width == 400)
    }
}
