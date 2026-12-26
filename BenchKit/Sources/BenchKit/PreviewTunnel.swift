import Foundation

// Previews: the phone opens a dev server running on the Mac, like
// `localhost:5173`, in its own browser. It listens on that port on its own
// loopback and carries each TCP connection the browser makes to the Mac as
// a stream inside the companion connection, the way `ssh -L` forwards a
// port. The Mac connects each stream to 127.0.0.1 on that port, but only
// for a port it found listening under one of its own tabs.
//
// `TunnelFrame` is what goes over the wire, in `ClientMessage.tunnel` and
// `ServerMessage.tunnel`. `TunnelMux` is the bookkeeping both apps share:
// streams, flow control and closing. It does no networking itself, so the
// apps can drive it from whatever sockets they have and tests can wire two
// of them back to back.

extension CompanionFeature {
    /// Opening a Mac's dev servers on the phone through tunnel streams
    /// (`ClientMessage.tunnel`, `ServerMessage.tunnel`).
    public static let previews = "previews"
}

/// A server listening under one of a project's tabs on the Mac, which a
/// preview can open.
public struct CompanionDevServer: Codable, Sendable, Hashable, Identifiable {
    public var port: Int
    /// The title of the tab it's running in.
    public var tabTitle: String?

    public var id: Int { port }

    public init(port: Int, tabTitle: String? = nil) {
        self.port = port
        self.tabTitle = tabTitle
    }
}

/// A link to a server on the Mac's own machine, like
/// `http://localhost:5173/about`, which a preview can open.
public struct PreviewLink: Sendable, Hashable {
    public var port: Int
    /// The path and query, like "/about?tab=2". Empty for the top.
    public var path: String

    private static let localHosts: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"]

    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host()?.lowercased(), Self.localHosts.contains(host),
              let port = url.port, (1...65535).contains(port) else { return nil }
        var path = url.path(percentEncoded: true)
        if let query = url.query(percentEncoded: true) { path += "?\(query)" }
        self.port = port
        self.path = path == "/" ? "" : path
    }
}

/// One step of a tunnel stream. Streams are opened by the phone only; the
/// rest go both ways.
public enum TunnelFrame: Codable, Sendable, Hashable {
    /// Phone to Mac: connect stream `id` to this port on the Mac.
    case open(id: UInt32, port: Int)
    /// Mac to phone: stream `id` is connected, or `problem` says why not
    /// (and the stream is over).
    case opened(id: UInt32, problem: String?)
    /// Bytes for the other side's end of the stream.
    case data(id: UInt32, bytes: Data)
    /// The other side has passed on this many more of your bytes, so you
    /// may send that many more.
    case ack(id: UInt32, count: Int)
    /// The stream is over. Data sent before it still counts.
    case close(id: UInt32, problem: String?)

    public var streamID: UInt32 {
        switch self {
        case .open(let id, _), .opened(let id, _), .data(let id, _), .ack(let id, _), .close(let id, _): id
        }
    }
}

/// Streams over the companion connection, for either side. Not thread
/// safe: its owner calls it from one place (the main actor, say).
///
/// Writing: `send` buffers bytes for a stream and `nextFrames` hands back
/// what may go out now. Each stream may have at most `window` bytes the
/// other side hasn't acknowledged, so a big download can't fill the
/// connection and keep chat messages waiting, and `nextFrames` takes
/// streams in turn so one page's bundle can't starve another request.
///
/// Reading: `receive` turns frames into events. Once the owner has written
/// a stream's bytes to its socket it calls `consumed`, which earns the
/// other side more room.
public struct TunnelMux: Sendable {
    /// The most bytes in one data frame. Small enough that a chat message
    /// never waits long behind one.
    public static let chunkSize = 64 * 1024
    /// The most unacknowledged bytes a stream may have in flight.
    public static let window = 512 * 1024
    /// Consumed bytes are acknowledged once this many have built up, so a
    /// busy stream doesn't send an ack for every frame. Well under the
    /// window, so the sender is never left waiting for one.
    public static let ackThreshold = window / 4

    /// What a frame from the other side means for the owner.
    public enum Event: Sendable, Equatable {
        /// Mac only: connect a new stream to this port, then `accept` or `refuse` it.
        case open(id: UInt32, port: Int)
        /// Phone only: the Mac connected the stream.
        case connected(id: UInt32)
        /// Bytes to write to the stream's socket. Call `consumed` once written.
        case data(id: UInt32, bytes: Data)
        /// The stream is over: close its socket after writing what came before.
        /// `problem` is nil for an ordinary close.
        case closed(id: UInt32, problem: String?)
    }

    private struct Stream: Sendable {
        var port: Int
        /// Bytes waiting to go out.
        var pending = Data()
        /// Bytes sent that the other side hasn't acknowledged.
        var inFlight = 0
        /// Bytes written to our socket that we haven't acknowledged yet.
        var unacked = 0
        /// Close once `pending` is sent, with `closeProblem`.
        var isClosing = false
        var closeProblem: String?
    }

    private var streams: [UInt32: Stream] = [:]
    /// Control frames (open, opened, ack, close) go ahead of data.
    private var control: [TunnelFrame] = []
    /// Streams in the order `nextFrames` serves them.
    private var turn: [UInt32] = []
    private var nextID: UInt32 = 1

    public init() {}

    /// The streams that are open.
    public var streamIDs: Set<UInt32> { Set(streams.keys) }

    /// True when there's something for `nextFrames` to hand back.
    public var hasFramesToSend: Bool {
        !control.isEmpty || streams.values.contains { canSend($0) || ($0.isClosing && $0.pending.isEmpty) }
    }

    // MARK: Opening

    /// Phone: start a stream to a port on the Mac. Bytes may be sent on it
    /// right away; the Mac holds them until it's connected.
    public mutating func open(port: Int) -> UInt32 {
        let id = nextID
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        streams[id] = Stream(port: port)
        turn.append(id)
        control.append(.open(id: id, port: port))
        return id
    }

    /// Mac: the stream's socket is connected.
    public mutating func accept(_ id: UInt32) {
        guard streams[id] != nil else { return }
        control.append(.opened(id: id, problem: nil))
    }

    /// Mac: the stream can't be connected. It's over.
    public mutating func refuse(_ id: UInt32, problem: String) {
        guard streams.removeValue(forKey: id) != nil else { return }
        turn.removeAll { $0 == id }
        control.append(.opened(id: id, problem: problem))
    }

    // MARK: Writing

    /// Bytes read from the stream's socket, to send to the other side.
    public mutating func send(_ bytes: Data, on id: UInt32) {
        guard !bytes.isEmpty, var stream = streams[id], !stream.isClosing else { return }
        stream.pending.append(bytes)
        streams[id] = stream
    }

    /// Bytes waiting to go out on a stream. The owner stops reading its
    /// socket while this is more than `window`, so a fast server can't
    /// fill memory faster than the connection drains it.
    public func pendingBytes(on id: UInt32) -> Int { streams[id]?.pending.count ?? 0 }

    /// End a stream from this side: what's already been sent with `send`
    /// still goes first.
    public mutating func close(_ id: UInt32, problem: String? = nil) {
        guard var stream = streams[id], !stream.isClosing else { return }
        stream.isClosing = true
        stream.closeProblem = problem
        streams[id] = stream
    }

    /// Frames to send now, control first, then data from each stream in
    /// turn, up to about `limit` bytes of data. Call again after acks
    /// arrive or more is sent.
    public mutating func nextFrames(limit: Int = .max) -> [TunnelFrame] {
        var frames = control
        control.removeAll()
        var budget = limit
        var progress = true
        while budget > 0, progress {
            progress = false
            for id in turn {
                guard budget > 0, var stream = streams[id], canSend(stream) else { continue }
                let room = min(Self.chunkSize, Self.window - stream.inFlight, budget, stream.pending.count)
                let chunk = Data(stream.pending.prefix(room))
                stream.pending.removeFirst(room)
                stream.inFlight += room
                streams[id] = stream
                budget -= room
                frames.append(.data(id: id, bytes: chunk))
                progress = true
            }
        }
        // The next call starts one stream further on, so a short limit
        // doesn't always serve the same stream first.
        if turn.count > 1 { turn.append(turn.removeFirst()) }
        for id in turn {
            guard let stream = streams[id], stream.isClosing, stream.pending.isEmpty else { continue }
            frames.append(.close(id: id, problem: stream.closeProblem))
            forget(id)
        }
        return frames
    }

    private func canSend(_ stream: Stream) -> Bool {
        !stream.pending.isEmpty && stream.inFlight < Self.window
    }

    // MARK: Reading

    /// A frame from the other side, as events for the owner.
    public mutating func receive(_ frame: TunnelFrame) -> [Event] {
        switch frame {
        case .open(let id, let port):
            // A stream id the phone reused while the old one is still open
            // means the phone lost track of it: start over.
            var events: [Event] = []
            if streams[id] != nil {
                forget(id)
                events.append(.closed(id: id, problem: "The stream was opened again."))
            }
            streams[id] = Stream(port: port)
            turn.append(id)
            return events + [.open(id: id, port: port)]
        case .opened(let id, let problem):
            guard streams[id] != nil else { return [] }
            if let problem {
                forget(id)
                return [.closed(id: id, problem: problem)]
            }
            return [.connected(id: id)]
        case .data(let id, let bytes):
            guard streams[id] != nil, !bytes.isEmpty else { return [] }
            return [.data(id: id, bytes: bytes)]
        case .ack(let id, let count):
            guard var stream = streams[id] else { return [] }
            stream.inFlight = max(0, stream.inFlight - count)
            streams[id] = stream
            return []
        case .close(let id, let problem):
            guard streams[id] != nil else { return [] }
            forget(id)
            return [.closed(id: id, problem: problem)]
        }
    }

    /// The owner wrote this many of a stream's received bytes to its socket.
    public mutating func consumed(_ count: Int, on id: UInt32) {
        guard count > 0, var stream = streams[id] else { return }
        stream.unacked += count
        if stream.unacked >= Self.ackThreshold {
            control.append(.ack(id: id, count: stream.unacked))
            stream.unacked = 0
        }
        streams[id] = stream
    }

    /// The companion connection dropped: every stream is over. Returns
    /// their ids so the owner can close their sockets.
    public mutating func reset() -> [UInt32] {
        let ids = turn
        streams.removeAll()
        turn.removeAll()
        control.removeAll()
        return ids
    }

    /// The port a stream was opened to.
    public func port(of id: UInt32) -> Int? { streams[id]?.port }

    private mutating func forget(_ id: UInt32) {
        streams.removeValue(forKey: id)
        turn.removeAll { $0 == id }
    }
}
