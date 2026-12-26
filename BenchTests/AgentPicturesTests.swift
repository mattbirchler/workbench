import AppKit
import Foundation
import Testing
@testable import Bench

/// Pictures attached to a new agent's first prompt: where they're saved
/// and what the prompt says about them.
struct AgentPicturesTests {
    private func picture(_ type: NSBitmapImageRep.FileType) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: type, properties: [:]))
    }

    @Test func picturesAreNamedInOrderAndKeepTheirKind() throws {
        let files = AgentPictures.files(for: [try picture(.png), Data("not a picture".utf8), try picture(.jpeg)])
        #expect(files.map(\.name) == ["picture-1.png", "picture-2.jpg"])
    }

    @Test func aKindAgentsCannotReadBecomesPNG() throws {
        let files = AgentPictures.files(for: [try picture(.tiff)])
        #expect(files.map(\.name) == ["picture-1.png"])
        #expect(files.first?.data.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
    }

    @Test func thePromptSaysWhereThePicturesAre() throws {
        let files = AgentPictures.files(for: [try picture(.png), try picture(.png)])
        #expect(AgentPictures.prompt("  Fix the header.\n", naming: files) == """
            Fix the header.

            2 pictures are attached. Look at them before you start:
            - .workbench-attachments/picture-1.png
            - .workbench-attachments/picture-2.png
            """)
        #expect(AgentPictures.prompt(nil, naming: Array(files.prefix(1))) == """
            A picture is attached. Look at it before you start:
            - .workbench-attachments/picture-1.png
            """)
    }

    @Test func aPromptWithNoPicturesIsLeftAlone() {
        #expect(AgentPictures.prompt(" Fix the header. ", naming: []) == "Fix the header.")
        #expect(AgentPictures.prompt("  ", naming: []) == nil)
    }

    @Test func picturesAreSavedOutOfGitsSight() throws {
        let worktree = FileManager.default.temporaryDirectory.appendingPathComponent("AgentPicturesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: worktree) }
        let files = AgentPictures.files(for: [try picture(.png)])
        try AgentPictures.save(files, in: worktree)
        let folder = worktree.appendingPathComponent(".workbench-attachments")
        #expect(try String(contentsOf: folder.appendingPathComponent(".gitignore"), encoding: .utf8) == "*\n")
        #expect(try Data(contentsOf: folder.appendingPathComponent("picture-1.png")) == files[0].data)

        // Nothing to save leaves the worktree as it was.
        let empty = worktree.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try AgentPictures.save([], in: empty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: empty.path).isEmpty)
    }
}
