import BenchKit
import Testing
@testable import Bench

/// The Changes panel's tree view: nested folders, single-child folders
/// sharing a row, and closed folders hiding what's inside.
@MainActor
struct ChangesTreeTests {
    private func change(_ path: String, _ additions: Int = 1, _ deletions: Int = 0) -> FileChange {
        FileChange(path: path, kind: .modified, additions: additions, deletions: deletions, section: .unstaged)
    }

    /// Each row as "  name" with two spaces per level, folders ending in "/".
    private func outline(_ rows: [ChangesTree.Row]) -> [String] {
        rows.map { row in
            let indent = String(repeating: "  ", count: row.depth)
            switch row.content {
            case .folder(let name, _, let count, _, _): return "\(indent)\(name)/ \(count)"
            case .file(let file): return "\(indent)\(file.fileName)"
            }
        }
    }

    @Test func nestsFoldersBeforeFiles() {
        let tree = ChangesTree([
            change("README.md"),
            change("Bench/Views/ChangesPanel.swift"),
            change("Bench/Views/FilesPanel.swift"),
            change("Bench/App.swift"),
            change("BenchKit/Sources/BenchKit/Changes.swift"),
        ])
        #expect(outline(tree.rows(collapsed: [])) == [
            "Bench/ 3",
            "  Views/ 2",
            "    ChangesPanel.swift",
            "    FilesPanel.swift",
            "  App.swift",
            "BenchKit/Sources/BenchKit/ 1",
            "  Changes.swift",
            "README.md",
        ])
    }

    @Test func closedFolderHidesItsContents() {
        let tree = ChangesTree([change("a/b/one.txt"), change("a/two.txt"), change("three.txt")])
        #expect(outline(tree.rows(collapsed: ["a"])) == ["a/ 2", "three.txt"])
        #expect(outline(tree.rows(collapsed: ["a/b"])) == ["a/ 2", "  b/ 1", "  two.txt", "three.txt"])
    }

    @Test func compactedFolderUsesItsFullPathAsKey() {
        let tree = ChangesTree([change("x/y/z/file.swift", 3, 2), change("x/y/z/other.swift", 1, 1)])
        let rows = tree.rows(collapsed: [])
        guard case .folder(let name, let path, let count, let additions, let deletions) = rows.first?.content else {
            Issue.record("Expected a folder first")
            return
        }
        #expect(name == "x/y/z")
        #expect(path == "x/y/z")
        #expect(count == 2)
        #expect(additions == 4)
        #expect(deletions == 3)
        #expect(outline(tree.rows(collapsed: ["x/y/z"])) == ["x/y/z/ 2"])
    }

    @Test func ordersLikeFinder() {
        let tree = ChangesTree([change("file10.txt"), change("File2.txt"), change("file1.txt")])
        #expect(outline(tree.rows(collapsed: [])) == ["file1.txt", "File2.txt", "file10.txt"])
    }
}
