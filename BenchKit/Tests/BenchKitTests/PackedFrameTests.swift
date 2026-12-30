import Foundation
import Testing
@testable import BenchKit

@Suite struct PackedFrameTests {
    private let long = Data(String(repeating: #"{"name":"Workbench","activity":"working"},"#, count: 500).utf8)

    @Test func comesBackTheSameAndSmaller() {
        let packed = PackedFrame.pack(long)
        #expect(packed.first == PackedFrame.marker)
        #expect(packed.count < long.count / 10)
        #expect(PackedFrame.unpack(packed) == long)
        // A slice, whose indexes don't start at zero.
        #expect(PackedFrame.unpack((Data([9, 9]) + packed).dropFirst(2)) == long)
    }

    @Test func smallAndNoisyOnesGoAsTheyAre() {
        let small = Data(#"{"pong":{}}"#.utf8)
        #expect(PackedFrame.pack(small) == small)
        #expect(PackedFrame.unpack(small) == small)
        let noise = Data((0..<5000).map { _ in UInt8.random(in: 2...255) })
        #expect(PackedFrame.pack(noise) == noise)
    }

    @Test func damagedOnesDontOpen() {
        let packed = PackedFrame.pack(long)
        #expect(PackedFrame.unpack(packed.prefix(packed.count / 2)) == nil)
        #expect(PackedFrame.unpack(packed.prefix(3)) == nil)
        // One that says it's shorter than it is, or enormous.
        #expect(PackedFrame.unpack(packed.prefix(1) + Data([0, 0, 0, 10]) + packed.dropFirst(5)) == nil)
        #expect(PackedFrame.unpack(packed.prefix(1) + Data([255, 255, 255, 255]) + packed.dropFirst(5)) == nil)
    }

    @Test func realPicturesInJSONStillShrink() throws {
        // Base64 spends eight bits on six, which is most of what's won back.
        let picture = Data((0..<60_000).map { _ in UInt8.random(in: 0...255) })
        let message = try CompanionCoding.encoder.encode(ServerMessage.someIcons([UUID(): picture]))
        let packed = PackedFrame.pack(message)
        #expect(packed.count < message.count * 8 / 10)
        #expect(PackedFrame.unpack(packed) == message)
    }
}
