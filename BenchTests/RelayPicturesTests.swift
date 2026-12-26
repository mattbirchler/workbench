import AppKit
import BenchKit
import Foundation
import Testing
@testable import Bench

/// Pictures sent through the relay stay within its limit.
struct RelayPicturesTests {
    /// Random dots, which hardly compress at all.
    private func noise(_ side: Int) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                                   samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24))
        let pixels = try #require(bitmap.bitmapData)
        arc4random_buf(pixels, side * side * 3)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test func aSmallPictureGoesAsItIs() throws {
        let data = try noise(200)
        #expect(ImagePreviews.fitted(data) == data)
    }

    @Test func aBigPictureGoesAsASmallerCopy() throws {
        let data = try noise(1800)
        #expect(data.count > FilePart.relayLimit)
        let copy = try #require(ImagePreviews.fitted(data))
        #expect(copy.count <= FilePart.relayLimit)
        #expect(NSImage(data: copy) != nil)
    }

    @Test func somethingElseThatBigDoesNotGo() {
        #expect(ImagePreviews.fitted(Data(count: FilePart.relayLimit + 1)) == nil)
    }
}
