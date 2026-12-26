import AppKit
import Foundation
import Testing
@testable import Bench

/// Setting a project's icon from a file, as `bench icon` and the sidebar's
/// "Choose Icon…" both do.
@MainActor
struct ProjectIconsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func project() throws -> Project {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return project
    }

    private func writeImage(to url: URL) throws {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        let png = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }

    @Test func anImageIsCopiedInAsTheProjectsIcon() throws {
        let project = try project()
        let source = try folder().appendingPathComponent("Logo.PNG")
        try writeImage(to: source)
        #expect(ProjectIcons.customIcon(in: project.url) == nil)

        try ProjectIcons().setIcon(from: source, for: project)

        let saved = try #require(ProjectIcons.customIcon(in: project.url))
        #expect(saved.path == project.url.appendingPathComponent(".bench/icon.png").path)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    /// The file that's already the icon used to be trashed before it was
    /// copied, which left the project with no icon and an error.
    @Test func theIconFileItselfCanBeSetAgain() throws {
        let project = try project()
        let saved = project.url.appendingPathComponent(".bench/icon.png")
        try writeImage(to: saved)

        try ProjectIcons().setIcon(from: saved, for: project)

        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(ProjectIcons.customIcon(in: project.url)?.path == saved.path)
    }

    @Test func filesThatCantBeIconsAreRefusedWithAReason() throws {
        let dir = try folder()
        #expect(ProjectIcons.problem(with: dir.appendingPathComponent("missing.png"))?.contains("no file") == true)
        #expect(ProjectIcons.problem(with: dir)?.contains("folder") == true)

        let notes = dir.appendingPathComponent("notes.txt")
        try "hello".write(to: notes, atomically: true, encoding: .utf8)
        #expect(ProjectIcons.problem(with: notes)?.contains(".txt") == true)

        let fake = dir.appendingPathComponent("fake.png")
        try "hello".write(to: fake, atomically: true, encoding: .utf8)
        #expect(ProjectIcons.problem(with: fake)?.contains("isn't an image") == true)

        let real = dir.appendingPathComponent("real.png")
        try writeImage(to: real)
        #expect(ProjectIcons.problem(with: real) == nil)
    }
}
