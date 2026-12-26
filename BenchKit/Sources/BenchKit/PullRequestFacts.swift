import Foundation

/// What a pull request's diff says on its own, with no model to ask:
/// where the change is, what it did to the tests, and what it left
/// alone. These sit beside a `PullRequestBrief` as the things that are
/// simply true, so the brief's words don't have to carry them.
public struct PullRequestFacts: Equatable, Sendable {
    /// A folder's worth of the change, or its tests.
    public struct Area: Equatable, Identifiable, Sendable {
        public var name: String
        public var paths: [String]
        public var additions = 0
        public var deletions = 0
        public var id: String { name }
        /// Lines added and removed, for how much of the change is here.
        public var size: Int { additions + deletions }
    }

    /// Biggest first, then whatever was too small to name.
    public var areas: [Area] = []
    /// Tests the diff adds and takes away, counted by their declarations.
    public var testsAdded = 0
    public var testsRemoved = 0
    /// Test files it touches at all.
    public var testFiles = 0
    /// Package manifests and lockfiles it changes.
    public var dependencyFiles: [String] = []
    public var deletedFiles: [String] = []

    public static let testsArea = "Tests"
    public static let topLevel = "Top level"
    public static let elsewhere = "Elsewhere"

    public init(diff: ReviewDiff, areaLimit: Int = 4) {
        var tests = Area(name: Self.testsArea, paths: [])
        var code: [(folder: [Substring], file: ReviewFile)] = []
        for (index, file) in diff.files.enumerated() {
            if file.status == "D" { deletedFiles.append(file.path) }
            if Self.isDependencyFile(file.path) { dependencyFiles.append(file.path) }
            if Self.isTest(file.path) {
                testFiles += 1
                tests.paths.append(file.path)
                tests.additions += file.additions
                tests.deletions += file.deletions
                for line in diff.lines[diff.lineRange(ofFileAt: index)] where Self.declaresTest(line.text) {
                    if line.kind == .added { testsAdded += 1 }
                    if line.kind == .removed { testsRemoved += 1 }
                }
            } else if !PullRequestBrief.isNoise(file.path) {
                code.append((file.path.split(separator: "/").dropLast(), file))
            }
        }

        // The deepest folders that still make a short list. When one
        // level is a single folder and the next is too many, the next
        // it is, with the smallest of them gathered up below.
        let deepest = max(1, code.map(\.folder.count).max() ?? 1)
        func count(at depth: Int) -> Int { Set(code.map { $0.folder.prefix(depth).joined(separator: "/") }).count }
        var depth = (1...deepest).last { count(at: $0) <= areaLimit } ?? 1
        if count(at: depth) < 2, depth < deepest { depth += 1 }
        func key(_ folder: [Substring]) -> String { folder.prefix(depth).joined(separator: "/") }
        var byKey: [String: Area] = [:]
        for item in code {
            let name = key(item.folder)
            var area = byKey[name] ?? Area(name: name, paths: [])
            area.paths.append(item.file.path)
            area.additions += item.file.additions
            area.deletions += item.file.deletions
            byKey[name] = area
        }
        var found = byKey.values.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
        if found.count > areaLimit {
            var rest = Area(name: Self.elsewhere, paths: [])
            for area in found[(areaLimit - 1)...] {
                rest.paths += area.paths
                rest.additions += area.additions
                rest.deletions += area.deletions
            }
            found = Array(found[..<(areaLimit - 1)]) + [rest]
        }
        // Without the folders every one of them is inside.
        let named = found.filter { $0.name != Self.elsewhere }.map { $0.name.split(separator: "/") }
        var shared = 0
        if named.count > 1, let first = named.first {
            while shared < first.count - 1, named.allSatisfy({ $0.count > shared + 1 && $0[shared] == first[shared] }) { shared += 1 }
        }
        for index in found.indices where found[index].name != Self.elsewhere {
            let parts = found[index].name.split(separator: "/")
            found[index].name = parts.isEmpty ? Self.topLevel : parts.dropFirst(shared).joined(separator: "/")
        }
        if !tests.paths.isEmpty { found.append(tests) }
        // Biggest first, with the gathered-up rest after them.
        areas = found.filter { $0.name != Self.elsewhere }.sorted { $0.size > $1.size } + found.filter { $0.name == Self.elsewhere }
    }

    /// The area a file is in.
    public func area(of path: String) -> Area? {
        areas.first { $0.paths.contains { Self.same($0, path) } }
    }

    /// Whether two paths name one file, when one may be written from
    /// further up the tree than the other.
    public static func same(_ a: String, _ b: String) -> Bool {
        a == b || a.hasSuffix("/" + b) || b.hasSuffix("/" + a)
    }

    static func isTest(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/")
        guard let name = parts.last else { return false }
        if parts.dropLast().contains(where: { ["test", "tests", "__tests__", "spec", "specs"].contains($0) || $0.hasSuffix("tests") }) {
            return true
        }
        let stem = name.split(separator: ".").first ?? name
        return stem.hasSuffix("tests") || stem.hasSuffix("_test") || stem.hasPrefix("test_")
            || name.contains(".test.") || name.contains(".spec.") || name.contains("_spec.")
    }

    /// A line that starts a test, in the languages we're likely to meet.
    static func declaresTest(_ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("@Test") || line.hasPrefix("#[test]") || line.hasPrefix("def test_")
            || line.hasPrefix("func test") || line.hasPrefix("func Test") || line.contains(" func test")
            || line.hasPrefix("it(") || line.hasPrefix("test(") || line.hasPrefix("it.each") || line.hasPrefix("test.each")
    }

    static func isDependencyFile(_ path: String) -> Bool {
        let names: Set<String> = ["package.swift", "package.resolved", "package.json", "package-lock.json", "yarn.lock",
                                  "pnpm-lock.yaml", "bun.lock", "bun.lockb", "podfile", "podfile.lock", "cartfile",
                                  "cartfile.resolved", "gemfile", "gemfile.lock", "requirements.txt", "pyproject.toml",
                                  "poetry.lock", "uv.lock", "go.mod", "go.sum", "cargo.toml", "cargo.lock", "composer.json",
                                  "composer.lock", "build.gradle", "build.gradle.kts", "pom.xml"]
        return names.contains((path as NSString).lastPathComponent.lowercased())
    }
}
