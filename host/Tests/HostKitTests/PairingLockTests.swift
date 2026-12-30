import BenchKit
import XCTest
@testable import HostKit

/// Guessing at the pairing code is slowed down, and replacing the code
/// shuts out everyone who had the old one.
final class PairingLockTests: XCTestCase {
    private var folder: URL!
    private var server: HostServer!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("host-pairing-\(UUID().uuidString)")
        let paths = HostPaths(root: folder)
        try paths.prepare()
        let store = HostStore(file: paths.store)
        server = HostServer(store: store, sessions: HostSessions(paths: paths, store: store),
                            pairing: HostPairing(token: "right-code"), name: "box", version: "test")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private final class Line {
        var replies: [String] = []
        var closed = false
    }

    /// Connects, says hello with `code`, and reports what came back.
    private func hello(_ code: String, from address: String?) throws -> Line {
        let line = Line()
        let client = HostClient(
            address: address,
            send: { data in
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                line.replies.append(object?.keys.first ?? "?")
            },
            close: { line.closed = true })
        server.connected(client)
        server.received(try CompanionCoding.encoder.encode(ClientMessage.hello(token: code, device: "Test")), from: client)
        return line
    }

    /// A device that connects just after a change is sent the new list, and
    /// the ones already here still have to hear about it.
    func testADeviceConnectingDoesntHideAChangeFromTheOthers() throws {
        let first = try hello("right-code", from: "100.64.0.1")
        XCTAssertEqual(first.replies.filter { $0 == "projects" }.count, 1)
        guard case .added = server.store.addProject(path: folder.path) else { return XCTFail("no project") }
        let second = try hello("right-code", from: "100.64.0.2")
        server.sessions.onChange?()
        XCTAssertEqual(first.replies.filter { $0 == "projects" }.count, 2)
        // It was told when it connected, so it isn't told again.
        XCTAssertEqual(second.replies.filter { $0 == "projects" }.count, 1)
    }

    func testTheRightCodeIsWelcomed() throws {
        let line = try hello("right-code", from: "100.64.0.1")
        XCTAssertEqual(line.replies.first, "welcome")
        XCTAssertFalse(line.closed)
        XCTAssertEqual(server.connectedDevices, ["Test"])
    }

    func testWrongCodesGetAnAddressIgnored() throws {
        for _ in 0..<HelloThrottle.limit {
            XCTAssertEqual(try hello("a-guess", from: "100.64.0.9").replies, ["error"])
        }
        // Now even the right code from there gets no answer at all.
        let blocked = try hello("right-code", from: "100.64.0.9")
        XCTAssertEqual(blocked.replies, [])
        XCTAssertTrue(blocked.closed)
        // Everyone else carries on.
        XCTAssertEqual(try hello("right-code", from: "100.64.0.1").replies.first, "welcome")
    }

    func testTheRelayIsNotCountedByAddress() throws {
        // Its room key was checked on the way in, and it has no address.
        for _ in 0..<(HelloThrottle.limit + 2) {
            XCTAssertEqual(try hello("a-guess", from: nil).replies, ["error"])
        }
        XCTAssertEqual(try hello("right-code", from: nil).replies.first, "welcome")
    }

    func testReplacingTheCodeDisconnectsEveryone() throws {
        let phone = try hello("right-code", from: "100.64.0.1")
        XCTAssertFalse(phone.closed)

        var fresh = server.pairing
        fresh.relayKey = RelayRoom.make().key
        let oldRoom = fresh.relayKey
        fresh.replaceCode()
        XCTAssertNotEqual(fresh.token, "right-code")
        XCTAssertNotEqual(fresh.relayKey, oldRoom)
        server.use(fresh)

        XCTAssertTrue(phone.closed)
        XCTAssertEqual(server.connectedDevices, [])
        XCTAssertEqual(try hello(fresh.token, from: "100.64.0.1").replies.first, "welcome")

        // A device still sending the old code is turned away, but it's a
        // device that hasn't paired again, not a guesser.
        for _ in 0..<(HelloThrottle.limit + 2) {
            XCTAssertEqual(try hello("right-code", from: "100.64.0.2").replies, ["error"])
        }
        XCTAssertEqual(try hello(fresh.token, from: "100.64.0.2").replies.first, "welcome")
    }

    func testAnUnchangedPairingFileDisconnectsNobody() throws {
        let phone = try hello("right-code", from: "100.64.0.1")
        var same = server.pairing
        same.hostName = "box.example.ts.net"
        server.use(same)
        XCTAssertFalse(phone.closed)
    }

    func testOnlyAProxyOnThisMachineIsBelievedAboutAddresses() {
        // Tailscale Serve connects from this machine and says who it's for.
        XCTAssertEqual(WebSocketListener.clientAddress(peer: "127.0.0.1", forwardedFor: "100.64.0.7"), "100.64.0.7")
        // The proxy's own entry is the last one; earlier ones came from the caller.
        XCTAssertEqual(WebSocketListener.clientAddress(peer: "::1", forwardedFor: "1.2.3.4, 100.64.0.7"), "100.64.0.7")
        XCTAssertEqual(WebSocketListener.clientAddress(peer: "127.0.0.1", forwardedFor: nil), "127.0.0.1")
        // Anyone else could put anything in that header.
        XCTAssertEqual(WebSocketListener.clientAddress(peer: "192.168.1.20", forwardedFor: "100.64.0.7"), "192.168.1.20")
    }

    func testCodesAreComparedWhole() {
        XCTAssertTrue(constantTimeEquals("abc", "abc"))
        XCTAssertFalse(constantTimeEquals("abc", "abd"))
        XCTAssertFalse(constantTimeEquals("abc", "abcd"))
        XCTAssertFalse(constantTimeEquals("", "abc"))
    }
}
