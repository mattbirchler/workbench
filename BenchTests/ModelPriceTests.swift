import Testing
@testable import Bench

/// Each model gets its own price, not an older one whose name it starts with.
struct ModelPriceTests {
    @Test(arguments: [
        ("claude-fable-5-2", 8.0, 40.0, 0.2),
        ("claude-fable-5-1", 10, 50, 0.25),
        ("claude-fable-5", 10, 50, 1),
        ("claude-opus-5-6", 4, 20, 0.2),
        ("claude-opus-5-5", 4, 20, 0.2),
        ("claude-opus-5", 5, 25, 0.5),
        ("claude-sonnet-5-6", 2, 10, 0.1),
        ("claude-sonnet-5-5", 2, 10, 0.1),
        ("claude-sonnet-5", 2, 10, 0.2),
    ])
    func price(model: String, input: Double, output: Double, cacheRead: Double) throws {
        let price = try #require(ModelPrice.price(for: model))
        #expect(price.input == input)
        #expect(price.output == output)
        #expect(price.cacheRead == cacheRead)
    }
}
