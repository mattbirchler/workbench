import AppKit
import BenchKit
import Foundation
import Testing
@testable import Bench

/// Pictures a reply names in Markdown (`![alt](path)`), read from disk
/// and attached to the reply.
struct MarkdownImagesTests {
    private func png() throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// A project folder with a picture in it, and a Codex transcript whose
    /// first line says the session runs there.
    private func stage() throws -> (folder: URL, transcript: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("md-images-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("build/review"), withIntermediateDirectories: true)
        try png().write(to: folder.appendingPathComponent("build/review/compare shot.png"))
        try Data("not a picture".utf8).write(to: folder.appendingPathComponent("notes.png"))
        let transcript = folder.appendingPathComponent("rollout.jsonl")
        let meta = #"{"type":"session_meta","payload":{"id":"s","cwd":"\#(folder.path)","base_instructions":{"text":"say \"cwd\": nothing"}}}"#
        try Data((meta + "\n").utf8).write(to: transcript)
        return (folder, transcript)
    }

    @Test func readsTheWorkingFolderFromEitherAgent() {
        #expect(MarkdownImages.firstWorkingDirectory(in: #"{"type":"session_meta","payload":{"cwd":"/Users/me/Apps/Pastry"}}"#) == "/Users/me/Apps/Pastry")
        #expect(MarkdownImages.firstWorkingDirectory(in: #"{"type":"user","cwd":"/Users/me/My \"Q\" App","uuid":"u"}"#) == #"/Users/me/My "Q" App"#)
        #expect(MarkdownImages.firstWorkingDirectory(in: #"{"type":"summary"}"#) == nil)
    }

    @Test func attachesPicturesTheReplyNames() throws {
        let (folder, transcript) = try stage()
        defer { try? FileManager.default.removeItem(at: folder) }
        var messages = [
            TranscriptMessage(id: "msg_1", role: .assistant, text: """
            **Before and after**

            ![Comparison](./build/review/compare%20shot.png)
            ![Again](<build/review/compare shot.png>)
            ![Absolute](\(folder.path)/build/review/compare shot.png)
            ![Missing](./build/review/gone.png)
            ![Not a picture](notes.png)
            ![Web](https://example.com/a.png)
            Inline ![skipped](./build/review/compare%20shot.png) in a sentence.
            """),
            TranscriptMessage(id: "u1", role: .user, text: "![mine](./build/review/compare%20shot.png)"),
        ]
        MarkdownImages.attach(&messages, transcript: transcript.path)
        let attached = messages[0].images
        #expect(attached.map(\.source) == [
            "./build/review/compare%20shot.png", "build/review/compare shot.png", "\(folder.path)/build/review/compare shot.png",
        ])
        #expect(attached.allSatisfy { $0.mediaType == "image/png" && $0.width == 3 && $0.height == 2 })
        #expect(attached.first?.id.hasPrefix("msg_1/md0@") == true)
        // Only replies: what you typed is left alone.
        #expect(messages[1].images.isEmpty)
    }

    @Test func aSecondReadDoesNotAttachTwice() throws {
        let (folder, transcript) = try stage()
        defer { try? FileManager.default.removeItem(at: folder) }
        var messages = [TranscriptMessage(id: "m", role: .assistant, text: "![a](build/review/compare shot.png)\n![b](build/review/compare shot.png)")]
        MarkdownImages.attach(&messages, transcript: transcript.path)
        MarkdownImages.attach(&messages, transcript: transcript.path)
        #expect(messages[0].images.count == 1)
    }
}
