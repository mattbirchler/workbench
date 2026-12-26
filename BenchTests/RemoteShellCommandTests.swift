import Testing
@testable import Bench

/// Open Shell on a paired Mac logs in to that Mac by name alone.
struct RemoteShellCommandTests {
    @Test func usesThePairingHostAsIs() {
        #expect(RemoteMacs.shellCommand(host: "mini.tail1234.ts.net", path: "/Users/me/Code")
            == #"ssh -t 'mini.tail1234.ts.net' 'cd "/Users/me/Code" && exec "$SHELL" -l'"#)
    }

    /// A Mac with something else on the root of Tailscale Serve publishes
    /// Workbench under /bench, and its pairing host carries that path.
    @Test func leavesOutThePathWorkbenchIsServedUnder() {
        #expect(RemoteMacs.shellCommand(host: "mini.tail1234.ts.net/bench", path: "/Users/me/Down\"loads")
            == #"ssh -t 'mini.tail1234.ts.net' 'cd "/Users/me/Down\"loads" && exec "$SHELL" -l'"#)
    }
}
