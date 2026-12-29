import Foundation

/// What a terminal on another Mac is showing: its rows as plain text, top
/// to bottom, and where the cursor is.
public struct TerminalScreen: Codable, Sendable, Hashable {
    public struct Cursor: Codable, Sendable, Hashable {
        public var row: Int
        public var column: Int
        public init(row: Int, column: Int) { self.row = row; self.column = column }
    }

    /// How many characters wide it is there. Rows can be shorter: the
    /// blanks at their ends are left off.
    public var columns: Int
    public var rows: [String]
    public var cursor: Cursor?

    public init(columns: Int, rows: [String], cursor: Cursor? = nil) {
        self.columns = columns
        self.rows = rows
        self.cursor = cursor
    }

    /// What to send someone who last saw `old`: every row when that's
    /// nothing or a screen of another size, otherwise the rows that
    /// changed. nil when nothing did.
    public func update(since old: TerminalScreen?) -> TerminalScreenUpdate? {
        guard self != old else { return nil }
        let same = old.flatMap { $0.columns == columns && $0.rows.count == rows.count ? $0 : nil }
        let changed = rows.enumerated().filter { index, text in same.map { $0.rows[index] != text } ?? true }
        return TerminalScreenUpdate(columns: columns, rowCount: rows.count, isWhole: same == nil,
                                    rows: changed.map { .init(index: $0.offset, text: $0.element) }, cursor: cursor)
    }

    /// How many columns a character takes in a terminal: two for emoji and
    /// for Chinese, Japanese and Korean, one for the rest.
    public static func width(of character: Character) -> Int {
        guard let first = character.unicodeScalars.first else { return 0 }
        if first.properties.isEmojiPresentation || character.unicodeScalars.contains("\u{fe0f}") { return 2 }
        switch first.value {
        case 0x1100...0x115f, 0x2e80...0x303e, 0x3041...0x33ff, 0x3400...0x4dbf, 0x4e00...0x9fff, 0xa000...0xa4cf,
             0xac00...0xd7a3, 0xf900...0xfaff, 0xfe30...0xfe6f, 0xff00...0xff60, 0xffe0...0xffe6, 0x20000...0x3fffd:
            return 2
        default:
            return 1
        }
    }
}

/// A change to a `TerminalScreen`, so a spinner turning sends a row and not
/// the whole screen.
public struct TerminalScreenUpdate: Codable, Sendable, Hashable {
    public struct Row: Codable, Sendable, Hashable {
        public var index: Int
        public var text: String
        public init(index: Int, text: String) { self.index = index; self.text = text }
    }

    public var columns: Int
    public var rowCount: Int
    /// True when `rows` is all of them, to start over from.
    public var isWhole: Bool
    public var rows: [Row]
    public var cursor: TerminalScreen.Cursor?

    public init(columns: Int, rowCount: Int, isWhole: Bool, rows: [Row], cursor: TerminalScreen.Cursor?) {
        self.columns = columns
        self.rowCount = rowCount
        self.isWhole = isWhole
        self.rows = rows
        self.cursor = cursor
    }

    /// The screen after this change, or nil when it doesn't follow from
    /// `old` (or makes no sense).
    public func applied(to old: TerminalScreen?) -> TerminalScreen? {
        guard (0...2000).contains(rowCount), (0...5000).contains(columns) else { return nil }
        var texts: [String]
        if isWhole {
            texts = Array(repeating: "", count: rowCount)
        } else {
            guard let old, old.rows.count == rowCount, old.columns == columns else { return nil }
            texts = old.rows
        }
        for row in rows where texts.indices.contains(row.index) { texts[row.index] = row.text }
        return TerminalScreen(columns: columns, rows: texts, cursor: cursor)
    }
}

/// Something done to a terminal from another device.
public enum TerminalInput: Codable, Sendable, Hashable {
    /// Text typed on the keyboard, a character or so at a time. Programs
    /// see key presses.
    case typed(String)
    /// Text that goes in as one paste.
    case paste(String)
    /// A key that isn't text, or one held with Control.
    case key(TerminalKey)
    /// Lines to scroll, positive toward what came before.
    case scroll(lines: Int)
}

/// A key pressed in a terminal, by name, so it means the same on every
/// keyboard.
public struct TerminalKey: Codable, Sendable, Hashable {
    public enum Key: Codable, Sendable, Hashable {
        case named(Name)
        /// A letter or symbol, as it is without Shift: "c" for Control-C.
        case character(String)
    }

    public enum Name: String, Codable, Sendable, Hashable, CaseIterable {
        case returnKey, escape, tab, backspace, forwardDelete
        case up, down, left, right, home, end, pageUp, pageDown
    }

    public var key: Key
    public var shift: Bool
    public var control: Bool
    public var option: Bool
    public var command: Bool

    public init(_ key: Key, shift: Bool = false, control: Bool = false, option: Bool = false, command: Bool = false) {
        self.key = key
        self.shift = shift
        self.control = control
        self.option = option
        self.command = command
    }

    /// Whether it may be pressed from another device. The rest are
    /// Workbench's and Ghostty's own shortcuts on the Mac the terminal is
    /// on (switch tabs, go full screen, close), which aren't the
    /// terminal's to act on.
    public var isForProgram: Bool {
        switch key {
        case .named(let name):
            if command { return [.left, .right, .backspace].contains(name) && !control && !option && !shift }
            return !(control && name == .tab)
        case .character(let text):
            return text.count == 1 && control && !command && !option && !shift
        }
    }
}
