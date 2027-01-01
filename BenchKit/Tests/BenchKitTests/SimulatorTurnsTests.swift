import Foundation
import Testing
@testable import BenchKit

struct SimulatorCommandTests {
    @Test(arguments: [
        "xcrun simctl boot 7178462E-5E8E-4BB7-BA0A-2857B268EA2F",
        "cd App && xcrun simctl boot \"iPhone 18 Pro\" 2>/dev/null; sleep 2",
        "xcrun simctl bootstatus $U -b",
        "xcrun -sdk iphonesimulator simctl boot $U",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl boot $U",
        "xcodebuild test -scheme App -destination 'platform=iOS Simulator,name=iPhone 18'",
        "xcodebuild \\\n  -scheme App \\\n  -destination \"id=7178462E-5E8E-4BB7-BA0A-2857B268EA2F\" \\\n  test | tail -5",
        "U=7178462E; xcodebuild test -scheme App -destination id=$U",
        "DEVELOPER_DIR=/X timeout 600 xcodebuild test-without-building -destination \"$DEST\"",
        "OUT=$(xcrun simctl boot $U 2>&1)",
        "echo \"$(xcrun simctl boot $U)\"",
        "bash -lc 'cd App && xcrun simctl boot $U'",
        "for u in $A $B; do xcrun simctl boot $u; done",
        "if ! xcrun simctl boot $U; then echo no; fi",
        "open -a Simulator",
        "open -a /Applications/Xcode.app/Contents/Developer/Applications/Simulator.app",
        "nohup $ANDROID_HOME/emulator/emulator -avd qr-phone -no-window &",
        "~/Library/Android/sdk/emulator/emulator @Pixel_9 > /dev/null 2>&1 &",
        "./gradlew :app:connectedDebugAndroidTest",
        "npx expo run:ios",
        "cat > a.txt <<'EOT'\nhello\nEOT\nxcrun simctl boot $U",
    ])
    func starts(command: String) {
        #expect(SimulatorCommand.inShell(command) == .starts)
    }

    @Test(arguments: [
        "xcrun simctl launch booted com.example.app",
        "xcrun simctl io $U screenshot /tmp/a.png",
        "xcrun simctl --set /tmp/set install $U App.app",
        "xcrun simctl shutdown $A; xcrun simctl install $B App.app",
    ])
    func uses(command: String) {
        #expect(SimulatorCommand.inShell(command) == .uses)
    }

    @Test(arguments: [
        "xcrun simctl list devices | grep Booted",
        "xcrun simctl shutdown all",
        "grep -rn \"simctl boot\" scripts",
        "grep -rn 'xcrun simctl boot' .",
        "git commit -m \"Stop calling xcrun simctl boot; use bench\"",
        "git commit -m \"$(cat <<'EOT'\nRun xcrun simctl boot first\n\nxcrun simctl boot x\nEOT\n)\"",
        "cat > boot.sh <<'EOT'\nxcrun simctl boot $U\nEOT",
        "# xcrun simctl boot $U\nls",
        "xcodebuild -scheme App -destination 'platform=iOS Simulator,name=iPhone 18' build",
        "xcodebuild test -scheme BenchTests -destination 'platform=macOS'",
        "DEST='platform=macOS'; xcodebuild test -scheme BenchTests -destination \"$DEST\"",
        "xcodebuild test -scheme App -destination 'platform=iOS,id=00008150-001A2B3C4D5E6F70'",
        "xcodebuild test -scheme App -destination id=00008150-001A2B3C4D5E6F70",
        "./gradlew assembleDebug testDebugUnitTest",
        "$ANDROID_HOME/emulator/emulator -list-avds",
        "make test",
        "swift test",
        "echo 'unterminated",
        "echo $(unterminated",
        "",
    ])
    func neither(command: String) {
        #expect(SimulatorCommand.inShell(command) == nil)
    }

    @Test func readsHookEvents() {
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"Bash","tool_input":{"command":"xcrun simctl boot X"}}"#) == .starts)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"shell","tool_input":{"command":["bash","-lc","xcrun simctl boot X"]}}"#) == .starts)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"Read","tool_input":{"file_path":"/simctl boot"}}"#) == nil)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"mcp__XcodeBuildMCP__boot_sim","tool_input":{}}"#) == .starts)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"mcp__XcodeBuildMCP__build_run_sim","tool_input":{}}"#) == .starts)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"mcp__facet__capture_simulator","tool_input":{}}"#) == .uses)
        #expect(SimulatorCommand.inHookEvent(#"{"tool_name":"mcp__x__simplify_run","tool_input":{}}"#) == nil)
        #expect(SimulatorCommand.inHookEvent("not json") == nil)
    }
}

/// `#expect` can't call something that changes a struct.
private final class Line {
    var turns: SimulatorTurns
    init(limit: Int?) { turns = SimulatorTurns(limit: limit) }
    var limit: Int? { get { turns.limit } set { turns.limit = newValue } }
    var holders: [SimulatorTurns.Holder] { turns.holders }
    var waiters: [SimulatorTurns.Waiter] { turns.waiters }
    func ask(_ tab: UUID, at now: Date) -> Bool { turns.ask(tab, at: now) }
    func finish(_ tab: UUID) { turns.finish(tab) }
    func ahead(of tab: UUID, at now: Date) -> Int { turns.ahead(of: tab, at: now) }
    func tidy(at now: Date, anyRunning: Bool, activity: (UUID) -> SimulatorTurns.Activity) {
        turns.tidy(at: now, anyRunning: anyRunning, activity: activity)
    }
}

struct SimulatorTurnsTests {
    private let a = UUID(), b = UUID(), c = UUID()
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start + seconds }

    @Test func oneAtATimeInTheOrderTheyAsked() {
        let turns = Line(limit: 1)
        #expect(turns.ask(a, at: at(0)))
        #expect(!turns.ask(b, at: at(1)))
        #expect(!turns.ask(c, at: at(2)))
        #expect(turns.ahead(of: c, at: at(2)) == 1)
        #expect(turns.ask(a, at: at(3)))
        turns.finish(a)
        #expect(!turns.ask(c, at: at(4)))
        #expect(turns.ask(b, at: at(5)))
        turns.finish(b)
        #expect(turns.ask(c, at: at(6)))
        #expect(turns.waiters.isEmpty)
    }

    @Test func nobodyWaitsBehindAnAgentThatStoppedAsking() {
        let turns = Line(limit: 1)
        _ = turns.ask(a, at: at(0))
        _ = turns.ask(b, at: at(1))
        turns.finish(a)
        #expect(turns.ask(c, at: at(60)))
        // B kept its place for next time.
        #expect(!turns.ask(b, at: at(61)))
        #expect(turns.waiters.first?.since == at(1))
    }

    @Test func theLimitCanBeRaisedOrTakenAway() {
        let turns = Line(limit: 1)
        _ = turns.ask(a, at: at(0))
        #expect(!turns.ask(b, at: at(1)))
        turns.limit = 2
        #expect(turns.ask(b, at: at(2)))
        #expect(!turns.ask(c, at: at(3)))
        turns.limit = nil
        #expect(turns.ask(c, at: at(4)))
    }

    @Test func aForgottenTurnEnds() {
        func left(after seconds: TimeInterval, anyRunning: Bool = true, _ activity: SimulatorTurns.Activity) -> Bool {
            let turns = Line(limit: 1)
            _ = turns.ask(a, at: at(0))
            turns.tidy(at: at(seconds), anyRunning: anyRunning) { _ in activity }
            return turns.holders.isEmpty
        }
        #expect(left(after: 1, .gone))
        #expect(!left(after: 7200, .building))
        #expect(!left(after: 300, .working))
        #expect(left(after: 601, .working))
        #expect(left(after: 121, anyRunning: false, .working))
        #expect(!left(after: 60, .resting))
        #expect(left(after: 121, .resting))
    }

    @Test func buildingCountsAsUsingIt() {
        let turns = Line(limit: 1)
        _ = turns.ask(a, at: at(0))
        turns.tidy(at: at(3000), anyRunning: true) { _ in .building }
        turns.tidy(at: at(3060), anyRunning: false) { _ in .working }
        #expect(turns.holders.count == 1)
    }

    @Test func aClosedTabLeavesTheLine() {
        let turns = Line(limit: 1)
        _ = turns.ask(a, at: at(0))
        _ = turns.ask(b, at: at(1))
        turns.tidy(at: at(2), anyRunning: true) { $0 == b ? .gone : .working }
        #expect(turns.waiters.isEmpty)
        #expect(turns.holders.count == 1)
    }
}
