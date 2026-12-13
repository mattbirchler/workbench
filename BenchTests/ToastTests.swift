import BenchKit
import Foundation
import Testing
@testable import Bench

/// Stack ordering, in-place deduplication, hover pause, sheet handoff, and
/// formatting for Workbench's top-center toast cards.
@MainActor
struct ToastTests {
    private func makeToasts() -> Toasts {
        let toasts = Toasts()
        toasts.announcesAccessibility = false
        toasts.userWasActive = { _ in true }
        return toasts
    }

    @Test func stacksDistinctToastsNewestFirstUpToMaxVisible() {
        let toasts = makeToasts()
        toasts.show("First", for: .seconds(10))
        toasts.show("Second", for: .seconds(10))
        toasts.show("Third", for: .seconds(10))
        toasts.show("Fourth", for: .seconds(10))

        #expect(toasts.items.count == Toasts.maxVisible)
        #expect(toasts.items.map(\.message) == ["Fourth", "Third", "Second"])
        toasts.dismissAll()
    }

    @Test func dedupeKeyUpdatesInPlaceAndPromotesToTop() {
        let toasts = makeToasts()
        toasts.show("Link copied", symbol: "link", dedupeKey: "copy", for: .seconds(10))
        let originalID = toasts.current?.id
        toasts.show("Bench #42 merged", tone: .merged, dedupeKey: "pr-42", for: .seconds(10))
        toasts.show("Path copied", symbol: "doc.on.doc", dedupeKey: "copy", for: .seconds(10))

        #expect(toasts.items.count == 2)
        #expect(toasts.items[0].id == originalID)
        #expect(toasts.items[0].message == "Path copied")
        #expect(toasts.items[0].symbol == "doc.on.doc")
        #expect(toasts.items[0].revision == 1)
        #expect(toasts.items[1].message == "Bench #42 merged")
        toasts.dismissAll()
    }

    /// Controllable sleep for deterministic timer tests: records each requested
    /// duration and lets the test advance or observe cancellation directly.
    @MainActor
    private final class ManualClock {
        struct Pending {
            let duration: Duration
            var cancelled = false
            var continuation: CheckedContinuation<Void, Error>?
        }

        private(set) var waits: [Pending] = []

        func sleep(_ duration: Duration) async throws {
            let index = waits.count
            waits.append(Pending(duration: duration))
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    if self.waits[index].cancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        self.waits[index].continuation = continuation
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.cancelWait(at: index)
                }
            }
        }

        private func cancelWait(at index: Int) {
            waits[index].cancelled = true
            waits[index].continuation?.resume(throwing: CancellationError())
            waits[index].continuation = nil
        }

        func finishWait(at index: Int) {
            waits[index].continuation?.resume()
            waits[index].continuation = nil
        }

        /// Yields until the scheduled `Task` starts its sleep call.
        func waitForCount(_ count: Int) async {
            for _ in 0..<200 where waits.count < count {
                await Task.yield()
            }
        }
    }

    @Test func autoDismissesAfterDuration() async {
        let toasts = makeToasts()
        let clock = ManualClock()
        toasts.sleep = { try await clock.sleep($0) }

        toasts.show("Brief note", tone: .neutral)
        await clock.waitForCount(1)

        #expect(toasts.items.count == 1)
        #expect(clock.waits.first?.duration == Toasts.Tone.neutral.defaultDuration)

        clock.finishWait(at: 0)
        for _ in 0..<200 where !toasts.items.isEmpty {
            await Task.yield()
        }
        #expect(toasts.items.isEmpty)
    }

    @Test func hoveringPausesDismissAndLeavingResumesWithGracePeriod() async {
        let toasts = makeToasts()
        let clock = ManualClock()
        toasts.sleep = { try await clock.sleep($0) }

        toasts.show("Stay while reading", tone: .warning)
        await clock.waitForCount(1)
        guard let id = toasts.current?.id else {
            Issue.record("Expected a toast to be shown")
            return
        }
        #expect(clock.waits[0].duration == .seconds(8))

        toasts.setHovered(true, id: id)
        for _ in 0..<200 where !clock.waits[0].cancelled {
            await Task.yield()
        }
        #expect(clock.waits[0].cancelled)
        #expect(toasts.items.count == 1)

        toasts.setHovered(false, id: id)
        await clock.waitForCount(2)
        #expect(clock.waits[1].duration == .seconds(1.5))

        clock.finishWait(at: 1)
        for _ in 0..<200 where !toasts.items.isEmpty {
            await Task.yield()
        }
        #expect(toasts.items.isEmpty)
    }

    @Test func staysWhileUserIsAwayThenGetsFullTimeOnReturn() async {
        let toasts = makeToasts()
        let clock = ManualClock()
        toasts.sleep = { try await clock.sleep($0) }
        var present = false
        toasts.userWasActive = { _ in present }

        toasts.show("Merged while you were out", tone: .merged)
        await clock.waitForCount(1)

        // The timer runs out with nobody around: the toast holds and polls.
        clock.finishWait(at: 0)
        await clock.waitForCount(2)
        #expect(toasts.items.count == 1)
        #expect(clock.waits[1].duration == Toasts.presencePoll)

        clock.finishWait(at: 1)
        await clock.waitForCount(3)
        #expect(toasts.items.count == 1)
        #expect(clock.waits[2].duration == Toasts.presencePoll)

        // The user comes back: a fresh full reading time, then it leaves.
        present = true
        clock.finishWait(at: 2)
        await clock.waitForCount(4)
        #expect(toasts.items.count == 1)
        #expect(clock.waits[3].duration == Toasts.Tone.merged.defaultDuration)

        clock.finishWait(at: 3)
        for _ in 0..<200 where !toasts.items.isEmpty {
            await Task.yield()
        }
        #expect(toasts.items.isEmpty)
    }

    @Test func sheetHostTakesPrecedenceOverMainWindow() {
        let toasts = makeToasts()
        let windowHost = UUID()
        let firstSheet = UUID()
        let nestedSheet = UUID()

        #expect(toasts.shouldRender(hostID: windowHost, isSheet: false))
        #expect(!toasts.shouldRender(hostID: firstSheet, isSheet: true))

        toasts.registerSheetHost(firstSheet)
        #expect(!toasts.shouldRender(hostID: windowHost, isSheet: false))
        #expect(toasts.shouldRender(hostID: firstSheet, isSheet: true))

        toasts.registerSheetHost(nestedSheet)
        #expect(!toasts.shouldRender(hostID: firstSheet, isSheet: true))
        #expect(toasts.shouldRender(hostID: nestedSheet, isSheet: true))

        toasts.unregisterSheetHost(nestedSheet)
        #expect(toasts.shouldRender(hostID: firstSheet, isSheet: true))

        toasts.unregisterSheetHost(firstSheet)
        #expect(toasts.shouldRender(hostID: windowHost, isSheet: false))
    }

    @Test func warningsAndErrorsStayLongerThanCopyToasts() {
        #expect(Toasts.Tone.neutral.defaultDuration < Toasts.Tone.success.defaultDuration)
        #expect(Toasts.Tone.success.defaultDuration < Toasts.Tone.warning.defaultDuration)
        #expect(Toasts.Tone.warning.defaultDuration == Toasts.Tone.error.defaultDuration)
    }

    @Test func startedAgentsFormatsUniqueProjectNames() {
        let toasts = makeToasts()

        toasts.startedAgents(count: 1, in: ["Bench"])
        #expect(toasts.current?.message == "Started 1 agent")
        #expect(toasts.current?.subtitle == "Bench")
        #expect(toasts.current?.tone == .success)

        toasts.startedAgents(count: 4, in: ["Bench", "Bench", "relay-live", "website", "Analytics"])
        #expect(toasts.current?.message == "Started 4 agents")
        #expect(toasts.current?.subtitle == "Bench, relay-live, and 2 more")
        #expect(toasts.items.count == 1)

        toasts.show("Blank subtitle", subtitle: "   \n ", for: .seconds(10))
        #expect(toasts.current?.subtitle == nil)
        toasts.dismissAll()
    }

    @Test func clipboardFeedbackHookForwardsToHandler() {
        let saved = ClipboardFeedback.onCopy
        defer { ClipboardFeedback.onCopy = saved }

        var received: (String, String)?
        ClipboardFeedback.onCopy = { message, symbol in
            received = (message, symbol)
        }
        ClipboardFeedback.copied("Link copied", symbol: "link")
        #expect(received?.0 == "Link copied")
        #expect(received?.1 == "link")
    }
}
