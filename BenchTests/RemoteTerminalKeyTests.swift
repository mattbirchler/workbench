import AppKit
import BenchKit
import Testing
@testable import Bench

/// Which keys go to the other Mac's terminal as keys, and which are left
/// to become text.
@MainActor
struct RemoteTerminalKeyTests {
    private func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> TerminalKey? {
        TerminalKey(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                                  context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                                  isARepeat: false, keyCode: code)))
    }

    @Test func namedKeysKeepTheirModifiers() throws {
        #expect(try key(53, "\u{1b}") == TerminalKey(.named(.escape)))
        #expect(try key(48, "\u{19}", .shift) == TerminalKey(.named(.tab), shift: true))
        #expect(try key(36, "\r", .option) == TerminalKey(.named(.returnKey), option: true))
        #expect(try key(76, "\u{3}") == TerminalKey(.named(.returnKey)))
    }

    @Test func plainTypingIsText() throws {
        #expect(try key(0, "a") == nil)
        #expect(try key(0, "A", .shift) == nil)
        #expect(try key(14, "´", .option) == nil)
    }

    @Test func theScreenIsShownAndNeverEditedHere() {
        let scroll = RemoteScreenScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        var sent: [TerminalInput] = []
        scroll.text.send = { sent.append($0) }
        scroll.show(TerminalScreen(columns: 80, rows: ["❯ hello", "漢 ⏺ done"], cursor: .init(row: 0, column: 7)), ink: .black)
        scroll.text.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        scroll.text.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(scroll.text.hasMarkedText())
        scroll.text.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!scroll.text.hasMarkedText())
        #expect(sent == [.typed("x"), .typed("é")])
        #expect(scroll.text.string == "❯ hello\n漢 ⏺ done")
    }

    @Test func iconsFromPatchedFontsAreLeftBlank() {
        #expect(RemoteScreenTextView.drawable("\u{f8ff} \u{e0b0} main") == "\u{f8ff}   main")
    }
}
