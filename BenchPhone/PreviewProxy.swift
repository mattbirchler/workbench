import BenchKit
import Foundation
import Network
import Observation
import os

/// Opens the Mac's dev servers on this phone, the way `ssh -L` forwards a
/// port: for each server you preview it listens on that same port on the
/// phone's own loopback, and carries every connection the browser makes
/// there to the Mac as a tunnel stream inside the companion connection.
/// The Mac connects each stream to the server, so the page loads at
/// `http://localhost:5173` here just as it does there, hot reload included.
///
/// Only the phone itself can connect to these listeners.
@Observable
final class PreviewProxy {
    /// Bytes of tunnel frames handed to the connection and not yet written,
    /// at most. The rest of the app's messages share that connection.
    static let socketBudget = 256 * 1024
    private static let log = Logger(subsystem: "me.birchtree.Bench", category: "Previews")

    private final class Socket {
        let connection: NWConnection
        let port: Int
        /// The Mac has sent something on this stream.
        var hasHeardBack = false
        /// Reading stopped because the mux has a window's worth to send.
        var isPaused = false

        init(connection: NWConnection, port: Int) {
            self.connection = connection
            self.port = port
        }
    }

    /// The local port each Mac port is listening on. The same number
    /// unless something on the phone already had it.
    private(set) var localPorts: [Int: Int] = [:]

    @ObservationIgnored private let client: CompanionClient
    @ObservationIgnored private var listeners: [Int: NWListener] = [:]
    @ObservationIgnored private var mux = TunnelMux()
    @ObservationIgnored private var sockets: [UInt32: Socket] = [:]
    @ObservationIgnored private var unsent = 0

    init(client: CompanionClient) {
        self.client = client
        client.onTunnel = { [weak self] frame in self?.receive(frame) }
        client.onTunnelsReset = { [weak self] in self?.reset() }
    }

    /// The address to load for a server on the Mac, starting a listener
    /// for it if there isn't one.
    func address(for port: Int) async throws -> URL {
        let local: Int
        if let existing = localPorts[port], listeners[port] != nil {
            local = existing
        } else {
            local = try await listen(for: port)
        }
        return URL(string: "http://localhost:\(local)")!
    }

    // MARK: Listening

    private func listen(for macPort: Int) async throws -> Int {
        #if targetEnvironment(simulator)
        // The simulator shares the Mac's ports, where the server itself is
        // listening: a port of its own keeps the page going through the
        // tunnel, as it does on a phone.
        return try await startListener(for: macPort, on: 0)
        #else
        do {
            return try await startListener(for: macPort, on: macPort)
        } catch {
            // Something on the phone has that port: any other will do.
            return try await startListener(for: macPort, on: 0)
        }
        #endif
    }

    private func startListener(for macPort: Int, on localPort: Int) async throws -> Int {
        let parameters = NWParameters.tcp
        // On the loopback address only, so nothing off this phone can
        // connect. The browser finds it at "localhost".
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: localPort == 0 ? .any : NWEndpoint.Port(rawValue: UInt16(localPort))!)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection, for: macPort) }
        }
        let port: Int = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        guard !resumed else { return }
                        resumed = true
                        continuation.resume(returning: Int(listener?.port?.rawValue ?? UInt16(localPort)))
                    case .failed(let error):
                        listener?.cancel()
                        if !resumed {
                            resumed = true
                            continuation.resume(throwing: error)
                        } else {
                            // iOS can take a listener away in the background:
                            // the next preview starts another.
                            self?.forgetListener(for: macPort, listener)
                        }
                    case .cancelled:
                        self?.forgetListener(for: macPort, listener)
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
        }
        listeners[macPort] = listener
        localPorts[macPort] = port
        return port
    }

    private func forgetListener(for macPort: Int, _ listener: NWListener?) {
        guard let listener, listeners[macPort] === listener else { return }
        listeners[macPort] = nil
    }

    // MARK: Streams

    private func accept(_ connection: NWConnection, for macPort: Int) {
        guard client.canPreview else {
            Self.log.debug("refused a connection: can't preview (status \(String(describing: self.client.status)), path \(String(describing: self.client.path)))")
            connection.cancel()
            return
        }
        let id = mux.open(port: macPort)
        Self.log.debug("stream \(id) opened for port \(macPort)")
        let socket = Socket(connection: connection, port: macPort)
        sockets[id] = socket
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.sockets[id] === socket else { return }
                switch state {
                case .ready:
                    self.read(id)
                case .failed, .cancelled:
                    self.sockets[id] = nil
                    self.mux.close(id)
                    self.pump()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        pump()
    }

    private func receive(_ frame: TunnelFrame) {
        for event in mux.receive(frame) {
            switch event {
            case .data(let id, let bytes):
                guard let socket = sockets[id] else { continue }
                socket.hasHeardBack = true
                let count = bytes.count
                socket.connection.send(content: bytes, completion: .contentProcessed { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.mux.consumed(count, on: id)
                        self.pump()
                    }
                })
            case .closed(let id, let problem):
                Self.log.debug("stream \(id) closed by the Mac: \(problem ?? "ok")")
                guard let socket = sockets.removeValue(forKey: id) else { continue }
                // Refused, or nothing answering: a page that says why reads
                // better than the browser's "connection lost".
                if let problem, !socket.hasHeardBack {
                    socket.connection.send(content: Self.problemPage(problem, port: socket.port), completion: .idempotent)
                }
                socket.connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    socket.connection.cancel()
                })
            case .connected, .open:
                break
            }
        }
        pump()
    }

    private func read(_ id: UInt32) {
        guard let socket = sockets[id] else { return }
        socket.isPaused = false
        socket.connection.receive(minimumIncompleteLength: 1, maximumLength: TunnelMux.chunkSize) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, self.sockets[id] === socket else { return }
                if let data, !data.isEmpty { self.mux.send(data, on: id) }
                if isComplete || error != nil {
                    // The browser is done with this connection.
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

    /// Sends what the mux has, keeping under the budget, and starts reading
    /// again on streams that have drained.
    private func pump() {
        while unsent < Self.socketBudget {
            let frames = mux.nextFrames(limit: Self.socketBudget - unsent)
            if frames.isEmpty { break }
            for frame in frames {
                let size = if case .data(_, let bytes) = frame { bytes.count } else { 64 }
                unsent += size
                client.sendTunnel(frame) { [weak self] in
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

    /// The connection to the Mac dropped: every stream is over. The
    /// listeners stay, so a reload works once it's back.
    private func reset() {
        _ = mux.reset()
        for socket in sockets.values { socket.connection.cancel() }
        sockets.removeAll()
        unsent = 0
    }

    /// A small page for a stream the Mac couldn't connect.
    static func problemPage(_ problem: String, port: Int) -> Data {
        let escaped = problem.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Port \(port)</title><style>body{font:17px -apple-system,system-ui;margin:0;padding:40px 24px;color:#1b1a18;background:#f4f4f6}
        @media (prefers-color-scheme:dark){body{color:#f4f4f6;background:#1b1a18}}h1{font-size:22px;margin:0 0 8px}p{margin:0;opacity:.7;line-height:1.4}</style></head>
        <body><h1>Can't open port \(port)</h1><p>\(escaped)</p></body></html>
        """
        let body = Data(html.utf8)
        let head = "HTTP/1.1 502 Bad Gateway\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        return Data(head.utf8) + body
    }
}
