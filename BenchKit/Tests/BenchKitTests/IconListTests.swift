import Foundation
import Testing
@testable import BenchKit

/// The Mac says which icons there are, and a device keeps the ones it has.
@MainActor
struct IconListTests {
    private let a = UUID(), b = UUID(), gone = UUID()

    @Test func keepsWhatsListedAndAddsWhatArrives() {
        let client = CompanionClient(deviceName: "Test")
        client.apply(.icons([a: Data([1]), b: Data([2]), gone: Data([3])]))
        client.apply(.iconList([a: IconHash.of(Data([1])), b: IconHash.of(Data([9]))]))
        // The changed one stays up until the new one comes.
        #expect(client.icons == [a: Data([1]), b: Data([2])])
        client.apply(.someIcons([b: Data([9])]))
        #expect(client.icons == [a: Data([1]), b: Data([9])])
    }

    /// What older apps send, and what newer ones send to older Macs.
    @Test func helloReadsWithAndWithoutWhatTheDeviceAccepts() throws {
        let old = Data(#"{"hello":{"token":"t","device":"d"}}"#.utf8)
        guard case .hello("t", "d", nil) = try CompanionCoding.decoder.decode(ClientMessage.self, from: old) else {
            Issue.record("an old hello didn't read")
            return
        }
        // An older Mac decodes a hello with just these two.
        enum OldMessage: Codable { case hello(token: String, device: String) }
        let new = try CompanionCoding.encoder.encode(ClientMessage.hello(token: "t", device: "d", accepts: CompanionClient.accepts))
        guard case .hello("t", "d") = try CompanionCoding.decoder.decode(OldMessage.self, from: new) else {
            Issue.record("an old Mac can't read the new hello")
            return
        }
    }
}
