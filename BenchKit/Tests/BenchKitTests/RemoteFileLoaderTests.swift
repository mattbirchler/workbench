import AVFoundation
import Foundation
import Testing
@testable import BenchKit

/// The system player reading a file that only comes in parts.
@MainActor
struct RemoteFileLoaderTests {
    /// Three seconds of quiet, as a WAV file.
    private static let sound: Data = {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(count: 44_100 * 2 * 3)
        var file = Data("RIFF".utf8)
        file += bytes(UInt32(36 + samples.count))
        file += Data("WAVEfmt ".utf8)
        file += bytes(UInt32(16))
        // Plain samples, one channel, 44.1 kHz, 16 bits.
        for value in [UInt16(1), 1] { file += bytes(value) }
        for value in [UInt32(44_100), 88_200] { file += bytes(value) }
        for value in [UInt16(2), 16] { file += bytes(value) }
        file += Data("data".utf8)
        file += bytes(UInt32(samples.count))
        return file + samples
    }()

    private static func part(_ offset: Int, _ length: Int, version: String = "1") -> FilePart {
        // Small parts, so a file takes plenty of them.
        let data = sound.dropFirst(offset).prefix(min(length, 20_000))
        return FilePart(total: sound.count, version: version, data: Data(data))
    }

    /// Reads all of the sound, and says how many bytes came out.
    private func read(_ asset: AVURLAsset) async throws -> Int {
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        // Off the main thread, which is where the loader answers.
        nonisolated(unsafe) let samples = output
        return await Task.detached {
            var count = 0
            while let buffer = samples.copyNextSampleBuffer() { count += CMSampleBufferGetTotalSampleSize(buffer) }
            return count
        }.value
    }

    @Test(.timeLimit(.minutes(1))) func carriesOnAfterTheConnectionDrops() async throws {
        var calls = 0
        let loader = RemoteFileLoader(path: "sounds/quiet.wav", version: "1") { offset, length in
            calls += 1
            if calls.isMultiple(of: 5) { throw FilePartError.disconnected }
            return Self.part(offset, length)
        }
        let asset = loader.asset()
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.load(.duration).seconds == 3)
        #expect(try await read(asset) == 44_100 * 2 * 3)
        #expect(calls > 5)
        loader.cancel()
    }

    @Test(.timeLimit(.minutes(1))) func aNewerCopyIsNotMixedIn() async throws {
        let loader = RemoteFileLoader(path: "quiet.wav", version: "1") { offset, length in Self.part(offset, length, version: "2") }
        let asset = loader.asset()
        let playable = (try? await asset.load(.isPlayable)) ?? false
        #expect(!playable)
        loader.cancel()
    }
}
