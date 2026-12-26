import Foundation
import Testing
@testable import Bench

/// When a browser tab on an HTML file on this Mac reloads as the file changes.
struct LocalPageEditsTests {
    private let file = URL(fileURLWithPath: "/tmp/page.html")
    private func stamp(_ seconds: TimeInterval, _ size: Int = 100) -> FileStamp {
        FileStamp(modified: Date(timeIntervalSince1970: seconds), size: size)
    }
    /// `#expect` can't take a mutating call.
    private func look(_ edits: inout LocalPageEdits, _ stamp: FileStamp?) -> Bool { edits.look(stamp) }

    @Test func anUnchangedFileNeverReloads() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        for _ in 0..<5 { #expect(look(&edits, stamp(1)) == false) }
    }

    @Test func aChangeReloadsOnceItHoldsStill() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        #expect(look(&edits, stamp(2)) == false)
        #expect(look(&edits, stamp(2)))
        // The page has that version now.
        #expect(look(&edits, stamp(2)) == false)
        #expect(edits.loaded == stamp(2))
    }

    @Test func aRunOfWritesIsOneReload() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        #expect(look(&edits, stamp(2, 10)) == false)
        #expect(look(&edits, stamp(2, 40)) == false)
        #expect(look(&edits, stamp(3, 90)) == false)
        #expect(look(&edits, stamp(3, 90)))
    }

    @Test func aFileSwappedInByRenameWaitsForTheNewCopy() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        #expect(look(&edits, nil) == false)
        #expect(look(&edits, stamp(2)) == false)
        #expect(look(&edits, stamp(2)))
    }

    @Test func goingBackToTheLoadedVersionNeedsNoReload() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        #expect(look(&edits, stamp(2)) == false)
        #expect(look(&edits, stamp(1)) == false)
        #expect(look(&edits, stamp(1)) == false)
    }

    @Test func aReloadByHandResetsWhatThePageHas() {
        var edits = LocalPageEdits(file: file, loaded: stamp(1))
        #expect(look(&edits, stamp(2)) == false)
        edits.load(stamp(2))
        #expect(look(&edits, stamp(2)) == false)
    }

    @Test func onlyHTMLFilesOnThisMacAreFollowed() {
        #expect(LocalPageEdits.file(for: URL(string: "file:///tmp/a.html#intro")) == URL(fileURLWithPath: "/tmp/a.html"))
        #expect(LocalPageEdits.file(for: URL(string: "file:///tmp/a.htm?x=1")) == URL(fileURLWithPath: "/tmp/a.htm"))
        #expect(LocalPageEdits.file(for: URL(string: "file:///tmp/notes.md")) == nil)
        #expect(LocalPageEdits.file(for: URL(string: "http://localhost:3000/index.html")) == nil)
        #expect(LocalPageEdits.file(for: nil) == nil)
    }

    @Test func aStampReadsTheFileOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("page.html")
        #expect(FileStamp(page) == nil)
        try Data("<p>hi</p>".utf8).write(to: page)
        #expect(FileStamp(page)?.size == 9)
    }
}
