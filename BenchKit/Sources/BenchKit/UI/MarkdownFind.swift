import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Text being looked for in rendered Markdown, and which match is the
/// current one. Matches are counted in the order the text draws, through
/// every piece Markdown becomes (a line of prose, a code block, a table
/// cell), so each piece can work out which of its matches is current from
/// how many came before it.
public struct MarkdownFind: Equatable, Sendable {
    public var query: String
    /// The current match, counted from the start of the text this find
    /// was handed to. Nil, or out of range, when it's somewhere else.
    public var current: Int?

    public init(query: String, current: Int? = nil) {
        self.query = Self.searchable(query)
        self.current = current
    }

    /// The same find for a piece that starts `count` matches in.
    public func shifted(by count: Int) -> MarkdownFind {
        var find = self
        find.current = current.map { $0 - count }
        return find
    }

    /// A query only ever matches within a line.
    public static func searchable(_ query: String) -> String {
        query.components(separatedBy: .newlines).joined()
    }

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Where the query is in `text`, in UTF-16 offsets, without overlaps.
    public func ranges(in text: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let string = text as NSString
        var found: [NSRange] = []
        var from = 0
        while from < string.length {
            let range = string.range(of: query, options: Self.options,
                                     range: NSRange(location: from, length: string.length - from))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range)
            from = NSMaxRange(range)
        }
        return found
    }

    /// How many times the query shows in `blocks` as drawn.
    @MainActor public func count(in blocks: [MarkdownText.Block]) -> Int {
        guard !query.isEmpty else { return 0 }
        return blocks.reduce(0) { $0 + count(in: $1) }
    }

    @MainActor func count(in block: MarkdownText.Block) -> Int {
        Self.pieces(of: block).reduce(0) { $0 + ranges(in: $1).count }
    }

    /// Where in `blocks` match number `ordinal` is, as a share of their
    /// drawn text from 0 to 1, to scroll to it roughly.
    @MainActor public func position(of ordinal: Int, in blocks: [MarkdownText.Block]) -> Double? {
        let pieces = blocks.flatMap(Self.pieces)
        let total = pieces.reduce(0) { $0 + ($1 as NSString).length }
        guard total > 0 else { return nil }
        var seen = 0
        var before = 0
        for piece in pieces {
            let ranges = ranges(in: piece)
            if ordinal < seen + ranges.count {
                return Double(before + ranges[ordinal - seen].location) / Double(total)
            }
            seen += ranges.count
            before += (piece as NSString).length
        }
        return nil
    }

    /// The text each piece of a block draws, in the order it draws them.
    @MainActor static func pieces(of block: MarkdownText.Block) -> [String] {
        switch block {
        case .paragraph(let line), .heading(_, let line), .bullet(_, let line), .numbered(_, _, let line):
            return [inlineText(line)]
        case .code(let code, _):
            return [code]
        case .quote(let inner):
            return MarkdownCache.shared.blocks(in: inner).flatMap(pieces)
        case .rule, .image:
            return []
        case .table(let header, let rows):
            return (header + rows.flatMap { $0 }).map(inlineText)
        }
    }

    /// A line of inline Markdown as it reads, without its markers.
    @MainActor static func inlineText(_ line: String) -> String {
        String(MarkdownCache.shared.inline(line).characters)
    }

    // MARK: Highlighting

    /// Every match gets a wash of yellow; the current one is solid, with
    /// dark text so it reads in dark mode too.
    static let matchFill = Color.yellow.opacity(0.35)
    static let currentFill = Color(red: 1, green: 0.84, blue: 0.04)
    static let currentInk = Color.black

    /// `text` with its matches marked. Returns how many it marked.
    @discardableResult
    func highlight(_ text: inout AttributedString) -> Int {
        let found = ranges(in: String(text.characters))
        for (index, range) in found.enumerated() {
            let start = text.utf16.index(text.startIndex, offsetBy: range.location)
            let end = text.utf16.index(start, offsetBy: range.length)
            if index == current {
                text[start..<end].backgroundColor = Self.currentFill
                text[start..<end].foregroundColor = Self.currentInk
            } else {
                text[start..<end].backgroundColor = Self.matchFill
            }
        }
        return found.count
    }

    #if os(macOS)
    /// Prose built for the Mac with its matches marked, skipping list
    /// markers, which aren't part of the text a piece counts.
    func highlighted(_ text: NSAttributedString) -> NSAttributedString {
        let marked = NSMutableAttributedString(attributedString: text)
        var index = 0
        // Looked for without the logos in front of links, which would
        // otherwise split a match that runs into one.
        let plain = NSMutableAttributedString(attributedString: text)
        var icons: [NSRange] = []
        text.enumerateAttribute(.benchIcon, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { icons.append(range) }
        }
        for icon in icons.reversed() { plain.deleteCharacters(in: icon) }
        /// Where a character of the plain text is in the drawn text.
        func drawn(_ location: Int) -> Int {
            icons.reduce(location) { $1.location <= $0 ? $0 + $1.length : $0 }
        }
        for found in ranges(in: plain.string) {
            let start = drawn(found.location)
            let range = NSRange(location: start, length: drawn(NSMaxRange(found) - 1) + 1 - start)
            var isMarker = false
            text.enumerateAttribute(.benchMarker, in: range) { value, _, stop in
                if value != nil { isMarker = true; stop.pointee = true }
            }
            guard !isMarker else { continue }
            if index == current {
                marked.addAttributes([.backgroundColor: NSColor(Self.currentFill),
                                      .foregroundColor: NSColor(Self.currentInk)], range: range)
            } else {
                marked.addAttribute(.backgroundColor, value: NSColor(Self.matchFill), range: range)
            }
            index += 1
        }
        return marked
    }
    #endif
}

public extension EnvironmentValues {
    /// What to mark in rendered Markdown. Nil everywhere but a Markdown
    /// file's preview with its find bar open.
    @Entry var markdownFind: MarkdownFind?
}
