import Foundation

/// Files a tool writes rather than a person: test snapshots, lockfiles and
/// build output. One small edit can change thousands of lines in them, so
/// the Changes panel counts and lists them apart from the rest.
public enum GeneratedFiles {
    public enum Kind: Hashable, Sendable {
        case snapshot, lockfile, generated
    }

    /// What kind of tool-written file this is, going by its path. nil for
    /// anything a person is likely to have written.
    public static func kind(of path: String) -> Kind? {
        let parts = path.lowercased().split(separator: "/")
        guard let name = parts.last else { return nil }
        // Jest and Vitest, Swift's SnapshotTesting, Rust's insta, Python's syrupy.
        if parts.dropLast().contains("__snapshots__") || name.hasSuffix(".snap") || name.hasSuffix(".ambr") { return .snapshot }
        if lockfiles.contains(String(name)) { return .lockfile }
        return suffixes.contains { name.hasSuffix($0) } ? .generated : nil
    }

    private static let lockfiles: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "deno.lock",
        "package.resolved", "podfile.lock", "cargo.lock", "gemfile.lock", "composer.lock", "poetry.lock", "uv.lock",
        "go.sum",
    ]

    private static let suffixes = [".min.js", ".min.css", ".js.map", ".css.map", ".generated.swift", ".pb.swift", ".pb.go"]

    /// What to call these files together: "Snapshots" when that's all they
    /// are, and something broader for a mix.
    public static func title(for files: [FileChange]) -> String {
        let kinds = Set(files.map { kind(of: $0.path) ?? .generated })
        if kinds == [.snapshot] { return "Snapshots" }
        if kinds == [.lockfile] { return "Lockfiles" }
        return kinds.contains(.snapshot) ? "Snapshots & generated" : "Generated files"
    }

    /// The `linguist-generated` answers in `git check-attr -z` output, by
    /// path. This is how a repository's .gitattributes marks its own
    /// generated files, or says one of the above isn't. Files it doesn't
    /// mention are left out.
    public static func parseAttributes(_ data: Data) -> [String: Bool] {
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var result: [String: Bool] = [:]
        // Path, attribute, value, over and over.
        for start in stride(from: 0, to: fields.count - 2, by: 3) {
            switch fields[start + 2] {
            case "set", "true": result[fields[start]] = true
            case "unset", "false": result[fields[start]] = false
            default: break
            }
        }
        return result
    }
}

extension Array where Element == FileChange {
    /// The files people wrote and the ones tools did, each in the same order.
    public var splitByGenerated: (written: [FileChange], generated: [FileChange]) {
        (filter { !$0.isGenerated }, filter(\.isGenerated))
    }

    /// The line counts to show for these files: what people wrote, or
    /// everything when tools wrote every line.
    public var headline: ChangeTotals {
        ChangeTotals(self).headline(generated: ChangeTotals(filter(\.isGenerated)))
    }
}
