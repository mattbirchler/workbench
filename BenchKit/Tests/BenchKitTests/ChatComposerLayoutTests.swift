import Testing
import Foundation
@testable import BenchKit

@Suite struct ChatComposerLayoutTests {
    @Test(arguments: [CGFloat(280), 310, 410, 540, 780])
    func keepsReadingRoom(height: CGFloat) {
        for panel in [CGFloat(0), 44, 214, 900] {
            let layout = ChatComposerLayout(height: height, lineHeight: 22, controls: 80,
                                            panelContent: panel, expanded: false)
            #expect(layout.lines >= 2)
            #expect(layout.panelHeight <= panel)
            #expect(layout.panelHeight + 80 + CGFloat(layout.lines) * 22 <= height - 66)
        }
    }

    @Test func shortWindowWithLargeText() {
        let layout = ChatComposerLayout(height: 165, lineHeight: 40, controls: 80,
                                        panelContent: 300, expanded: false)
        #expect(layout.lines == 1)
        #expect(layout.panelHeight == 45)
    }

    @Test func expandedUsesTheRestOfTheWindow() {
        let layout = ChatComposerLayout(height: 600, lineHeight: 22, controls: 80,
                                        panelContent: 68, expanded: true)
        #expect(layout.panelHeight == 68)
        #expect(layout.lines == 20)
    }
}
