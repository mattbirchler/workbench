import BenchKit
import Foundation
import Network

/// The Mac's end of one client's previews: each tunnel stream the phone
/// opens becomes a TCP connection to `localhost` on that port, and bytes are
/// passed both ways through a `TunnelMux`.
///
/// Only ports that `PortScanner` found listening under one of Workbench's
/// tabs are connected, so a paired phone can reach the dev servers you
/// started here and nothing else on this Mac.
///
/// Tunnel frames share the connection with everything else the client gets,
/// so at most `socketBudget` bytes of them wait in it at once: a page's
/// bundle can't hold a chat message up for long.
final class PreviewTunnels {
    /// Bytes of tunnel frames handed to the connection and not yet written.
    static let socketBudget = 256 * 1024

    private final class Socket {
        let connection: NWConnection
        let port: Int
        var isReady = false
        /// Bytes from the phone, held until the connection is ready.
        var waiting: [Data] = []
        /// Reading stopped because the mux has a window's worth to send.
        var isPaused = false

        init(connection: NWConnection, port: Int) {
            self.connection = connection
            self.port = port
        }
    }

    private var mux = TunnelMux()
    private var sockets: [UInt32: Socket] = [:]
    private var unsent = 0
    private let send: (TunnelFrame, @escaping @MainActor () -> Void) -> Void
    private let check: (Int) -> String?

    /// `send` puts a frame on the client's connection and calls back once
    /// it's written. `check` says why a port may not be connected, or nil
    /// when it may.
    init(send: @escaping (TunnelFrame, @escaping @MainActor () -> Void) -> Void, check: @escaping (Int) -> String?) {
        self.send = send
        self.check = check
    }

    /// How many streams are open, for tests and the status line.
    var streamCount: Int { sockets.count }

    /// A frame from the phone.
    func receive(_ frame: TunnelFrame) {
        for event in mux.receive(frame) {
            switch event {
            case .open(let id, let port):
                open(id, port: port)
            case .data(let id, let bytes):
                write(bytes, to: id)
            case .closed(let id, _):
                finish(id)
            case .connected:
                break
            }
        }
        pump()
    }

    /// The client went away: every stream is over.
    func reset() {
        _ = mux.reset()
        for socket in sockets.values { socket.connection.cancel() }
        sockets.removeAll()
    }

    // MARK: Streams

    private func open(_ id: UInt32, port: Int) {
        if let old = sockets.removeValue(forKey: id) { old.connection.cancel() }
        if let problem = (1...65535).contains(port) ? check(port) : "There's no port \(port)." {
            mux.refuse(id, problem: problem)
            return
        }
        // By name, so a server listening only on ::1, as Node often does
        // for "localhost", is found as well as one on 127.0.0.1.
        let connection = NWConnection(host: "localhost", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        let socket = Socket(connection: connection, port: port)
        sockets[id] = socket
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.changed(id, socket: socket, to: state) }
        }
        connection.start(queue: .main)
    }

    private func changed(_ id: UInt32, socket: Socket, to state: NWConnection.State) {
        guard sockets[id] === socket else { return }
        switch state {
        case .ready:
            socket.isReady = true
            mux.accept(id)
            for bytes in socket.waiting { write(bytes, to: id) }
            socket.waiting = []
            read(id)
        case .waiting, .failed:
            // Waiting means TCP was refused and Network would try again
            // later. Nothing is listening: say so now instead.
            if socket.isReady {
                mux.close(id, problem: "The server on port \(socket.port) closed the connection.")
            } else {
                mux.refuse(id, problem: "Nothing is answering on port \(socket.port).")
            }
            sockets[id] = nil
            socket.connection.cancel()
        default:
            return
        }
        pump()
    }

    private func write(_ bytes: Data, to id: UInt32) {
        guard let socket = sockets[id] else { return }
        guard socket.isReady else {
            socket.waiting.append(bytes)
            return
        }
        let count = bytes.count
        socket.connection.send(content: bytes, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.mux.consumed(count, on: id)
                self.pump()
            }
        })
    }

    private func read(_ id: UInt32) {
        guard let socket = sockets[id] else { return }
        socket.isPaused = false
        socket.connection.receive(minimumIncompleteLength: 1, maximumLength: TunnelMux.chunkSize) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, self.sockets[id] === socket else { return }
                if let data, !data.isEmpty { self.mux.send(data, on: id) }
                if isComplete || error != nil {
                    // The server is done; what it sent still goes first.
                    self.mux.close(id)
                    self.sockets[id] = nil
                    socket.connection.cancel()
                } else if self.mux.pendingBytes(on: id) >= TunnelMux.window {
                    socket.isPaused = true
                } else {
                    self.read(id)
                }
                self.pump()
            }
        }
    }

    /// The phone closed the stream.
    private func finish(_ id: UInt32) {
        guard let socket = sockets.removeValue(forKey: id) else { return }
        guard socket.isReady else {
            socket.connection.cancel()
            return
        }
        // Writes already sent go first, then the end of the stream.
        socket.connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            socket.connection.cancel()
        })
    }

    // MARK: Sending

    /// Sends what the mux has, keeping under the budget, and starts reading
    /// again on streams that have drained.
    private func pump() {
        while unsent < Self.socketBudget {
            let frames = mux.nextFrames(limit: Self.socketBudget - unsent)
            if frames.isEmpty { break }
            for frame in frames {
                let size = if case .data(_, let bytes) = frame { bytes.count } else { 64 }
                unsent += size
                send(frame) { [weak self] in
                    guard let self else { return }
                    self.unsent -= size
                    self.pump()
                }
            }
        }
        for (id, socket) in sockets where socket.isPaused && mux.pendingBytes(on: id) < TunnelMux.window {
            read(id)
        }
    }
}
