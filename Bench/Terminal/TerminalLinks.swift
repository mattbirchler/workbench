import Foundation

/// Finds the web link under the pointer in a terminal's text, for the
/// right-click menu. libghostty only reports a link while it's hovered
/// with ⌘ held (or for OSC 8 links), so plain links are found here.
enum TerminalLinks {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// The http(s) link that covers `column` (counted in characters) in
    /// `line`, allowing a column either side for the grid's padding.
    static func url(in line: String, at column: Int) -> URL? {
        guard let detector, column >= 0 else { return nil }
        let text = line as NSString
        let matches = detector.matches(in: line, range: NSRange(location: 0, length: text.length))
        // Columns count characters; NSString counts UTF-16 units.
        let characters = Array(line)
        func utf16Offset(ofColumn column: Int) -> Int {
            String(characters.prefix(max(0, min(column, characters.count)))).utf16.count
        }
        let at = utf16Offset(ofColumn: column)
        let near = utf16Offset(ofColumn: column - 1)..<max(utf16Offset(ofColumn: column + 2), at + 1)
        let hit = matches.first { NSLocationInRange(at, $0.range) }
            ?? matches.first { Range($0.range).map { $0.overlaps(near) } ?? false }
        guard let url = hit?.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        // Only links written out, not bare domains the detector guessed at.
        guard let range = hit.map({ $0.range }), text.substring(with: range).lowercased().hasPrefix("http") else { return nil }
        return url
    }

    /// Rows that run edge to edge carry on to the next row: a long link
    /// wraps. Joins the pointer's row with the rows it wraps from and into,
    /// and finds the link there.
    static func url(rows: (previous: String?, current: String, next: String?), columns: Int, at column: Int) -> URL? {
        func fills(_ row: String) -> Bool { row.count >= columns }
        var line = rows.current
        var column = column
        if let previous = rows.previous, fills(previous) {
            line = previous + line
            column += previous.count
        }
        if let next = rows.next, fills(rows.current) { line += next }
        return url(in: line, at: column)
    }
}
