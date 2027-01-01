import CryptoKit
import Foundation
import Testing
@testable import BenchKit

struct FirebaseMessageTests {
    let host = "matts-mac-mini.tail1234.ts.net"
    var key: SymmetricKey { NotificationSeal.key(token: "secret", host: host) }

    private func json(_ message: FirebaseMessage) throws -> [String: Any] {
        let request = try message.request(to: "phone", relay: URL(string: "https://relay.example/api/fcm")!)
        #expect(request.httpMethod == "POST")
        let sent = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
    }

    /// The relay turns away any other field, and readable words.
    @Test func anAlertIsAllSealed() throws {
        let contents = NotificationSeal.Contents(title: "Claude needs you", body: "Run npm test?", host: host, kind: CompanionNotificationKind.needsYou.rawValue)
        let body = try json(.alert(contents, thread: "project", collapse: "session", token: "secret", host: host))
        #expect(Set(body.keys) == ["token", "data", "priority", "ttl"])
        #expect(body["priority"] as? String == "high")
        let data = try #require(body["data"] as? [String: String])
        #expect(Set(data.keys) == ["type", "sealed", "kid", "thread", "collapse"])
        #expect(data["type"] == "alert")
        #expect(data["thread"] == NotificationSeal.opaque("project"))
        #expect(data["collapse"] == NotificationSeal.opaque("session"))
        #expect(NotificationSeal.open(try #require(data["sealed"]), with: key) == contents)
    }

    @Test func aStatusKeepsOnlyTheNewest() throws {
        let status = NotificationSeal.Status(state: DashboardActivity.state(for: []), at: Date(timeIntervalSinceReferenceDate: 788_918_400))
        let body = try json(.status(status, isUrgent: false, token: "secret", host: host))
        #expect(body["priority"] as? String == "normal")
        #expect(body["ttl"] as? Int == 1200)
        #expect((body["collapseKey"] as? String)?.count == 32)
        let sealed = try #require((body["data"] as? [String: String])?["sealed"])
        #expect(NotificationSeal.open(sealed, as: NotificationSeal.Status.self, with: key) == status)
        #expect(try json(.status(status, isUrgent: true, token: "secret", host: host))["priority"] as? String == "high")
    }

    @Test func aClearNamesTheSessionInsideTheSeal() throws {
        let session = UUID()
        let body = try json(.clear(session: session, token: "secret", host: host))
        let sealed = try #require((body["data"] as? [String: String])?["sealed"])
        #expect(NotificationSeal.open(sealed, as: NotificationSeal.Cleared.self, with: key) == .init(host: host, session: session.uuidString))
    }

    @Test func theLongestAlertFitsFirebasesLimit() throws {
        let contents = NotificationSeal.Contents(title: "t", body: String(repeating: "word ", count: 2000), project: UUID().uuidString,
                                                 session: UUID().uuidString, url: "https://github.com/a/b/pull/1", host: host, category: "permission", kind: "needsYou")
        let message = try FirebaseMessage.alert(contents, thread: "p", collapse: "s", token: "secret", host: host)
        #expect(try JSONEncoder().encode(message.data).count < 4096)
    }
}
