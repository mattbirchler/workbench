import Foundation

/// The rules for showing a Markdown file rendered: which files count, how
/// big one can be, and how its text is cut into pieces that draw one at a
/// time. The Mac's file tab and the phone's file screen share them.
public enum MarkdownFile {
    public static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]

    public static func isMarkdown(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Markdown files are rendered up to this size, and show as text past it.
    public static let renderLimit = 512 << 10

    /// Whether a file at this path with this text shows rendered.
    public static func renders(_ path: String, text: String) -> Bool {
        isMarkdown(path) && text.utf8.count <= renderLimit
    }

    /// A section grows past this many characters only until its next blank
    /// line, so a long stretch without headings still comes in pieces.
    public static let sectionLength = 2_000

    /// Splits Markdown into pieces that draw the same on their own: before
    /// each heading, and at a blank line once a piece is long. Never inside
    /// a code fence.
    public static func sections(of text: String) -> [String] {
        var sections: [String] = []
        var current: [Substring] = []
        var length = 0
        var openFence: (char: Character, count: Int)?
        func flush() {
            let section = current.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !section.isEmpty { sections.append(section) }
            current = []
            length = 0
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if let open = openFence {
                if let marker = MarkdownText.fenceMarker(line), marker.char == open.char, marker.count >= open.count,
                   trimmed.allSatisfy({ $0 == marker.char }) {
                    openFence = nil
                }
            } else if let marker = MarkdownText.fenceMarker(line) {
                openFence = marker
            } else {
                if trimmed.isEmpty, length >= sectionLength {
                    flush()
                    continue
                }
                if line.markdownHeadingHashes != nil, !current.isEmpty { flush() }
            }
            current.append(line)
            length += line.utf8.count + 1
        }
        flush()
        return sections
    }
}

extension StringProtocol {
    /// How many "#" open this line when it is a heading, and nil when it
    /// isn't one. A heading needs a space after its "#"s (or nothing at
    /// all), so a line that opens with "#95 is merged" or "#hashtag" stays
    /// a sentence.
    var markdownHeadingHashes: Int? {
        let hashes = prefix(while: { $0 == "#" }).count
        guard hashes > 0 else { return nil }
        let rest = dropFirst(hashes)
        guard rest.first.map({ $0 == " " || $0 == "\t" }) ?? true else { return nil }
        return hashes
    }
}
