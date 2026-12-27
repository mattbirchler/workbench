import BenchKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import XCTest
@testable import HostKit

/// The host's own WebSocket to the relay, against a small relay stand-in
/// on this machine.
final class NIORelaySocketTests: XCTestCase {
    private var relay: StandInRelay!

    override func setUpWithError() throws {
        relay = try StandInRelay()
    }

    override func tearDown() {
        relay.stop()
    }

    private func socket(path: String = "/v1/rooms/abc/host") -> NIORelaySocket {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(relay.port)\(path)")!)
        request.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        return NIORelaySocket(request: request, pingEvery: nil)
    }

    /// Foundation's WebSocket on Linux hands a message this size over in
    /// 4 KB pieces, which is what broke the relay there.
    func testALargeMessageArrivesWhole() async throws {
        let socket = socket()
        let big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        socket.send(.data(big))
        let echoed = try await socket.receive()
        XCTAssertEqual(echoed, .data(big))
        socket.send(.text(#"{"t":"close","c":7}"#))
        let text = try await socket.receive()
        XCTAssertEqual(text, .text(#"{"t":"close","c":7}"#))
        socket.close()
    }

    func testSendsThePathAndTheRoomKey() async throws {
        let socket = socket()
        socket.send(.text("hello"))
        _ = try await socket.receive()
        XCTAssertEqual(relay.lastPath, "/v1/rooms/abc/host")
        XCTAssertEqual(relay.lastAuthorization, "Bearer secret")
        socket.close()
    }

    /// The relay says why it closed in the close code.
    func testTheRelaysCloseCodeIsTheError() async throws {
        let socket = socket()
        socket.send(.text("replace me"))
        do {
            _ = try await socket.receive()
            XCTFail("expected the socket to end")
        } catch {
            XCTAssertEqual(error as? RelayError, .replaced)
        }
    }

    /// Closing has to reach the relay, or it goes on thinking the host is
    /// in the room after a pairing code is replaced.
    func testClosingEndsTheConnectionAtTheRelay() async throws {
        let socket = socket()
        socket.send(.text("hello"))
        _ = try await socket.receive()
        XCTAssertEqual(relay.open, 1)
        socket.close()
        for _ in 0..<100 where relay.open != 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(relay.open, 0)
    }

    func testNothingListeningIsAnErrorNotAHang() async throws {
        relay.stop()
        let socket = socket()
        do {
            _ = try await socket.receive()
            XCTFail("expected the socket to end")
        } catch {
            XCTAssertEqual(error as? RelayError, .closed(0))
        }
    }
}

/// Echoes what it's sent. "replace me" gets the relay's close code for a
/// room taken over from somewhere else.
private final class StandInRelay: @unchecked Sendable {
    private let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private var channel: Channel?
    private let lock = NSLock()
    private var _open = 0, _path: String?, _authorization: String?
    var open: Int { lock.withLock { _open } }
    var lastPath: String? { lock.withLock { _path } }
    var lastAuthorization: String? { lock.withLock { _authorization } }
    var port: Int { channel?.localAddress?.port ?? 0 }

    init() throws {
        let upgrader = NIOWebSocketServerUpgrader(
            maxFrameSize: 1 << 20,
            shouldUpgrade: { [weak self] channel, head in
                self?.lock.withLock {
                    self?._path = head.uri
                    self?._authorization = head.headers.first(name: "Authorization")
                }
                return channel.eventLoop.makeSucceededFuture(HTTPHeaders())
            },
            upgradePipelineHandler: { [weak self] channel, _ in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandlers([
                        NIOWebSocketFrameAggregator(minNonFinalFragmentSize: 1, maxAccumulatedFrameCount: 4096, maxAccumulatedFrameSize: 4 << 20),
                        Echo(changed: { delta in self?.lock.withLock { self?._open += delta } }),
                    ])
                }
            })
        channel = try ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline(withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
            }
            .bind(host: "127.0.0.1", port: 0).wait()
    }

    func stop() {
        try? channel?.close().wait()
        channel = nil
    }

    private final class Echo: ChannelInboundHandler {
        typealias InboundIn = WebSocketFrame
        typealias OutboundOut = WebSocketFrame
        let changed: (Int) -> Void
        init(changed: @escaping (Int) -> Void) { self.changed = changed }

        func handlerAdded(context: ChannelHandlerContext) { changed(1) }
        func channelInactive(context: ChannelHandlerContext) { changed(-1) }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let frame = unwrapInboundIn(data)
            var payload = frame.unmaskedData
            switch frame.opcode {
            case .binary:
                context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .binary, data: payload)), promise: nil)
            case .text:
                if payload.getString(at: payload.readerIndex, length: payload.readableBytes) == "replace me" {
                    var code = context.channel.allocator.buffer(capacity: 2)
                    code.write(webSocketErrorCode: .unknown(4409))
                    context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: code))).whenComplete { _ in
                        context.close(promise: nil)
                    }
                } else {
                    context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .text, data: payload)), promise: nil)
                }
            case .connectionClose:
                context.close(promise: nil)
            default:
                _ = payload.readableBytes
            }
        }
    }
}
