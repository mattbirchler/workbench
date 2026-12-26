import Foundation

// Stand-ins for `MarkdownPlain` and `MarkdownLead` where nothing draws
// Markdown: a Workbench host with no screen (Linux). The real ones read
// Markdown with the parser the apps draw it with, which is built on
// SwiftUI. These keep the words as written, so everything that shortens a
// reply still builds and still gives a sensible line.
#if !canImport(SwiftUI)
public enum MarkdownPlain {
    /// The text on one line, at most `limit` characters. Marks like `**`
    /// stay in.
    public static func line(_ markdown: String, limit: Int = .max) -> String {
        let line = markdown.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }
}

public enum MarkdownLead {
    /// The first paragraph, whole.
    public static func lead(of markdown: String, limit: Int = 150) -> String {
        let paragraphs = markdown.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return paragraphs.first { !$0.isEmpty } ?? markdown
    }
}
#endif
