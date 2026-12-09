import BenchKit
import Foundation

/// How the Changes panel lists files: under a header per folder, or as a
/// tree of folders you can open and close.
enum ChangesListStyle: String {
    case list, tree

    static let key = "changesListStyle"
}

/// A section's changed files as nested folders. A folder whose only child
/// is another folder shares its row with it ("Bench/Views"), so deep paths
/// don't stair-step across a narrow panel.
struct ChangesTree {
    struct Row: Identifiable {
        enum Content {
            /// `path` is the folder's full path, which is also its key for
            /// opening and closing. `fileCount` counts every file under it.
            case folder(name: String, path: String, fileCount: Int, additions: Int, deletions: Int)
            case file(FileChange)
        }

        let content: Content
        let depth: Int

        var id: String {
            switch content {
            case .folder(_, let path, _, _, _): "folder:\(path)"
            case .file(let file): file.id
            }
        }
    }

    private final class Node {
        var folders: [String: Node] = [:]
        var files: [FileChange] = []
    }

    private let root = Node()

    init(_ files: [FileChange]) {
        for file in files {
            var node = root
            for part in file.path.split(separator: "/").dropLast() {
                let name = String(part)
                if let next = node.folders[name] {
                    node = next
                } else {
                    let next = Node()
                    node.folders[name] = next
                    node = next
                }
            }
            node.files.append(file)
        }
    }

    /// The rows to show, folders before files and each alphabetical, with
    /// nothing listed under a folder whose path is in `collapsed`.
    func rows(collapsed: Set<String>) -> [Row] {
        var rows: [Row] = []
        append(root, path: "", depth: 0, collapsed: collapsed, to: &rows)
        return rows
    }

    private func append(_ node: Node, path: String, depth: Int, collapsed: Set<String>, to rows: inout [Row]) {
        for name in node.folders.keys.sorted(by: Self.order) {
            var folder = node.folders[name]!
            var label = name
            var fullPath = path.isEmpty ? name : "\(path)/\(name)"
            // "Bench" holding only "Views" becomes one "Bench/Views" row.
            while folder.files.isEmpty, folder.folders.count == 1, let (child, next) = folder.folders.first {
                label += "/\(child)"
                fullPath += "/\(child)"
                folder = next
            }
            let files = Self.allFiles(in: folder)
            rows.append(Row(content: .folder(name: label, path: fullPath, fileCount: files.count,
                                             additions: files.reduce(0) { $0 + $1.additions },
                                             deletions: files.reduce(0) { $0 + $1.deletions }),
                            depth: depth))
            if !collapsed.contains(fullPath) {
                append(folder, path: fullPath, depth: depth + 1, collapsed: collapsed, to: &rows)
            }
        }
        for file in node.files.sorted(by: { Self.order($0.fileName, $1.fileName) }) {
            rows.append(Row(content: .file(file), depth: depth))
        }
    }

    private static func allFiles(in node: Node) -> [FileChange] {
        node.files + node.folders.values.flatMap { allFiles(in: $0) }
    }

    /// Finder's order: case-insensitive, with numbers compared as numbers.
    private static func order(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }
}
