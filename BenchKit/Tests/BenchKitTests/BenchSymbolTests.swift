#if canImport(AppKit)
import AppKit
@testable import BenchKit
import Testing

struct BenchSymbolTests {
    /// Every MingCute icon the table names is in the compiled catalog. A
    /// missing one would quietly fall back to the SF Symbol.
    @Test func everyMappedIconIsInTheCatalog() {
        let missing = BenchSymbol.assetNames.filter { Bundle.module.image(forResource: $0) == nil }
        #expect(Bundle.module.image(forResource: "mingcute.not-an-icon") == nil)
        #expect(missing.isEmpty, "not in MingCute.xcassets: \(missing.sorted()); run scripts/mingcute-symbols.py")
    }

    /// System controls stay SF Symbols.
    @Test func controlsKeepSFSymbols() {
        for name in ["chevron.right", "xmark", "checkmark", "plus", "chevron.up.chevron.down"] {
            #expect(BenchSymbol.assetName(for: name) == nil)
        }
        #expect(BenchSymbol.assetName(for: "arrow.triangle.branch") == "mingcute.git-branch-line")
    }
}
#endif
