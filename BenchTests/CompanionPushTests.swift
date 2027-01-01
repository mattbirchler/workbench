import BenchKit
import Foundation
import Testing
@testable import Bench

/// Which phones get what, and which are forgotten.
@MainActor
struct CompanionPushTests {
    final class Sender: PushSending, @unchecked Sendable {
        struct Apple { var token: String; var payload: [String: Any]; var pushType: String }
        private let lock = NSLock()
        private var _apple: [Apple] = []
        private var _firebase: [(token: String, message: FirebaseMessage)] = []
        var failure: String?
        let usesRelay = true

        var apple: [Apple] { lock.withLock { _apple } }
        var firebase: [(token: String, message: FirebaseMessage)] { lock.withLock { _firebase } }

        func send(payload: [String: Any], to deviceToken: String, topic: String, pushType: String, collapseID: String?, priority: Int) async throws {
            lock.withLock { _apple.append(.init(token: deviceToken, payload: payload, pushType: pushType)) }
        }

        func send(_ message: FirebaseMessage, to token: String) async throws {
            lock.withLock { _firebase.append((token, message)) }
            if let failure { throw PushSender.Failure(message: failure) }
        }
    }

    let sender = Sender()
    let push: CompanionPush
    let host = "mac.tail1234.ts.net"
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString).json")

    init() {
        push = CompanionPush(devicesFile: file, sender: sender)
        push.hostName = host
        push.pairingToken = "secret"
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(80)) }

    private func open<Value: Decodable>(_ message: FirebaseMessage, as type: Value.Type) -> Value? {
        NotificationSeal.open(message.data.sealed, as: type, with: NotificationSeal.key(token: "secret", host: host))
    }

    private func registerAll() {
        push.register(token: "sealed-iphone", device: "iPhone", sealed: true)
        push.register(token: "old-iphone", device: "iPhone", sealed: false)
        push.register(token: "pixel", device: "Pixel", sealed: true, service: PushService.fcm)
    }

    private func needsYou(_ session: UUID) {
        push.notify(title: "Claude needs you", body: "Run it?", projectID: UUID(), sessionID: session, collapseID: session.uuidString, kind: .needsYou)
    }

    @Test func eachPhoneGetsItsOwnKind() async {
        registerAll()
        needsYou(UUID())
        await settle()
        #expect(Set(sender.apple.map(\.token)) == ["sealed-iphone", "old-iphone"])
        #expect(sender.apple.first { $0.token == "sealed-iphone" }?.payload["sealed"] != nil)
        #expect(sender.apple.first { $0.token == "old-iphone" }?.payload["sealed"] == nil)
        #expect(sender.firebase.map(\.token) == ["pixel"])
        let contents = sender.firebase.first.flatMap { open($0.message, as: NotificationSeal.Contents.self) }
        #expect(contents?.title == "Claude needs you")
        #expect(contents?.kind == CompanionNotificationKind.needsYou.rawValue)
    }

    @Test func firebaseNeverGetsItInTheClear() async {
        registerAll()
        push.hostName = nil
        needsYou(UUID())
        await settle()
        #expect(sender.apple.count == 2)
        #expect(sender.firebase.isEmpty)
    }

    @Test func mutedKindsAreLeftOut() async {
        registerAll()
        push.setMuted([.needsYou], token: "pixel")
        let session = UUID()
        needsYou(session)
        push.sessionAnswered(session)
        await settle()
        #expect(sender.firebase.isEmpty)
    }

    @Test(arguments: ["Unregistered", "BadDeviceToken"]) func aPhoneThatIsGoneIsForgotten(reason: String) async {
        registerAll()
        sender.failure = reason
        needsYou(UUID())
        await settle()
        #expect(push.devices.map(\.token) == ["sealed-iphone", "old-iphone"])
    }

    @Test func otherFailuresKeepThePhone() async {
        registerAll()
        sender.failure = "SenderMismatch"
        needsYou(UUID())
        await settle()
        #expect(push.devices.count == 3)
        #expect(push.lastResult == "Couldn't send to Pixel: SenderMismatch")
    }

    @Test func anAnswerClearsOnlyWhatWasSent() async {
        registerAll()
        let session = UUID()
        push.sessionAnswered(session)
        needsYou(session)
        push.sessionAnswered(session)
        push.sessionAnswered(session)
        await settle()
        let clears = sender.firebase.filter { $0.message.data.type == "clear" }
        #expect(clears.count == 1)
        #expect(clears.first.flatMap { open($0.message, as: NotificationSeal.Cleared.self) }?.session == session.uuidString)
        #expect(sender.apple.count == 2)
    }

    @Test func phonesSavedBeforeFirebaseStillLoad() throws {
        try Data(#"[{"token":"a","name":"iPhone","registered":0}]"#.utf8).write(to: file)
        let loaded = CompanionPush(devicesFile: file, sender: sender)
        #expect(loaded.devices.map(\.usesFirebase) == [false])
    }

    // MARK: Dashboards

    private func state(waiting: Int) -> DashboardAttributes.ContentState {
        var state = DashboardActivity.state(for: [])
        state.waiting = waiting
        return state
    }

    @Test func eachDashboardGetsItsOwnKind() async {
        registerAll()
        push.registerDashboard(token: "live-activity", ended: false)
        push.registerDashboard(token: "pixel", ended: false)
        let start = Date.now
        push.updateDashboards(state(waiting: 0), now: start)
        // Too soon for a routine change, but not for one that needs you.
        push.updateDashboards(state(waiting: 0), now: start + 3)
        push.updateDashboards(state(waiting: 1), now: start + 5)
        await settle()
        #expect(sender.apple.map(\.pushType) == ["liveactivity", "liveactivity"])
        #expect(sender.firebase.map(\.message.priority).sorted() == ["high", "normal"])
        let urgent = sender.firebase.first { $0.message.priority == "high" }
        #expect(urgent.flatMap { open($0.message, as: NotificationSeal.Status.self) }?.state.waiting == 1)
    }

    @Test func aFirebaseDashboardIsKeptForThreeDays() async {
        registerAll()
        push.registerDashboard(token: "live-activity", ended: false)
        push.registerDashboard(token: "pixel", ended: false)
        push.updateDashboards(state(waiting: 0), now: .now + 13 * 3600)
        await settle()
        #expect(sender.apple.isEmpty)
        #expect(sender.firebase.count == 1)
        push.updateDashboards(state(waiting: 0), now: .now + 73 * 3600)
        #expect(!push.hasDashboards)
    }

    @Test func forgettingAPhoneEndsItsDashboard() {
        registerAll()
        push.registerDashboard(token: "pixel", ended: false)
        push.forget(token: "pixel")
        #expect(!push.hasDashboards)
        #expect(push.devices.count == 2)
    }
}
