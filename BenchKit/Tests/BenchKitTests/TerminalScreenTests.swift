import Foundation
import Testing
@testable import BenchKit

struct TerminalScreenTests {
    private let screen = TerminalScreen(columns: 20, rows: ["one", "two", "three"], cursor: .init(row: 2, column: 5))

    @Test func theFirstUpdateIsTheWholeScreen() throws {
        let update = try #require(screen.update(since: nil))
        #expect(update.isWhole)
        #expect(update.applied(to: nil) == screen)
    }

    @Test func laterUpdatesHoldOnlyWhatChanged() throws {
        var next = screen
        next.rows[1] = "2"
        next.cursor = nil
        let update = try #require(next.update(since: screen))
        #expect(update.rows == [.init(index: 1, text: "2")])
        #expect(update.applied(to: screen) == next)
        #expect(next.update(since: next) == nil)
    }

    @Test func anotherSizeStartsOver() throws {
        let wider = TerminalScreen(columns: 40, rows: screen.rows)
        #expect(try #require(wider.update(since: screen)).isWhole)
        let taller = TerminalScreen(columns: 20, rows: screen.rows + ["four"])
        let update = try #require(taller.update(since: screen))
        #expect(update.applied(to: screen) == taller)
    }

    @Test func aChangeToAScreenNeverSeenIsLeftOut() {
        let update = TerminalScreenUpdate(columns: 20, rowCount: 3, isWhole: false, rows: [.init(index: 0, text: "x")], cursor: nil)
        #expect(update.applied(to: nil) == nil)
        #expect(update.applied(to: TerminalScreen(columns: 20, rows: ["a"])) == nil)
        let absurd = TerminalScreenUpdate(columns: 20, rowCount: .max, isWhole: true, rows: [], cursor: nil)
        #expect(absurd.applied(to: nil) == nil)
    }

    @Test func messagesSurviveTheTrip() throws {
        let id = UUID()
        let inputs: [TerminalInput] = [.typed("é"), .paste("a\nb"), .scroll(lines: -3),
                                       .key(.init(.named(.escape))), .key(.init(.character("c"), control: true))]
        for input in inputs {
            let data = try CompanionCoding.encoder.encode(ClientMessage.terminalInput(sessionID: id, input: input))
            guard case .terminalInput(id, let back) = try CompanionCoding.decoder.decode(ClientMessage.self, from: data) else {
                Issue.record("not an input")
                continue
            }
            #expect(back == input)
        }
    }

    @Test func onlyKeysForTheProgramGoThrough() {
        #expect(TerminalKey(.named(.returnKey), option: true).isForProgram)
        #expect(TerminalKey(.named(.tab), shift: true).isForProgram)
        #expect(TerminalKey(.character("c"), control: true).isForProgram)
        #expect(TerminalKey(.named(.backspace), command: true).isForProgram)
        // Ghostty's full screen, tab switching and close.
        #expect(!TerminalKey(.named(.returnKey), command: true).isForProgram)
        #expect(!TerminalKey(.named(.tab), control: true).isForProgram)
        #expect(!TerminalKey(.character("w"), command: true).isForProgram)
    }

    @Test func wideCharactersTakeTwoColumns() {
        #expect("a漢🎉⏺│é".map(TerminalScreen.width) == [1, 2, 2, 1, 1, 1])
    }
}
