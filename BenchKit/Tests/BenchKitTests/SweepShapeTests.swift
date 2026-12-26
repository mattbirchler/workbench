import Foundation
import Testing
@testable import BenchKit

struct SweepShapeTests {
    @Test(arguments: [CGSize(width: 1400, height: 900), CGSize(width: 500, height: 1100), CGSize(width: 3000, height: 600)], [true, false])
    func theCircleEndsPastEveryCorner(size: CGSize, goingDark: Bool) {
        let shape = SweepShape(size: size, goingDark: goingDark)
        for x in [0, size.width] {
            for y in [0, size.height] {
                #expect(hypot(x - shape.center.x, y - shape.center.y) <= shape.radius * SweepShape.end + 0.001)
            }
        }
    }

    @Test func lightRisesAndDarkFalls() {
        let size = CGSize(width: 1000, height: 800)
        #expect(SweepShape(size: size, goingDark: false).center.y < 0)
        #expect(SweepShape(size: size, goingDark: true).center.y > size.height)
        // The iPhone counts down from the top.
        #expect(SweepShape(size: size, goingDark: false, topIsZero: true).center.y > size.height)
        #expect(SweepShape(size: size, goingDark: true, topIsZero: true).center.y < 0)
    }

    @Test(arguments: [0, 0.4, SweepShape.end])
    func stopsStayInOrder(edge: Double) {
        for stops in [SweepShape.maskStops(edge: edge), SweepShape.rimStops(edge: edge)] {
            #expect(stops == stops.sorted())
            #expect(stops.allSatisfy { (0...1).contains($0) })
        }
    }
}
