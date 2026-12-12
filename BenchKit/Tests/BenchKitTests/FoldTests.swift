#if canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import BenchKit

@MainActor
struct FoldTests {
    /// Multiple sibling views in a Fold stack one below the next rather
    /// than piling on top of each other.
    @Test func stacksMultipleChildrenVertically() {
        var frames: [Int: CGRect] = [:]
        let view = Fold(isOpen: true) {
            probe(id: 0, width: 120, height: 30) { frames[0] = $0 }
            probe(id: 1, width: 200, height: 40) { frames[1] = $0 }
            probe(id: 2, width: 80, height: 25) { frames[2] = $0 }
        }
        .coordinateSpace(name: "fold-test")
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        #expect(size == CGSize(width: 200, height: 95))
        #expect(frames[0]?.minY == 0)
        #expect(frames[0]?.height == 30)
        #expect(frames[1]?.minY == 30)
        #expect(frames[1]?.height == 40)
        #expect(frames[2]?.minY == 70)
        #expect(frames[2]?.height == 25)
    }

    @Test func collapsedFoldTakesNoHeight() {
        let view = Fold(isOpen: false) {
            Color.clear.frame(width: 120, height: 30)
            Color.clear.frame(width: 200, height: 40)
        }
        let host = NSHostingView(rootView: view)
        #expect(host.fittingSize.height == 0)
    }

    private func probe(id: Int, width: CGFloat, height: CGFloat, report: @escaping (CGRect) -> Void) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .background(
                GeometryReader { proxy in
                    Color.clear.onAppear { report(proxy.frame(in: .named("fold-test"))) }
                }
            )
    }
}
#endif
