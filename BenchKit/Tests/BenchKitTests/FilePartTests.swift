import Foundation
import Testing
@testable import BenchKit

struct FilePartTests {
    private func file(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("part-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }

    @Test func readsTheMiddleAndTheEnd() throws {
        let url = try file(Data("0123456789".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let middle = try #require(try FilePart.read(url, offset: 3, length: 4))
        #expect(middle.data == Data("3456".utf8))
        #expect(middle.total == 10)
        #expect(try FilePart.read(url, offset: 8, length: 50)?.data == Data("89".utf8))
        #expect(try FilePart.read(url, offset: 99, length: 5)?.data == Data())
        #expect(try FilePart.read(url, offset: 0, length: 0)?.data == Data())
    }

    @Test func refusesOddRangesAndFolders() throws {
        let url = try file(Data("0123456789".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try FilePart.read(url, offset: -4, length: 4)?.data == Data())
        #expect(try FilePart.read(url, offset: 0, length: -4)?.data == Data())
        #expect(try FilePart.read(url.deletingLastPathComponent(), offset: 0, length: 4) == nil)
        #expect(try FilePart.read(url.appendingPathExtension("gone"), offset: 0, length: 4) == nil)
    }

    @Test func onePartIsNeverPastTheLimit() throws {
        let url = try file(Data(count: FilePart.limit + 100))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try FilePart.read(url, offset: 0, length: .max)?.data.count == FilePart.limit)
    }

    @Test func aNewCopyHasANewVersion() throws {
        let url = try file(Data("one".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try FilePart.read(url, offset: 0, length: 0)?.version
        #expect(try FilePart.read(url, offset: 1, length: 1)?.version == before)
        try Data("three".utf8).write(to: url)
        #expect(try FilePart.read(url, offset: 0, length: 0)?.version != before)
    }

    @Test func typeScriptIsNotVideo() {
        #expect(MediaKind(path: "src/index.ts") == nil)
        #expect(MediaKind(path: "Demo.MP4") == .video)
    }
}
