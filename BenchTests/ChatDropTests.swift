import AppKit
import BenchKit
import Testing
@testable import Bench

/// Files and folders dropped on the chat type their paths, escaped the way
/// the terminal does. Pictures are left out: those are attached instead.
@MainActor
struct ChatDropTests {
    private func pasteboard(with urls: [URL]) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("ChatDropTests-\(UUID())"))
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        return pasteboard
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Chat drop \(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func filesAndFoldersTypeTheirPaths() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("My notes.md")
        try Data("hi".utf8).write(to: notes)
        let board = pasteboard(with: [folder, notes])
        #expect(ImageDropCatcher.pathText(from: board)
            == "\(TerminalDrop.escape(folder.path)) \(TerminalDrop.escape(notes.path))")
        #expect(ImageDropCatcher.pathText(from: board)?.contains("My\\ notes.md") == true)
    }

    @Test func picturesAreAttachedNotTyped() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("shot.png")
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 2, height: 2).fill(); image.unlockFocus()
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: picture)
        let text = folder.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: text)

        #expect(ImageDropCatcher.pathText(from: pasteboard(with: [picture])) == nil)
        #expect(ImageDropCatcher.pathText(from: pasteboard(with: [picture, text])) == TerminalDrop.escape(text.path))
        #expect(RemoteAttachment.pasted(from: pasteboard(with: [picture, text]), numberedFrom: 1).map(\.name) == ["shot.png"])
    }
}
