import Foundation
import Testing
@testable import BenchKit

/// A phone's mux and a Mac's mux wired back to back, every frame going
/// through the companion protocol's JSON as it would on the wire.
private struct Pair {
    var phone = TunnelMux()
    var mac = TunnelMux()
    /// Bytes each side's sockets received, by stream.
    var phoneGot: [UInt32: Data] = [:]
    var macGot: [UInt32: Data] = [:]
    var phoneEvents: [TunnelMux.Event] = []
    var macEvents: [TunnelMux.Event] = []
    /// When false, the sockets don't write what arrives, so nothing is
    /// acknowledged: a slow reader.
    var macConsumes = true
    var phoneConsumes = true
    /// Frames each side sent, for checking sizes.
    var sent: [TunnelFrame] = []

    /// Sends what each side has until neither has anything more.
    /// The Mac accepts every open. Returns how many rounds it took.
    @discardableResult
    mutating func pump(limit: Int = .max, maxRounds: Int = 10_000) throws -> Int {
        var rounds = 0
        while (phone.hasFramesToSend || mac.hasFramesToSend), rounds < maxRounds {
            rounds += 1
            for frame in phone.nextFrames(limit: limit) {
                sent.append(frame)
                let data = try CompanionCoding.encoder.encode(ClientMessage.tunnel(frame))
                guard case .tunnel(let back) = try CompanionCoding.decoder.decode(ClientMessage.self, from: data) else {
                    Issue.record("not a tunnel message"); return rounds
                }
                for event in mac.receive(back) {
                    macEvents.append(event)
                    switch event {
                    case .open(let id, _): mac.accept(id)
                    case .data(let id, let bytes):
                        macGot[id, default: Data()].append(bytes)
                        if macConsumes { mac.consumed(bytes.count, on: id) }
                    default: break
                    }
                }
            }
            for frame in mac.nextFrames(limit: limit) {
                sent.append(frame)
                let data = try CompanionCoding.encoder.encode(ServerMessage.tunnel(frame))
                guard case .tunnel(let back) = try CompanionCoding.decoder.decode(ServerMessage.self, from: data) else {
                    Issue.record("not a tunnel message"); return rounds
                }
                for event in phone.receive(back) {
                    phoneEvents.append(event)
                    if case .data(let id, let bytes) = event {
                        phoneGot[id, default: Data()].append(bytes)
                        if phoneConsumes { phone.consumed(bytes.count, on: id) }
                    }
                }
            }
        }
        return rounds
    }
}

private func bytes(_ count: Int, seed: UInt8 = 0) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
}

@Suite struct PreviewTunnelTests {
    @Test func openConnectsAndCarriesBytesBothWays() throws {
        var pair = Pair()
        let id = pair.phone.open(port: 5173)
        pair.phone.send(Data("GET / HTTP/1.1\r\nHost: localhost:5173\r\n\r\n".utf8), on: id)
        try pair.pump()
        #expect(pair.macEvents.first == .open(id: id, port: 5173))
        #expect(pair.phoneEvents.first == .connected(id: id))
        #expect(pair.macGot[id] == Data("GET / HTTP/1.1\r\nHost: localhost:5173\r\n\r\n".utf8))

        pair.mac.send(Data("HTTP/1.1 200 OK\r\n\r\nhello".utf8), on: id)
        try pair.pump()
        #expect(pair.phoneGot[id] == Data("HTTP/1.1 200 OK\r\n\r\nhello".utf8))
    }

    @Test func largeDownloadArrivesWholeInSmallFrames() throws {
        var pair = Pair()
        let id = pair.phone.open(port: 3000)
        try pair.pump()
        let bundle = bytes(5 * 1024 * 1024 + 123)
        pair.mac.send(bundle, on: id)
        try pair.pump()
        #expect(pair.phoneGot[id] == bundle)
        for case .data(_, let chunk) in pair.sent {
            #expect(chunk.count <= TunnelMux.chunkSize)
        }
    }

    @Test func manyStreamsStayApart() throws {
        var pair = Pair()
        let ids = (0..<20).map { _ in pair.phone.open(port: 5173) }
        #expect(Set(ids).count == 20)
        for (i, id) in ids.enumerated() { pair.phone.send(bytes(1000 + i * 4000, seed: UInt8(i)), on: id) }
        try pair.pump()
        for (i, id) in ids.enumerated() {
            #expect(pair.macGot[id] == bytes(1000 + i * 4000, seed: UInt8(i)))
            pair.mac.send(bytes(200_000 + i, seed: UInt8(i + 1)), on: id)
        }
        try pair.pump()
        for (i, id) in ids.enumerated() {
            #expect(pair.phoneGot[id] == bytes(200_000 + i, seed: UInt8(i + 1)))
        }
    }

    @Test func slowReaderStopsTheSenderAtTheWindow() throws {
        var pair = Pair()
        let id = pair.phone.open(port: 5173)
        try pair.pump()
        pair.phoneConsumes = false
        pair.mac.send(bytes(2 * 1024 * 1024), on: id)
        try pair.pump()
        #expect(pair.phoneGot[id]?.count == TunnelMux.window)
        #expect(pair.mac.pendingBytes(on: id) == 2 * 1024 * 1024 - TunnelMux.window)
        #expect(!pair.mac.hasFramesToSend)

        // The reader catches up: the rest flows.
        pair.phoneConsumes = true
        pair.phone.consumed(TunnelMux.window, on: id)
        try pair.pump()
        #expect(pair.phoneGot[id] == bytes(2 * 1024 * 1024))
    }

    @Test func smallExchangesNeverWaitForAnAck() throws {
        // Many small requests and responses on one stream, fewer bytes each
        // than the ack threshold: nothing is acknowledged, nothing stalls.
        var pair = Pair()
        let id = pair.phone.open(port: 5173)
        try pair.pump()
        for i in 0..<300 {
            pair.phone.send(bytes(500, seed: UInt8(i % 250)), on: id)
            pair.mac.send(bytes(1500, seed: UInt8(i % 250)), on: id)
            try pair.pump()
        }
        #expect(pair.macGot[id]?.count == 300 * 500)
        #expect(pair.phoneGot[id]?.count == 300 * 1500)
    }

    @Test func limitSharesTheConnectionBetweenStreams() throws {
        var pair = Pair()
        let a = pair.phone.open(port: 5173), b = pair.phone.open(port: 5173)
        try pair.pump()
        pair.mac.send(bytes(400_000), on: a)
        pair.mac.send(bytes(400_000), on: b)
        let frames = pair.mac.nextFrames(limit: 2 * TunnelMux.chunkSize)
        let ids = frames.compactMap { frame -> UInt32? in
            if case .data(let id, _) = frame { return id } else { return nil }
        }
        #expect(Set(ids) == [a, b])
    }

    @Test func closeSendsWhatWasQueuedFirst() throws {
        var pair = Pair()
        let id = pair.phone.open(port: 5173)
        try pair.pump()
        pair.mac.send(bytes(300_000), on: id)
        pair.mac.close(id)
        pair.mac.send(Data("too late".utf8), on: id)
        try pair.pump()
        #expect(pair.phoneGot[id] == bytes(300_000))
        #expect(pair.phoneEvents.last == .closed(id: id, problem: nil))
        #expect(pair.phone.streamIDs.isEmpty)
        #expect(pair.mac.streamIDs.isEmpty)
    }

    @Test func refusedStreamClosesOnThePhoneWithTheReason() throws {
        var phone = TunnelMux(), mac = TunnelMux()
        let id = phone.open(port: 22)
        for frame in phone.nextFrames() {
            for case .open(let opened, _) in mac.receive(frame) { mac.refuse(opened, problem: "Port 22 isn't a dev server.") }
        }
        var events: [TunnelMux.Event] = []
        for frame in mac.nextFrames() { events += phone.receive(frame) }
        #expect(events == [.closed(id: id, problem: "Port 22 isn't a dev server.")])
        #expect(phone.streamIDs.isEmpty)
        #expect(mac.streamIDs.isEmpty)
    }

    @Test func framesForUnknownStreamsAreIgnored() {
        var mux = TunnelMux()
        #expect(mux.receive(.data(id: 9, bytes: Data([1]))).isEmpty)
        #expect(mux.receive(.ack(id: 9, count: 10)).isEmpty)
        #expect(mux.receive(.close(id: 9, problem: nil)).isEmpty)
        #expect(mux.receive(.opened(id: 9, problem: nil)).isEmpty)
    }

    @Test func macIgnoresBytesForAStreamItHasNotHeardOpen() {
        var mac = TunnelMux()
        mac.send(Data([1, 2, 3]), on: 1)
        #expect(!mac.hasFramesToSend)
    }

    @Test func reopenedIDClosesTheOldStream() {
        var mac = TunnelMux()
        _ = mac.receive(.open(id: 4, port: 5173))
        let events = mac.receive(.open(id: 4, port: 3000))
        #expect(events.count == 2)
        #expect(events.last == .open(id: 4, port: 3000))
        #expect(mac.port(of: 4) == 3000)
    }

    @Test func resetEndsEveryStream() {
        var phone = TunnelMux()
        let a = phone.open(port: 1), b = phone.open(port: 2)
        phone.send(Data([1, 2, 3]), on: a)
        #expect(Set(phone.reset()) == [a, b])
        #expect(phone.streamIDs.isEmpty)
        #expect(!phone.hasFramesToSend)
    }

    @Test func macOffersPreviewsOnlyByName() throws {
        // The feature's name is part of the protocol: older phones and Macs
        // match on it.
        #expect(CompanionFeature.previews == "previews")
        let data = try CompanionCoding.encoder.encode(TunnelFrame.data(id: 1, bytes: Data([0, 255])))
        #expect(try CompanionCoding.decoder.decode(TunnelFrame.self, from: data) == .data(id: 1, bytes: Data([0, 255])))
    }

    @Test func localLinksOpenInAPreview() {
        #expect(PreviewLink(URL(string: "http://localhost:5173")!) == PreviewLink(URL(string: "http://127.0.0.1:5173/")!))
        let deep = PreviewLink(URL(string: "http://localhost:3000/settings/profile?tab=2")!)
        #expect(deep?.port == 3000)
        #expect(deep?.path == "/settings/profile?tab=2")
        #expect(PreviewLink(URL(string: "http://[::1]:8080/a")!)?.path == "/a")
        #expect(PreviewLink(URL(string: "http://0.0.0.0:4321")!)?.port == 4321)
        #expect(PreviewLink(URL(string: "HTTP://LOCALHOST:5173/")!)?.port == 5173)
    }

    @Test func otherLinksDont() {
        #expect(PreviewLink(URL(string: "https://example.com:5173")!) == nil)
        #expect(PreviewLink(URL(string: "http://localhost")!) == nil)
        #expect(PreviewLink(URL(string: "file:///Users/me/index.html")!) == nil)
        #expect(PreviewLink(URL(string: "ws://localhost:5173")!) == nil)
        #expect(PreviewLink(URL(string: "http://my-mac.local:5173")!) == nil)
    }
}
