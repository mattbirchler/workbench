import Foundation
import Observation
import Synchronization

/// What the new app knows about a Mac it's paired with. No shared secret
/// lives here except the relay room's, which only gets a device into the
/// room; the device's own key does the rest.
public struct MacPairing: Codable, Sendable, Hashable, Identifiable {
    /// The fingerprint of the Mac's signing key, which the device checks on
    /// every connection. Empty only while moving over from an old pairing,
    /// until the first handshake pins it.
    public var macKey: String
    public var name: String
    /// The tailnet name (or a local-only stand-in, see PairingInfo).
    public var host: String
    /// Bonjour id and certificate pin, for the home network.
    public var mac: String?
    public var certificate: String?
    public var relay: RelayEndpoint?
    public var relaySecret: String?
    /// The path that last worked, tried first next time.
    public var lastPath: String?
    public var added: Date

    public var id: String { macKey }

    public init(macKey: String, name: String, host: String, mac: String? = nil, certificate: String? = nil,
                relay: RelayEndpoint? = nil, relaySecret: String? = nil, lastPath: String? = nil, added: Date = .now) {
        self.macKey = macKey
        self.name = name
        self.host = host
        self.mac = mac
        self.certificate = certificate
        self.relay = relay
        self.relaySecret = relaySecret
        self.lastPath = lastPath
        self.added = added
    }

    /// Reads a pairing code: the new `bench://enroll?…` one, or the
    /// current app's `bench://pair?…`, whose token then serves as the
    /// one-time code and whose Mac key is learned on first contact.
    public static func offer(from url: URL) -> (pairing: MacPairing, code: String)? {
        guard url.scheme == "bench", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = Dictionary((parts.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
                               uniquingKeysWith: { first, _ in first })
        switch url.host {
        case "enroll":
            guard let host = items["host"], let key = items["key"], let code = items["code"], !host.isEmpty, !key.isEmpty else { return nil }
            return (MacPairing(macKey: key, name: items["name"] ?? "Mac", host: host, mac: items["mac"], certificate: items["fp"]), code)
        case "pair":
            guard let old = PairingInfo(url: url) else { return nil }
            return (MacPairing(macKey: "", name: "Mac", host: old.host, mac: old.local?.mac, certificate: old.local?.fingerprint,
                               relay: old.relay, relaySecret: old.relay == nil ? nil : old.token), old.token)
        default:
            return nil
        }
    }

    var isLocalOnly: Bool { host.hasSuffix(PairingInfo.localOnlySuffix) }

    var tailscaleURL: URL? {
        if isLocalOnly { return nil }
        #if DEBUG
        if host.hasPrefix("ws://") { return URL(string: host) }
        #endif
        return URL(string: "wss://\(host)/ws")
    }
}

/// The device's own key. The app keeps it in the Secure Enclave where
/// there is one.
public protocol DeviceSigner: Sendable {
    /// The public key, X9.63.
    var publicKey: Data { get }
    func sign(_ data: Data) throws -> Data
}

extension DeviceSigner {
    public var fingerprint: String { DeviceKeys.fingerprint(publicKey) }
}

public enum MacLinkError: Error, Equatable, Sendable, LocalizedError {
    /// The Mac said no, and why.
    case rejected(String)
    /// Nothing answered.
    case unreachable
    case closed

    public var errorDescription: String? {
        switch self {
        case .rejected(let reason): reason
        case .unreachable: "Couldn't reach your Mac."
        case .closed: "The connection closed."
        }
    }
}

/// One connection to a Mac on one path, after the device handshake: whole
/// messages in and out, sealed.
final class DeviceConnection: @unchecked Sendable {
    let path: ConnectionPath
    private let socket: CompanionSocket
    private let channel = Mutex<SealedChannel?>(nil)

    struct Welcome: Sendable {
        var macName: String
        var features: [String]
        var macKey: String
        /// The Mac's Workbench version, like "0.11". Nil from older Macs.
        var appVersion: String?
    }

    init(path: ConnectionPath, socket: CompanionSocket) {
        self.path = path
        self.socket = socket
    }

    /// Says hello, checks the Mac, proves the device, and waits for the
    /// welcome.
    func open(signer: DeviceSigner, macKey: String, enrollment: DeviceEnrollment?) async throws -> Welcome {
        socket.start()
        let device = DeviceHandshake.Device(device: enrollment == nil ? signer.fingerprint : nil)
        try await sendPlain(.device(.hello(device.hello)))
        var pinned = macKey
        while true {
            guard let data = try await socket.receiveData() else { continue }
            if channel.withLock({ $0 != nil }) {
                if let plain = try? channel.withLock({ try $0!.open(data) }) {
                    let message = try CompanionCoding.decoder.decode(ServerMessage.self, from: plain)
                    if case .welcome(let name, _, let features, let appVersion) = message {
                        return Welcome(macName: name, features: features ?? [], macKey: pinned, appVersion: appVersion)
                    }
                    continue
                }
                // Turned away after the proof: that comes unsealed.
                if let message = try? CompanionCoding.decoder.decode(ServerMessage.self, from: data),
                   case .device(.rejected(let reason)) = message {
                    throw MacLinkError.rejected(reason)
                }
                throw MacLinkError.closed
            }
            let message = try CompanionCoding.decoder.decode(ServerMessage.self, from: data)
            switch message {
            case .device(.challenge(let challenge)):
                // Moving over from an old pairing: the transport already
                // checked the Mac (its pinned certificate, or Tailscale's),
                // so its key is learned here and checked from then on.
                if pinned.isEmpty, enrollment != nil { pinned = DeviceKeys.fingerprint(challenge.macKey) }
                let (sealed, proof) = try device.finish(challenge: challenge, macFingerprint: pinned, enrollment: enrollment,
                                                        sign: signer.sign)
                channel.withLock { $0 = sealed }
                try await sendPlain(.device(.proof(proof)))
            case .device(.rejected(let reason)), .error(let reason):
                throw MacLinkError.rejected(reason)
            default:
                continue
            }
        }
    }

    private func sendPlain(_ message: ClientMessage) async throws {
        try await socket.sendData(try CompanionCoding.encoder.encode(message))
    }

    /// Sends a message, sealed. Messages go out in the order they're sent.
    func send(_ message: ClientMessage) async throws {
        let data = try CompanionCoding.encoder.encode(message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                try channel.withLock { channel in
                    guard channel != nil else { throw MacLinkError.closed }
                    let sealed = try channel!.seal(data)
                    // Queued inside the lock, so the order on the wire is the
                    // order of the counter.
                    socket.sendData(sealed) { error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// The next message, opened and read off the main thread.
    func receive() async throws -> ServerMessage {
        while true {
            guard let data = try await socket.receiveData() else { continue }
            let plain = try channel.withLock { channel -> Data in
                guard channel != nil else { throw MacLinkError.closed }
                return try channel!.open(data)
            }
            if let message = try? CompanionCoding.decoder.decode(ServerMessage.self, from: plain) { return message }
        }
    }

    func close() { socket.close() }
}

/// The link to one paired Mac: finds a path, keeps the connection alive,
/// comes back after drops, and hands everything to a `SyncSession`. One
/// per Mac; several run at once.
@MainActor
@Observable
public final class MacLink {
    public enum State: Equatable, Sendable {
        case offline
        case connecting
        case connected(ConnectionPath)
        /// The Mac turned this device away (removed, or its key changed).
        /// Nothing more is tried until it's paired again.
        case needsPairing(String)
    }

    public private(set) var pairing: MacPairing
    public private(set) var state: State = .offline
    public private(set) var features: Set<String> = []
    public private(set) var lastProblem: String?
    /// When the link was last connected.
    public private(set) var lastConnected: Date?
    /// The Mac's Workbench version as of the last connection, like "0.11".
    public private(set) var macAppVersion: String?
    @ObservationIgnored public let session: SyncSession
    /// Messages outside the sync protocol: changes, diffs, files, the
    /// theme, usage, results of requests.
    @ObservationIgnored public var onMessage: ((ServerMessage) -> Void)?
    /// The pairing changed (a new relay room, the path that worked).
    @ObservationIgnored public var onPairingChange: ((MacPairing) -> Void)?
    @ObservationIgnored private let signer: DeviceSigner
    @ObservationIgnored private var connection: DeviceConnection?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var lastHeard = Date.now
    @ObservationIgnored private var keepalive: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var upgrade: Task<Void, Never>?

    /// What this app asks a Mac for, of what the Mac offers.
    public static let wantedFeatures: [String] = [
        CompanionFeature.sync, CompanionFeature.results, CompanionFeature.queue, CompanionFeature.editQueue,
        CompanionFeature.agents, CompanionFeature.turnTimes, CompanionFeature.interrupt, CompanionFeature.theme,
        CompanionFeature.sendNow, CompanionFeature.placement, CompanionFeature.projectMenu, CompanionFeature.planUsage,
        CompanionFeature.artifacts, CompanionFeature.day, CompanionFeature.slashCommands, CompanionFeature.notificationPrefs,
        CompanionFeature.usage, CompanionFeature.imagePreviews, CompanionFeature.paging, CompanionFeature.sendTasks,
        CompanionFeature.branchControls, CompanionFeature.agentLifecycle, CompanionFeature.shortcuts, CompanionFeature.dashboard,
        CompanionFeature.codeReview, CompanionFeature.keepalive, CompanionFeature.localNetwork, CompanionFeature.sideQuestions,
        CompanionFeature.editFiles, CompanionFeature.addProject, CompanionFeature.relay, CompanionFeature.offlineQueue,
        CompanionFeature.linearTickets, CompanionFeature.linearScopes,
    ]

    public init(pairing: MacPairing, signer: DeviceSigner, store: SyncStore) {
        self.pairing = pairing
        self.signer = signer
        session = SyncSession(store: store)
    }

    public var isConnected: Bool { if case .connected = state { true } else { false } }

    /// Connects, and keeps reconnecting until `stop`.
    public func start() {
        wanted = true
        if case .needsPairing = state { return }
        guard connection == nil, retry == nil else { return }
        connect()
    }

    /// Closes the connection and stops trying.
    public func stop() {
        wanted = false
        retry?.cancel()
        retry = nil
        drop()
        state = .offline
    }

    /// Connects again now, after a network change or coming back to the
    /// foreground, if the connection isn't up.
    public func nudge() {
        guard wanted else { return }
        if case .needsPairing = state { return }
        if isConnected {
            // A socket the system closed in the background answers nothing:
            // check it rather than trust it.
            if Date.now.timeIntervalSince(lastHeard) > 20 { send(.ping) }
            return
        }
        retry?.cancel()
        retry = nil
        failures = 0
        if connection == nil { connect() }
    }

    /// Sends a message outside the sync protocol (watching changes, asking
    /// for a diff). Dropped while offline: what it asks for comes again on
    /// the next connection.
    public func send(_ message: ClientMessage) {
        guard let connection else { return }
        Task {
            do { try await connection.send(message) } catch { connectionLost(connection, error) }
        }
    }

    // MARK: Connecting

    private func paths() -> [ConnectionPath] {
        var paths: [ConnectionPath] = []
        if pairing.mac != nil, pairing.certificate != nil { paths.append(.local) }
        if pairing.tailscaleURL != nil { paths.append(.tailscale) }
        if pairing.relay != nil, pairing.relaySecret != nil { paths.append(.relay) }
        // The one that worked last time goes first.
        if let last = pairing.lastPath, let index = paths.firstIndex(where: { "\($0)" == last }) {
            paths.insert(paths.remove(at: index), at: 0)
        }
        return paths
    }

    nonisolated static func socket(for path: ConnectionPath, pairing: MacPairing) async throws -> CompanionSocket {
        switch path {
        case .tailscale:
            guard let url = pairing.tailscaleURL else { throw MacLinkError.unreachable }
            return URLSession.shared.webSocketTask(with: url)
        case .local:
            guard let mac = pairing.mac, let pin = pairing.certificate else { throw MacLinkError.unreachable }
            let url = try await LocalResolver.resolve(mac: mac, timeout: 6)
            return PinnedSession.make(pin: pin).webSocketTask(with: url)
        case .relay:
            guard let relay = pairing.relay?.relayURL, let room = pairing.relay?.room, let secret = pairing.relaySecret else {
                throw MacLinkError.unreachable
            }
            return RelayCompanionSocket(relay: relay, room: room, token: secret)
        }
    }

    /// Tries `paths` at once (the first a little ahead), and returns the
    /// first that finishes its handshake. Direct paths win over the relay
    /// when they finish close together.
    nonisolated static func race(_ paths: [ConnectionPath], pairing: MacPairing, signer: DeviceSigner,
                                 enrollment: DeviceEnrollment?) async throws -> (DeviceConnection, DeviceConnection.Welcome) {
        guard !paths.isEmpty else { throw MacLinkError.unreachable }
        let opened = Mutex<[DeviceConnection]>([])
        let result: (DeviceConnection, DeviceConnection.Welcome)? = try await withThrowingTaskGroup(
            of: (DeviceConnection, DeviceConnection.Welcome)?.self
        ) { group in
            for (index, path) in paths.enumerated() {
                group.addTask {
                    // The path that worked last time gets a short head start.
                    if index > 0, pairing.lastPath != nil { try? await Task.sleep(for: .milliseconds(400)) }
                    if path == .relay, paths.count > 1 { try? await Task.sleep(for: .milliseconds(300)) }
                    try Task.checkCancellation()
                    let socket = try await socket(for: path, pairing: pairing)
                    let connection = DeviceConnection(path: path, socket: socket)
                    opened.withLock { $0.append(connection) }
                    do {
                        let welcome = try await withThrowingTaskGroup(of: DeviceConnection.Welcome?.self) { timed in
                            timed.addTask { try await connection.open(signer: signer, macKey: pairing.macKey, enrollment: enrollment) }
                            timed.addTask { try await Task.sleep(for: .seconds(12)); return nil }
                            let first = try await timed.next() ?? nil
                            timed.cancelAll()
                            return first
                        }
                        guard let welcome else { throw MacLinkError.unreachable }
                        return (connection, welcome)
                    } catch let error as MacLinkError {
                        if case .rejected = error { throw error }
                        return nil
                    } catch {
                        return nil
                    }
                }
            }
            var rejection: Error?
            while let next = await Result(catching: { try await group.next() }).flatten() {
                switch next {
                case .success(let value?):
                    group.cancelAll()
                    return value
                case .success(nil):
                    continue
                case .failure(let error):
                    rejection = error
                }
            }
            if let rejection { throw rejection }
            return nil
        }
        // Close every connection but the winner's.
        for connection in opened.withLock({ $0 }) where connection !== result?.0 { connection.close() }
        guard let result else { throw MacLinkError.unreachable }
        return result
    }

    private func connect() {
        attempt += 1
        let id = attempt
        state = .connecting
        let paths = paths()
        let pairing = pairing, signer = signer
        Task { [weak self] in
            do {
                let (connection, welcome) = try await Self.race(paths, pairing: pairing, signer: signer, enrollment: nil)
                guard let self, id == self.attempt, self.wanted else {
                    connection.close()
                    return
                }
                self.connected(connection, welcome: welcome)
            } catch {
                guard let self, id == self.attempt else { return }
                self.failed(error)
            }
        }
    }

    private func connected(_ connection: DeviceConnection, welcome: DeviceConnection.Welcome) {
        self.connection = connection
        failures = 0
        lastProblem = nil
        lastHeard = .now
        lastConnected = .now
        features = Set(welcome.features)
        if let version = welcome.appVersion { macAppVersion = version }
        state = .connected(connection.path)
        var changed = pairing
        changed.lastPath = "\(connection.path)"
        if pairing.macKey.isEmpty { changed.macKey = welcome.macKey }
        changed.name = welcome.macName
        setPairing(changed)
        send(.features(Self.wantedFeatures.filter(features.contains)))
        session.connected { [weak self] message in self?.send(.sync(message)) }
        startKeepalive(for: connection)
        startUpgradeChecks(for: connection)
        Task { [weak self] in
            do {
                while true {
                    let message = try await connection.receive()
                    guard let self else { return }
                    self.receive(message)
                }
            } catch {
                self?.connectionLost(connection, error)
            }
        }
    }

    private func receive(_ message: ServerMessage) {
        lastHeard = .now
        switch message {
        case .sync(let sync):
            session.receive(sync)
            onMessage?(message)
        case .access(let access):
            var changed = pairing
            changed.relay = access.relay
            changed.relaySecret = access.relaySecret
            changed.name = access.macName
            setPairing(changed)
        case .pong:
            break
        default:
            onMessage?(message)
        }
    }

    private func setPairing(_ changed: MacPairing) {
        guard changed != pairing else { return }
        pairing = changed
        onPairingChange?(changed)
    }

    private func failed(_ error: Error) {
        if case .rejected(let reason) = error as? MacLinkError {
            state = .needsPairing(reason)
            lastProblem = reason
            return
        }
        lastProblem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach \(pairing.name)."
        state = .offline
        scheduleRetry()
    }

    private func connectionLost(_ lost: DeviceConnection, _ error: Error) {
        guard lost === connection else { return }
        drop()
        state = .offline
        scheduleRetry()
    }

    private func drop() {
        keepalive?.cancel()
        upgrade?.cancel()
        keepalive = nil
        upgrade = nil
        connection?.close()
        connection = nil
        attempt += 1
        session.disconnected()
    }

    private func scheduleRetry() {
        guard wanted, retry == nil else { return }
        failures += 1
        let delay = min(15, 0.5 * pow(2, Double(failures - 1)))
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            if self.wanted, self.connection == nil { self.connect() }
        }
    }

    /// Pings when the line goes quiet, and gives up on a connection that
    /// stays silent: a Mac asleep, a tunnel that dropped.
    private func startKeepalive(for connection: DeviceConnection) {
        keepalive?.cancel()
        keepalive = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.connection === connection else { return }
                let quiet = Date.now.timeIntervalSince(self.lastHeard)
                if quiet > 45 {
                    self.connectionLost(connection, MacLinkError.closed)
                    return
                }
                if quiet > 15 { self.send(.ping) }
            }
        }
    }

    /// On the relay, looks for a direct path every minute and moves over
    /// when there is one. Positions make the move invisible.
    private func startUpgradeChecks(for connection: DeviceConnection) {
        upgrade?.cancel()
        guard connection.path == .relay else { return }
        upgrade = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.connection === connection else { return }
                let direct = self.paths().filter { $0 != .relay }
                guard !direct.isEmpty,
                      let (better, welcome) = try? await Self.race(direct, pairing: self.pairing, signer: self.signer, enrollment: nil) else {
                    continue
                }
                guard self.connection === connection, self.wanted else {
                    better.close()
                    return
                }
                self.drop()
                self.connected(better, welcome: welcome)
                return
            }
        }
    }

    // MARK: Pairing

    /// Pairs this device with a Mac from a scanned code: connects directly
    /// (home network or Tailscale), proves the code, and returns the
    /// pairing with what the Mac sent back. The connection is closed after.
    public static func enroll(_ offer: MacPairing, code: String, deviceName: String, signer: DeviceSigner) async throws -> MacPairing {
        var pairing = offer
        var paths: [ConnectionPath] = []
        if offer.mac != nil, offer.certificate != nil { paths.append(.local) }
        if offer.tailscaleURL != nil { paths.append(.tailscale) }
        // An old pairing code can carry the relay, which works too.
        if offer.relay != nil, offer.relaySecret != nil { paths.append(.relay) }
        let enrollment = DeviceEnrollment(publicKey: signer.publicKey, name: deviceName, code: code)
        let (connection, welcome) = try await race(paths, pairing: offer, signer: signer, enrollment: enrollment)
        defer { connection.close() }
        pairing.macKey = welcome.macKey
        pairing.name = welcome.macName
        pairing.lastPath = "\(connection.path)"
        // The relay details come right after the welcome.
        let access = try? await withThrowingTaskGroup(of: DeviceAccess?.self) { group in
            group.addTask {
                while true {
                    if case .access(let access) = try await connection.receive() { return access }
                }
            }
            group.addTask { try await Task.sleep(for: .seconds(3)); return nil }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let access {
            pairing.relay = access.relay
            pairing.relaySecret = access.relaySecret
            pairing.name = access.macName
        }
        return pairing
    }
}

extension Result where Success == ((DeviceConnection, DeviceConnection.Welcome)?)?, Failure == Error {
    /// A finished task's result, or nil when the group has no more.
    func flatten() -> Result<(DeviceConnection, DeviceConnection.Welcome)?, Error>? {
        switch self {
        case .success(let value?): .success(value)
        case .success(nil): nil
        case .failure(let error): .failure(error)
        }
    }
}

extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
