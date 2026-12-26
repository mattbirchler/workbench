#if canImport(AppKit)
import AppKit
@testable import BenchKit
import SwiftUI
import Testing

@MainActor struct IconMotionTests {
    /// Every icon that moves in pieces uses all of its pieces, by their
    /// names, and is in the catalog. A missing one would leave a hole.
    @Test func motionsUseEveryPiece() {
        for (symbol, motion) in IconMotion.table {
            let parts = motion.layers.compactMap(\.part)
            guard !parts.isEmpty else { continue }
            let icon = BenchSymbol.mingCute[symbol] ?? ""
            #expect(Set(parts) == Set(IconMotion.pieceNames[icon] ?? []) && parts.count == motion.layers.count, "\(symbol)")
            #expect(Bundle.module.image(forResource: "mingcute.\(icon).pieces") != nil,
                    "\(symbol) isn't in PARTS in scripts/mingcute-symbols.py")
        }
    }

    /// At rest the pieces add up to the icon they were cut from: the same
    /// size, and the same ink but for the lid's joint.
    @Test(arguments: [11.0, 13, 14, 40]) func piecesAtRestLookLikeTheIcon(size: Double) throws {
        for symbol in IconMotion.table.keys.sorted() {
            let whole = try pixels(Image(benchSymbol: symbol), size: size)
            let moving = try pixels(MovingIcon(symbol: symbol, play: IconPlay()), size: size)
            #expect(whole.width == moving.width && whole.height == moving.height, "\(symbol) changed size")
            guard whole.alpha.count == moving.alpha.count else { continue }
            let off = strays(from: whole.alpha, to: moving.alpha, width: whole.width)
                + strays(from: moving.alpha, to: whole.alpha, width: whole.width)
            #expect(off == 0, "\(symbol) draws differently in pieces at \(size) points: \(off) pixels")
        }
    }

    /// Pieces draw in the style the icon was given, faded ones included.
    @Test func piecesKeepTheIconsStyle() throws {
        for style in [AnyShapeStyle(.secondary), AnyShapeStyle(.tertiary), AnyShapeStyle(.black.opacity(0.4))] {
            for symbol in ["trash", "clock", "terminal"] {
                let whole = try ink(pixels(Image(benchSymbol: symbol).foregroundStyle(style), size: 40).alpha)
                let moving = try ink(pixels(MovingIcon(symbol: symbol, play: IconPlay()).foregroundStyle(style), size: 40).alpha)
                #expect(abs(whole - moving) < whole * 0.02, "\(symbol): \(whole) became \(moving)")
            }
        }
    }

    /// A swing starts and ends at rest, so an icon never settles askew.
    @Test func swingsEndWhereTheyBegan() {
        for cycles in [0.5, 1.5, 2] {
            for plays in [0.0, 1, 7] { #expect(abs(SwingEffect.amount(at: plays, cycles: cycles)) < 1e-9) }
            #expect(abs(SwingEffect.amount(at: 0.9999, cycles: cycles)) < 0.01)
        }
        #expect(abs(SwingEffect.amount(at: 3.5, cycles: 0.5) - 1) < 1e-9)
    }

    private func ink(_ alpha: [UInt8]) -> Double { alpha.reduce(0) { $0 + Double($1) } }

    /// Solid pixels in one drawing with nothing solid touching them in the
    /// other.
    private func strays(from a: [UInt8], to b: [UInt8], width: Int) -> Int {
        let near = (-1...1).flatMap { y in (-1...1).map { x in y * width + x } }
        return a.indices.filter { index in
            a[index] > 200 && !near.contains { b.indices.contains(index + $0) && b[index + $0] > 120 }
        }.count
    }

    private func pixels(_ icon: some View, size: Double) throws -> (width: Int, height: Int, alpha: [UInt8]) {
        let renderer = ImageRenderer(content: icon.font(.system(size: size)).foregroundStyle(.black).padding(8))
        renderer.scale = 4
        let image = try #require(renderer.cgImage)
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (image.width, image.height, stride(from: 3, to: data.count, by: 4).map { data[$0] })
    }
}
#endif
