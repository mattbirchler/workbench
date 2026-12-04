import Testing
@testable import BenchKit

struct ShortTokensTests {
    @Test(arguments: [
        (0, "0"),
        (999, "999"),
        (1000, "1k"),
        (84_200, "84k"),
        (999_499, "999k"),
        (999_500, "1.0M"),
        (999_999, "1.0M"),
        (1_000_000, "1.0M"),
        (1_260_000, "1.3M"),
    ])
    func formats(tokens: Int, expected: String) {
        #expect(shortTokens(tokens) == expected)
    }
}
