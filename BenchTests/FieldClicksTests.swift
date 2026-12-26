import Testing
@testable import Bench

@MainActor
struct FieldClicksTests {
    @Test func onlyACursorRightAfterAClickCountsAsYours() {
        let clicks = FieldClicks()
        #expect(!clicks.broughtCursor(at: 10))
        clicks.clicked(at: 10)
        #expect(clicks.broughtCursor(at: 10.2))
        // Later on it's the app moving the cursor, as when you switch tabs.
        #expect(!clicks.broughtCursor(at: 14))
    }
}
