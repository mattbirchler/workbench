import BenchKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import HostKit

struct HostPushTests {
    final class Post: @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [(path: String, body: [String: Any])] = []
        var reason: String?
        var all: [(path: String, body: [String: Any])] { lock.withLock { sent } }

        func take(_ request: URLRequest) -> String? {
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
            lock.withLock { sent.append((request.url?.path ?? "", body)) }
            return request.url?.path == "/api/fcm" ? reason : nil
        }
    }

    private func make(_ post: Post, file: URL) -> HostPush {
        let push = HostPush(file: file)
        push.deliver = { post.take($0) }
        push.register(token: "iphone", device: "iPhone", sealed: true)
        push.register(token: "pixel", device: "Pixel", sealed: true, service: PushService.fcm)
        return push
    }

    private func devices(in file: URL) throws -> [String] {
        try JSONDecoder().decode([HostPush.Device].self, from: Data(contentsOf: file)).map(\.token)
    }

    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("host-push-\(UUID().uuidString).json")

    private func notify(_ push: HostPush) async throws {
        push.notify(title: "Claude needs you", body: "Run it?", projectID: UUID(), sessionID: UUID(), kind: .needsYou, category: "permission")
        try await Task.sleep(for: .milliseconds(150))
    }

    @Test func eachPhoneGetsItsOwnKind() async throws {
        let post = Post()
        let push = make(post, file: file)
        push.hostName = "box.example"
        push.pairingToken = "secret"
        try await notify(push)
        #expect(Set(post.all.map(\.path)) == ["/api/push", "/api/fcm"])
        let data = try #require(post.all.first { $0.path == "/api/fcm" }?.body["data"] as? [String: String])
        let contents = NotificationSeal.open(try #require(data["sealed"]), with: NotificationSeal.key(token: "secret", host: "box.example"))
        #expect(contents?.kind == CompanionNotificationKind.needsYou.rawValue)
        #expect(contents?.title == "Claude needs you")
    }

    @Test func firebaseNeverGetsItInTheClear() async throws {
        let post = Post()
        try await notify(make(post, file: file))
        #expect(post.all.map(\.path) == ["/api/push"])
    }

    @Test func aPhoneThatIsGoneIsForgotten() async throws {
        let post = Post()
        post.reason = "Unregistered"
        let push = make(post, file: file)
        push.hostName = "box.example"
        push.pairingToken = "secret"
        try await notify(push)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try devices(in: file) == ["iphone"])
    }
}
