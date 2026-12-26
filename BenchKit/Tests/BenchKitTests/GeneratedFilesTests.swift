import Foundation
import Testing
@testable import BenchKit

private func change(_ path: String, _ additions: Int = 1, _ deletions: Int = 0, marked: Bool? = nil) -> FileChange {
    FileChange(path: path, kind: .modified, additions: additions, deletions: deletions, section: .unstaged, markedGenerated: marked)
}

@Test func knowsGeneratedFilesByPath() {
    for path in ["src/__snapshots__/App.test.tsx.snap", "Tests/__Snapshots__/ViewTests/home.1.png", "snapshots/a.snap"] {
        #expect(GeneratedFiles.kind(of: path) == .snapshot, "\(path)")
    }
    for path in ["package-lock.json", "web/yarn.lock", "App.xcodeproj/x/Package.resolved"] {
        #expect(GeneratedFiles.kind(of: path) == .lockfile, "\(path)")
    }
    #expect(GeneratedFiles.kind(of: "dist/app.min.js") == .generated)
    // People change these, and their diffs matter.
    for path in ["Snapshot.swift", "src/snapshots/store.ts", "Localizable.xcstrings", "App.xcodeproj/project.pbxproj",
                 "package.json", "levels/castle.map", ""] {
        #expect(GeneratedFiles.kind(of: path) == nil, "\(path)")
    }
}

@Test func pullRequestBriefsStillSkipXcodeFiles() {
    for path in ["Localizable.xcstrings", "App.xcodeproj/project.pbxproj", "a.snap", "app.js.map", "yarn.lock"] {
        #expect(PullRequestBrief.isNoise(path), "\(path)")
    }
}

@Test func repositoryMarksWinOverPaths() {
    #expect(change("api.ts", marked: true).isGenerated)
    #expect(!change("yarn.lock", marked: false).isGenerated)
    let output = ["a", "b", "c", "d", "e"].enumerated().map { index, path in
        "\(path)\0linguist-generated\0\(["set", "unset", "true", "false", "unspecified"][index])\0"
    }.joined()
    #expect(GeneratedFiles.parseAttributes(Data(output.utf8)) == ["a": true, "b": false, "c": true, "d": false])
    #expect(GeneratedFiles.parseAttributes(Data()).isEmpty)
}

@Test func titleNamesWhatIsThere() {
    #expect(GeneratedFiles.title(for: [change("a.snap")]) == "Snapshots")
    #expect(GeneratedFiles.title(for: [change("yarn.lock")]) == "Lockfiles")
    #expect(GeneratedFiles.title(for: [change("a.snap"), change("yarn.lock")]) == "Snapshots & generated")
    #expect(GeneratedFiles.title(for: [change("api.ts", marked: true), change("yarn.lock")]) == "Generated files")
}

@Test func headlineLeavesOutGeneratedLinesUnlessThatIsAll() {
    let snapshot = ChangesSnapshot(unstaged: [change("a.ts", 187, 3), change("a.snap", 4020)])
    #expect(snapshot.totals.headline(generated: snapshot.generatedTotals) == ChangeTotals(files: 1, additions: 187, deletions: 3))
    let only = ChangesSnapshot(unstaged: [change("a.snap", 4020)])
    #expect(only.totals.headline(generated: only.generatedTotals) == only.totals)
}

@Test func decodesFilesFromAnOlderMac() throws {
    let json = #"{"path":"a.snap","kind":"M","additions":1,"deletions":0,"isBinary":false,"section":"unstaged"}"#
    #expect(try JSONDecoder().decode(FileChange.self, from: Data(json.utf8)).isGenerated)
}

@Test func aListOfFilesLeadsWithWhatPeopleWrote() {
    #expect([change("a.ts", 11, 1), change("a.snap", 4020, 12)].headline == ChangeTotals(files: 1, additions: 11, deletions: 1))
    #expect([change("a.snap", 4020, 12)].headline == ChangeTotals(files: 1, additions: 4020, deletions: 12))
    #expect([FileChange]().headline == ChangeTotals(files: 0, additions: 0, deletions: 0))
}
