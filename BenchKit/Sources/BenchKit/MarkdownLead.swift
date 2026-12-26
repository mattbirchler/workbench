import Foundation

/// The opening of a reply, for a spot with room for a sentence or two.
/// Agents lead with the outcome, so the first sentences are the ones worth
/// having. Markdown stays in, and is never cut partway through.
public enum MarkdownLead {
    /// Whole sentences from the first paragraph, as many as fit in `limit`
    /// characters as read (a link counts its words, not its address). The
    /// first is kept however long it is. A paragraph that only leads into a
    /// list ("Both are fixed:") brings the list's first two items.
    public static func lead(of markdown: String, limit: Int = 150) -> String {
        let blocks = MarkdownText.blocks(in: markdown)
        for (index, block) in blocks.enumerated() {
            guard case .paragraph(let text) = block else { continue }
            let paragraph = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !paragraph.isEmpty else { continue }
            if paragraph.hasSuffix(":") {
                let items = blocks[(index + 1)...].prefix(2).compactMap { block -> String? in
                    switch block {
                    case .bullet(_, let line): "- " + line
                    case .numbered(_, let number, let line): "\(number). " + line
                    default: nil
                    }
                }
                if !items.isEmpty { return ([paragraph, ""] + items).joined(separator: "\n") }
            }
            return sentences(of: paragraph, limit: limit)
        }
        // No prose at all, only a list, say. The view cuts it.
        return markdown
    }

    private static func sentences(of paragraph: String, limit: Int) -> String {
        var kept: String?
        for end in sentenceEnds(in: paragraph) {
            let candidate = String(paragraph[..<end])
            // "Done." says nothing alone, so it takes the next one with it.
            if let kept, length(candidate) > limit, length(kept) >= 20 { return kept }
            kept = candidate
        }
        return kept ?? paragraph
    }

    /// Where each sentence ends, leaving out stops inside a link, code or
    /// bold, and ones like "e.g." that a small letter follows.
    private static func sentenceEnds(in text: String) -> [String.Index] {
        var ends: [String.Index] = []
        var rest = text.startIndex..<text.endIndex
        while let match = text.range(of: #"[.!?…]["”')*_]*(?=\s+[^\sa-z])"#, options: .regularExpression, range: rest) {
            if isWhole(text[..<match.upperBound]) { ends.append(match.upperBound) }
            rest = match.upperBound..<text.endIndex
        }
        return ends + [text.endIndex]
    }

    /// Whether every mark opened in the text is closed in it.
    private static func isWhole(_ text: Substring) -> Bool {
        func count(_ mark: String) -> Int { text.components(separatedBy: mark).count - 1 }
        return count("`").isMultiple(of: 2) && count("**").isMultiple(of: 2)
            && count("[") == count("]") && count("(") == count(")")
    }

    private static func length(_ markdown: String) -> Int { MarkdownPlain.line(markdown).count }
}
