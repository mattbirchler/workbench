import BenchKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/// The host's WebSocket to the relay.
///
/// The apps use Foundation's (`WebSocketRelaySocket`). On Linux that one
/// hands a message of more than a few kilobytes over in pieces, each as
/// if it were a message of its own, so a sealed frame arrives broken and
/// the device that sent it is dropped. A long message typed on a phone
/// was enough. This one is built on the library the host already listens
/// with, which puts a message back together before handing it on.
public final class NIORelaySocket: RelaySocket, @unchecked Sendable {
    /// The relay's own frames top out at 256 KB.
    static let maxFrame = 1 << 20
    private static let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)

    private let frames: AsyncThrowingStream<RelayFrame, Error>
    private let arrivals: AsyncThrowingStream<RelayFrame, Error>.Continuation
    /// The connection, once it's a WebSocket.
    private let open: EventLoopPromise<Channel>

    /// `pingEvery` checks the line that often and ends the socket when a
    /// ping gets no answer, so a network that went away quietly is noticed.
    public init(request: URLRequest, pingEvery: TimeAmount? = .seconds(25)) {
        (frames, arrivals) = AsyncThrowingStream.makeStream()
        let loop = Self.group.next()
        open = loop.makePromise(of: Channel.self)
        // Nothing may be waiting on it when the connection never opens.
        open.futureResult.whenFailure { _ in }
        let arrivals = arrivals, open = open
        guard let url = request.url, let host = url.host, let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss" else {
            arrivals.finish(throwing: RelayError.closed(0))
            open.fail(RelayError.closed(0))
            return
        }
        let secure = scheme == "wss"
        let port = url.port ?? (secure ? 443 : 80)
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query, !query.isEmpty { path += "?" + query }
        var headers = HTTPHeaders()
        headers.add(name: "Host", value: url.port == nil ? host : "\(host):\(port)")
        for (name, value) in request.allHTTPHeaderFields ?? [:] { headers.add(name: name, value: value) }
        headers.add(name: "Content-Length", value: "0")
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: path, headers: headers)

        let bootstrap = ClientBootstrap(group: loop)
            .connectTimeout(.seconds(15))
            .channelOption(ChannelOptions.tcpOption(.tcp_nodelay), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ask = UpgradeRequest(head: head)
                    let upgrader = NIOWebSocketClientUpgrader(maxFrameSize: Self.maxFrame) { channel, _ in
                        channel.eventLoop.makeCompletedFuture {
                            try channel.pipeline.syncOperations.addHandlers([
                                NIOWebSocketFrameAggregator(minNonFinalFragmentSize: 1, maxAccumulatedFrameCount: 4096,
                                                            maxAccumulatedFrameSize: 4 * Self.maxFrame),
                                RelayFrames(arrivals: arrivals, pingEvery: pingEvery),
                            ])
                            open.succeed(channel)
                        }
                    }
                    let upgrade: NIOHTTPClientUpgradeConfiguration = (
                        upgraders: [upgrader],
                        completionHandler: { context in context.pipeline.removeHandler(ask, promise: nil) })
                    if secure {
                        let context = try NIOSSLContext(configuration: .makeClientConfiguration())
                        try channel.pipeline.syncOperations.addHandler(try NIOSSLClientHandler(context: context, serverHostname: host))
                    }
                    try channel.pipeline.syncOperations.addHTTPClientHandlers(leftOverBytesStrategy: .forwardBytes, withClientUpgrade: upgrade)
                    try channel.pipeline.syncOperations.addHandler(ask)
                }
            }
        bootstrap.connect(host: host, port: port).whenComplete { result in
            switch result {
            case .success(let channel):
                // However it ends, whoever is reading hears about it. A
                // close frame from the relay has already said why.
                channel.closeFuture.whenComplete { _ in
                    arrivals.finish(throwing: RelayError.closed(0))
                    open.fail(RelayError.closed(0))
                }
            case .failure:
                arrivals.finish(throwing: RelayError.closed(0))
                open.fail(RelayError.closed(0))
            }
        }
    }

    public func send(_ frame: RelayFrame) {
        open.futureResult.whenSuccess { channel in
            let buffer: ByteBuffer
            let opcode: WebSocketOpcode
            switch frame {
            case .data(let data):
                buffer = channel.allocator.buffer(bytes: data)
                opcode = .binary
            case .text(let text):
                buffer = channel.allocator.buffer(string: text)
                opcode = .text
            }
            // A client masks what it sends.
            channel.writeAndFlush(WebSocketFrame(fin: true, opcode: opcode, maskKey: .random(), data: buffer), promise: nil)
        }
    }

    public func receive() async throws -> RelayFrame {
        for try await frame in frames { return frame }
        throw RelayError.closed(0)
    }

    public func close() {
        open.futureResult.whenComplete { result in
            guard case .success(let channel) = result else { return }
            var code = channel.allocator.buffer(capacity: 2)
            code.write(webSocketErrorCode: .normalClosure)
            channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .connectionClose, maskKey: .random(), data: code)).whenComplete { _ in
                channel.close(promise: nil)
            }
        }
        // Still connecting: there's nothing to say goodbye to.
        arrivals.finish(throwing: RelayError.closed(0))
    }
}

/// Asks the relay to make the connection a WebSocket, and ends it if the
/// relay answers with anything else.
private final class UpgradeRequest: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPClientResponsePart
    typealias OutboundOut = HTTPClientRequestPart

    private let head: HTTPRequestHead
    private var asked = false

    init(head: HTTPRequestHead) {
        self.head = head
    }

    func handlerAdded(context: ChannelHandlerContext) {
        if context.channel.isActive { ask(context) }
    }

    func channelActive(context: ChannelHandlerContext) {
        ask(context)
        context.fireChannelActive()
    }

    private func ask(_ context: ChannelHandlerContext) {
        guard !asked else { return }
        asked = true
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        // An answer reaching here wasn't the upgrade.
        if case .head(let response) = unwrapInboundIn(data) {
            hostLog("relay: answered \(response.status.code) to the connection request")
            context.close(promise: nil)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}

/// Turns the relay's WebSocket frames into `RelayFrame`s.
private final class RelayFrames: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let arrivals: AsyncThrowingStream<RelayFrame, Error>.Continuation
    private let pingEvery: TimeAmount?
    private var pings: RepeatedTask?
    private var waitingForPong = false

    init(arrivals: AsyncThrowingStream<RelayFrame, Error>.Continuation, pingEvery: TimeAmount?) {
        self.arrivals = arrivals
        self.pingEvery = pingEvery
    }

    func handlerAdded(context: ChannelHandlerContext) {
        guard let pingEvery else { return }
        let bound = NIOLoopBound(context, eventLoop: context.eventLoop)
        pings = context.eventLoop.scheduleRepeatedTask(initialDelay: pingEvery, delay: pingEvery) { [weak self] _ in
            guard let self else { return }
            let context = bound.value
            if self.waitingForPong {
                // The last ping was never answered: the line is dead.
                context.close(promise: nil)
                return
            }
            self.waitingForPong = true
            let frame = WebSocketFrame(fin: true, opcode: .ping, maskKey: .random(), data: context.channel.allocator.buffer(capacity: 0))
            context.writeAndFlush(self.wrapOutboundOut(frame), promise: nil)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        pings?.cancel()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        var payload = frame.unmaskedData
        switch frame.opcode {
        case .binary:
            arrivals.yield(.data(Data(payload.readableBytesView)))
        case .text:
            arrivals.yield(.text(payload.readString(length: payload.readableBytes) ?? ""))
        case .ping:
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .pong, maskKey: .random(), data: payload)), promise: nil)
        case .pong:
            waitingForPong = false
        case .connectionClose:
            // The relay says why it closed in the close code.
            let code = payload.readInteger(as: UInt16.self).map(Int.init) ?? 0
            arrivals.finish(throwing: RelayError(closeCode: code))
            context.close(promise: nil)
        default:
            break
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        pings?.cancel()
        arrivals.finish(throwing: RelayError.closed(0))
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
