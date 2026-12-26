import Testing
@testable import Bench

struct UsageFormatTests {
    @Test(arguments: [
        (999, "999"),
        (270_000, "270K"),
        (999_499, "999K"),
        (999_500, "1.0M"),
        (9_949_999, "9.9M"),
        (9_950_000, "10M"),
        (40_000_000, "40M"),
        (999_499_999, "999M"),
        (999_500_000, "1.0B"),
        (8_400_000_000, "8.4B"),
    ])
    func formatsTokens(value: Int, expected: String) {
        #expect(UsageFormat.tokens(value) == expected)
    }
}
