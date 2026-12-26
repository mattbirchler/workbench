import SwiftUI

/// Markdown as one piece of text, for a few lines somewhere small: bold,
/// code, links and lists read as they should, and `lineLimit` cuts the
/// whole of it. Tables, pictures and rules are left out.
public struct MarkdownDigest: View {
    @Environment(\.companionPalette) private var palette
    private let text: String
    private let codeFont: Font?

    /// `codeFont` is for `code` spans. Nil leaves it to SwiftUI.
    public init(_ text: String, codeFont: Font? = nil) {
        self.text = text
        self.codeFont = codeFont
    }

    public var body: some View {
        let digest = Self.digest(text, codeFont: codeFont, codeColor: palette.code)
        #if os(macOS)
        // These words can't be selected, so only the links change the pointer.
        LinkSite.text(digest, marksLinks: true)
            .modifier(InlineTargets(links: [], code: [], restingCursor: .arrow))
            .help(String(digest.characters))
        #else
        LinkSite.text(digest).help(String(digest.characters))
        #endif
    }

    static func digest(_ text: String, codeFont: Font? = nil, codeColor: Color? = nil) -> AttributedString {
        var lines: [AttributedString] = []
        func add(_ line: String, marker: String = "", bold: Bool = false) {
            var parsed = MarkdownCache.shared.inline(line)
            for run in parsed.runs {
                if run.inlinePresentationIntent?.contains(.code) == true, run.link == nil {
                    if let codeFont { parsed[run.range].font = codeFont }
                    parsed[run.range].foregroundColor = codeColor
                } else if bold {
                    parsed[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
                }
            }
            lines.append(AttributedString(marker) + parsed)
        }
        func add(_ blocks: [MarkdownText.Block]) {
            for block in blocks {
                switch block {
                case .paragraph(let line): add(line)
                case .heading(_, let line): add(line, bold: true)
                case .bullet(let level, let line): add(line, marker: indent(level) + (level == 0 ? "• " : "◦ "))
                case .numbered(let level, let number, let line): add(line, marker: indent(level) + "\(number). ")
                case .quote(let inner): add(MarkdownCache.shared.blocks(in: inner))
                case .code(let code, _):
                    var parsed = AttributedString(code)
                    parsed.inlinePresentationIntent = .code
                    if let codeFont { parsed.font = codeFont }
                    parsed.foregroundColor = codeColor
                    lines.append(parsed)
                case .table, .image, .rule: break
                }
            }
        }
        add(MarkdownCache.shared.blocks(in: closingMarks(in: text)))
        return lines.enumerated().reduce(into: AttributedString()) { result, line in
            if line.offset > 0 { result += AttributedString("\n") }
            result += line.element
        }
    }

    private static func indent(_ level: Int) -> String { String(repeating: "\u{2003}", count: level) }

    /// Text cut short with "…" can end partway through a link, bold or
    /// code, whose marks would then show. Drops the link and ends the rest.
    static func closingMarks(in text: String) -> String {
        guard text.hasSuffix("…") else { return text }
        var kept = String(text.dropLast())
        if let link = kept.range(of: #"!?\[[^\[\]]*(\](\([^()\s]*)?)?$"#, options: .regularExpression) {
            kept.removeSubrange(link)
        }
        // Only the last line can have been cut.
        let last = kept.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let ticks = last.split(separator: "`", omittingEmptySubsequences: false)
        if ticks.count.isMultiple(of: 2) { return kept + "…`" }
        let prose = ticks.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined(separator: " ")
        guard prose.components(separatedBy: "**").count.isMultiple(of: 2) else { return kept + "…" }
        // Marks have to hug a word to count.
        while kept.last == " " || kept.last == "*" {
            if kept.hasSuffix("**") { return String(kept.dropLast(2)) + "…" }
            kept.removeLast()
        }
        return kept + "…**"
    }
}
