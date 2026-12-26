import Foundation

/// How a file changed, from git's status letters.
public enum ChangeKind: String, Codable, Sendable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case copied = "C"
    case untracked = "?"
    case conflicted = "U"
    case typeChanged = "T"

    public init(letter: Character) {
        self = ChangeKind(rawValue: String(letter)) ?? .modified
    }
}

/// Which comparison a file change belongs to.
public enum ChangeSection: String, Codable, Sendable, Hashable {
    case staged
    case unstaged
    case againstBase
}

public struct FileChange: Identifiable, Hashable, Codable, Sendable {
    public var path: String
    public var oldPath: String?
    public var kind: ChangeKind
    public var additions: Int
    public var deletions: Int
    public var isBinary = false
    public var section: ChangeSection
    /// What the repository's .gitattributes says about the file, if
    /// anything. Older Macs leave it out.
    public var markedGenerated: Bool?

    public init(path: String, oldPath: String? = nil, kind: ChangeKind, additions: Int, deletions: Int,
                isBinary: Bool = false, section: ChangeSection, markedGenerated: Bool? = nil) {
        self.path = path
        self.oldPath = oldPath
        self.kind = kind
        self.additions = additions
        self.deletions = deletions
        self.isBinary = isBinary
        self.section = section
        self.markedGenerated = markedGenerated
    }

    /// A snapshot, lockfile or other file a tool writes.
    public var isGenerated: Bool { markedGenerated ?? (GeneratedFiles.kind(of: path) != nil) }

    public var id: String { "\(section.rawValue):\(path)" }
    public var fileName: String { (path as NSString).lastPathComponent }
    /// Image formats the diff view shows as pictures instead of text.
    public var isImage: Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "ico", "icns"].contains(ext)
    }
    public var directory: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }
}

public struct Commit: Identifiable, Hashable, Codable, Sendable {
    public var hash: String
    public var shortHash: String
    public var subject: String
    public var body: String
    public var author: String
    public var date: Date
    public var additions = 0
    public var deletions = 0
    public var id: String { hash }

    public init(hash: String, shortHash: String, subject: String, body: String, author: String, date: Date,
                additions: Int = 0, deletions: Int = 0) {
        self.hash = hash
        self.shortHash = shortHash
        self.subject = subject
        self.body = body
        self.author = author
        self.date = date
        self.additions = additions
        self.deletions = deletions
    }
}

/// How many files changed and by how many lines. A file with both staged
/// and unstaged edits is one file.
public struct ChangeTotals: Codable, Sendable, Hashable {
    public var files: Int
    public var additions: Int
    public var deletions: Int

    public init(files: Int, additions: Int, deletions: Int) {
        self.files = files
        self.additions = additions
        self.deletions = deletions
    }

    public init(_ changes: [FileChange]) {
        files = Set(changes.map(\.path)).count
        additions = changes.reduce(0) { $0 + $1.additions }
        deletions = changes.reduce(0) { $0 + $1.deletions }
    }

    public var lines: Int { additions + deletions }

    /// What's left without `part`, never below zero.
    public func without(_ part: ChangeTotals) -> ChangeTotals {
        ChangeTotals(files: max(0, files - part.files), additions: max(0, additions - part.additions),
                     deletions: max(0, deletions - part.deletions))
    }

    /// The number to lead with, given how much of this is `generated`:
    /// what people wrote, or everything when tools wrote every line.
    public func headline(generated: ChangeTotals) -> ChangeTotals {
        let written = without(generated)
        return written.lines == 0 ? self : written
    }
}

/// A project's git state as the Changes panel shows it.
public struct ChangesSnapshot: Codable, Sendable, Hashable {
    public var branch: String?
    /// The ref being compared against, like "origin/main".
    public var baseRef: String?
    public var staged: [FileChange]
    public var unstaged: [FileChange]
    public var againstBase: [FileChange]
    /// Commits on this branch that aren't on the base, newest first.
    public var commits: [Commit]
    public var isRepository: Bool
    public var error: String?

    // The rest is for the Changes panel's header. Older Macs leave it out.

    /// How this branch relates to the base: commits only here, commits only there.
    public var aheadOfBase: Int?
    public var behindBase: Int?
    /// When this branch split from the base (the merge-base commit's date).
    public var forkedAt: Date?
    /// The tracking branch, like "origin/feat/x", if there is one.
    public var upstream: String?
    public var unpushed: Int?
    public var unpulled: Int?
    /// When anything was last fetched into this repository.
    public var lastFetch: Date?
    /// Branches to compare against, most recently committed first.
    public var branches: [String]?
    /// The base someone picked for this project, or nil for the default branch.
    public var chosenBase: String?
    /// Everything the branch has over its base, committed or not. The
    /// lists can't simply be added up: a line committed and then edited
    /// again is in two of them.
    public var total: ChangeTotals?
    /// The part of `total` in snapshots, lockfiles and other generated files.
    public var generatedTotal: ChangeTotals?

    public init(branch: String? = nil, baseRef: String? = nil, staged: [FileChange] = [], unstaged: [FileChange] = [],
                againstBase: [FileChange] = [], commits: [Commit] = [], isRepository: Bool = true, error: String? = nil,
                aheadOfBase: Int? = nil, behindBase: Int? = nil, forkedAt: Date? = nil, upstream: String? = nil,
                unpushed: Int? = nil, unpulled: Int? = nil, lastFetch: Date? = nil,
                branches: [String]? = nil, chosenBase: String? = nil,
                total: ChangeTotals? = nil, generatedTotal: ChangeTotals? = nil) {
        self.branch = branch
        self.baseRef = baseRef
        self.staged = staged
        self.unstaged = unstaged
        self.againstBase = againstBase
        self.commits = commits
        self.isRepository = isRepository
        self.error = error
        self.aheadOfBase = aheadOfBase
        self.behindBase = behindBase
        self.forkedAt = forkedAt
        self.upstream = upstream
        self.unpushed = unpushed
        self.unpulled = unpulled
        self.lastFetch = lastFetch
        self.branches = branches
        self.chosenBase = chosenBase
        self.total = total
        self.generatedTotal = generatedTotal
    }

    public var fileCount: Int { staged.count + unstaged.count + againstBase.count }

    /// The total, or for a Mac too old to send one, the lists added up.
    public var totals: ChangeTotals { total ?? ChangeTotals(staged + unstaged + againstBase) }

    /// The generated part of `totals`, added up from the lists for an older Mac.
    public var generatedTotals: ChangeTotals {
        generatedTotal ?? ChangeTotals((staged + unstaged + againstBase).filter(\.isGenerated))
    }

    /// The upstream's remote name: "origin" for "origin/feat/x".
    public var remoteName: String? { upstream?.split(separator: "/").first.map(String.init) }
}
