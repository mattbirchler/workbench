import Foundation

/// Markdown as plain words on one line, for places that can't draw it: a
/// notification, a sidebar row, a widget.
public enum MarkdownPlain {
    /// Links keep their words, list items get a "•" between them, and
    /// tables, pictures and rules are left out. At most `limit` characters.
    public static func line(_ markdown: String, limit: Int = .max) -> String {
        var result = ""
        add(MarkdownText.blocks(in: markdown), to: &result, limit: limit)
        // Nothing but a table, say: its text beats saying nothing.
        if result.isEmpty { result = oneLine(markdown) }
        return result.count > limit ? String(result.prefix(limit - 1)) + "…" : result
    }

    private static func add(_ blocks: [MarkdownText.Block], to result: inout String, limit: Int) {
        for block in blocks {
            // The rest would be cut anyway.
            guard result.count <= limit else { return }
            let words: String
            switch block {
            case .paragraph(let line): words = inline(line)
            case .heading(_, let line):
                let title = inline(line)
                words = title.last.map { $0.isLetter || $0.isNumber } == true ? title + ":" : title
            case .bullet(_, let line): words = (result.isEmpty ? "" : "• ") + inline(line)
            case .numbered(_, let number, let line): words = "\(number). " + inline(line)
            case .code(let code, _): words = oneLine(code)
            case .quote(let inner):
                add(MarkdownText.blocks(in: inner), to: &result, limit: limit)
                continue
            case .table, .image, .rule: continue
            }
            guard !words.isEmpty else { continue }
            result += (result.isEmpty ? "" : " ") + words
        }
    }

    private static func inline(_ line: String) -> String {
        oneLine(String(MarkdownText.parseInline(line).characters))
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
