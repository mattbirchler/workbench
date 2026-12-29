import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One message for a phone on Firebase Cloud Messaging, as the relay's
/// `/api/fcm` takes it. Everything readable is inside `sealed`; the relay
/// refuses any other field, so nothing can travel in the clear.
public struct FirebaseMessage: Encodable, Sendable, Equatable {
    public struct Body: Encodable, Sendable, Equatable {
        /// "alert", "status" or "clear".
        public var type: String
        public var sealed: String
        public var kid: String
        /// The group the notification goes in, and the one it replaces.
        public var thread: String?
        public var collapse: String?
    }

    public var data: Body
    public var priority: String
    /// Only the newest message with the same key waits for a phone that's off.
    public var collapseKey: String?
    /// Seconds Google keeps it for a phone it can't reach.
    public var ttl: Int

    private static let day = 24 * 60 * 60

    /// A notification. No collapse key: Google keeps only four per phone, so
    /// one for each session could lose some. The phone replaces them itself.
    public static func alert(_ contents: NotificationSeal.Contents, thread: String, collapse: String?, token: String, host: String) throws -> FirebaseMessage {
        FirebaseMessage(data: Body(type: "alert", sealed: try NotificationSeal.seal(contents, with: NotificationSeal.key(token: token, host: host)),
                                   kid: NotificationSeal.keyID(host: host), thread: NotificationSeal.opaque(thread),
                                   collapse: collapse.map(NotificationSeal.opaque)),
                        priority: "high", ttl: day)
    }

#if canImport(Darwin)
    /// What every session is doing. Worth waking the phone for only when
    /// something just started needing you. The phone calls it old after
    /// twenty minutes, so it isn't kept for longer.
    public static func status(_ status: NotificationSeal.Status, isUrgent: Bool, token: String, host: String) throws -> FirebaseMessage {
        FirebaseMessage(data: Body(type: "status", sealed: try NotificationSeal.seal(value: status, with: NotificationSeal.key(token: token, host: host)),
                                   kid: NotificationSeal.keyID(host: host)),
                        priority: isUrgent ? "high" : "normal", collapseKey: NotificationSeal.opaque("status:\(host.lowercased())"), ttl: 20 * 60)
    }
#endif

    /// Takes away a notification that was answered. Kept as long as the
    /// notification itself would be.
    public static func clear(session: UUID, token: String, host: String) throws -> FirebaseMessage {
        let cleared = NotificationSeal.Cleared(host: host, session: session.uuidString)
        return FirebaseMessage(data: Body(type: "clear", sealed: try NotificationSeal.seal(value: cleared, with: NotificationSeal.key(token: token, host: host)),
                                          kid: NotificationSeal.keyID(host: host)),
                               priority: "normal", ttl: day)
    }

    /// The reasons that mean this phone is gone for good.
    public static let goneReasons: Set<String> = ["Unregistered", "BadDeviceToken"]

    /// The request that sends it to one phone.
    public func request(to token: String, relay: URL) throws -> URLRequest {
        struct Envelope: Encodable {
            var token: String
            var data: Body
            var priority: String
            var collapseKey: String?
            var ttl: Int
        }
        var request = URLRequest(url: relay)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(Envelope(token: token, data: data, priority: priority, collapseKey: collapseKey, ttl: ttl))
        return request
    }
}
