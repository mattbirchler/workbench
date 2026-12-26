import Foundation

/// Pages an agent makes on this Mac with `bench artifact new`: mockups,
/// explainers, plans and reports as single HTML files, shown in a
/// Workbench tab the way Claude's published artifacts are.
///
/// They live in the project (or worktree) under `.bench/artifacts`, since
/// an agent's sandbox can usually write there and nowhere else, and git
/// is told to ignore that folder through `info/exclude`, which isn't
/// committed.
public enum LocalArtifacts {
    /// Where a project keeps them, from its folder.
    public static let folder = ".bench/artifacts"

    /// The line added to git's own ignore list.
    public static let excludeLine = "/.bench/artifacts/"

    /// The name a meta tag in the page's head goes by.
    public static let metaName = "bench-artifact"

    // MARK: Names

    /// A file name from a title: lowercase words joined by dashes, at most
    /// 60 characters, "artifact" when nothing's left.
    public static func slug(_ title: String) -> String {
        var words: [String] = []
        var word = ""
        for character in title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                word.append(character)
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        var slug = ""
        for word in words {
            let next = slug.isEmpty ? word : slug + "-" + word
            if next.count > 60 { break }
            slug = next
        }
        return slug.isEmpty ? "artifact" : slug
    }

    /// A file for a new page in `folder` that isn't taken: the title's
    /// slug, then `-2`, `-3` and so on.
    public static func unusedFile(for title: String, in folder: URL, exists: (URL) -> Bool = {
        FileManager.default.fileExists(atPath: $0.path)
    }) -> URL {
        let base = slug(title)
        var candidate = folder.appendingPathComponent(base + ".html")
        var number = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base)-\(number).html")
            number += 1
        }
        return candidate
    }

    // MARK: What a page says about itself

    /// Who made a page and when, kept in its own head so the file carries
    /// it wherever it goes.
    public struct Info: Equatable, Sendable {
        public var title: String
        /// An `AgentID` raw value, like "codex".
        public var agent: String?
        public var session: String?
        public var created: Date?

        public init(title: String, agent: String? = nil, session: String? = nil, created: Date? = nil) {
            self.title = title
            self.agent = agent
            self.session = session
            self.created = created
        }

        /// The meta tag for the page's head.
        public var metaTag: String {
            var parts: [String] = []
            if let agent { parts.append("agent=" + agent) }
            if let session { parts.append("session=" + session) }
            if let created { parts.append("created=" + LocalArtifacts.dateFormat.string(from: created)) }
            return #"<meta name="\#(LocalArtifacts.metaName)" content="\#(escape(parts.joined(separator: "; ")))">"#
        }

        /// Reads a page's title and meta tag. Only the start of the file
        /// is looked at, where the head is.
        public init(html: String, fallbackTitle: String) {
            let head = String(html.prefix(16_384))
            let title = Self.match(#"<title[^>]*>([^<]*)</title>"#, in: head).map(unescape)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.title = title.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle
            let content = Self.match(#"<meta\s+name="\#(LocalArtifacts.metaName)"\s+content="([^"]*)""#, in: head).map(unescape) ?? ""
            for pair in content.split(separator: ";") {
                let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, !parts[1].isEmpty else { continue }
                switch parts[0] {
                case "agent": agent = parts[1]
                case "session": session = parts[1]
                case "created": created = LocalArtifacts.dateFormat.date(from: parts[1])
                default: break
                }
            }
        }

        private static func match(_ pattern: String, in text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(found.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }

    nonisolated(unsafe) static let dateFormat: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format
    }()

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Finding them

    /// The pages in a project's artifacts folder, newest change first.
    /// `agentName` turns an agent's id into the name to show.
    public static func links(inProject folder: URL, agentName: (String) -> String? = { _ in nil }) -> [ArtifactLink] {
        let pages = folder.appendingPathComponent(self.folder)
        let files = (try? FileManager.default.contentsOfDirectory(at: pages, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { ["html", "htm"].contains($0.pathExtension.lowercased()) }
            .compactMap { file -> ArtifactLink? in
                guard let handle = FileHandle(forReadingAtPath: file.path) else { return nil }
                defer { try? handle.close() }
                let head = (try? handle.read(upToCount: 16_384)).flatMap { String(decoding: $0, as: UTF8.self) } ?? ""
                let info = Info(html: head, fallbackTitle: ArtifactPublish.name(fromPath: file.path) ?? file.lastPathComponent)
                let modified = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
                return ArtifactLink(url: file.standardizedFileURL.absoluteString, title: info.title, updated: modified,
                                    sessionID: info.session, agentName: info.agent.flatMap(agentName))
            }
            .sorted { $0.updated > $1.updated }
    }

    /// The artifact a `file://` address names in this project, as `links`
    /// spells it. Nil for anything else, including a link in the folder
    /// that points somewhere outside it, so a paired phone asking for a
    /// page can only get one of these.
    public static func page(at url: URL, inProject folder: URL) -> URL? {
        guard url.isFileURL, ["html", "htm"].contains(url.pathExtension.lowercased()) else { return nil }
        let pages = folder.appendingPathComponent(self.folder)
        let file = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        guard file.deletingLastPathComponent().path == pages.resolvingSymlinksInPath().path else { return nil }
        return pages.appendingPathComponent(file.lastPathComponent).standardizedFileURL
    }

    // MARK: Git

    /// The `info/exclude` file git reads for a project folder, shared by
    /// a repo and all its worktrees. nil outside a git repo.
    public static func excludeFile(forProject folder: URL) -> URL? {
        let dotGit = folder.appendingPathComponent(".git")
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isFolder) else { return nil }
        var gitDir = dotGit
        if !isFolder.boolValue {
            // A worktree: ".git" is a file saying "gitdir: <its folder>".
            guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                  let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
            let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)
            // That folder names the repo's own, where info/ is.
            if let common = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) {
                let path = common.trimmingCharacters(in: .whitespacesAndNewlines)
                gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : gitDir.appendingPathComponent(path)
            }
        }
        return gitDir.standardizedFileURL.appendingPathComponent("info/exclude")
    }

    /// `text` with the artifacts folder in it, or nil when it's there already.
    public static func excluding(_ text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let already = [excludeLine, ".bench/artifacts/", ".bench/artifacts", "/.bench/artifacts", ".bench/", "/.bench/", ".bench", "/.bench"]
        guard !lines.contains(where: already.contains) else { return nil }
        let start = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        return start + "# Pages agents make in Workbench\n" + excludeLine + "\n"
    }

    /// Makes git ignore the artifacts folder in this project. Quietly does
    /// nothing outside a git repo or when it can't write the file.
    public static func ignoreInGit(project folder: URL) {
        guard let file = excludeFile(forProject: folder) else { return }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard let updated = excluding(text) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? updated.write(to: file, atomically: true, encoding: .utf8)
    }
}
