import Testing
@testable import Bench

/// Telling from this Mac's tunnel addresses whether Tailscale is on, so
/// Workbench never runs its tool (which can start the VPN) while it's off.
struct TailscaleConnectedTests {
    @Test func offWithNoTunnelOrSomeoneElses() {
        #expect(Tailscale.evidence(in: []) == .none)
        #expect(Tailscale.evidence(in: ["fe80::1%utun0", "10.8.0.2", "100.63.0.1", "100.128.0.1", "fd00::1"]) == .none)
    }

    @Test func itsIPv6RangeIsCertain() {
        #expect(Tailscale.evidence(in: ["fe80::1%utun4", "100.101.102.103", "fd7a:115c:a1e0::1:2"]) == .certain)
    }

    @Test func theSharedRangeAloneIsOnlyPossible() {
        #expect(Tailscale.evidence(in: ["100.64.0.1"]) == .possible)
        #expect(Tailscale.evidence(in: ["100.127.255.254"]) == .possible)
    }
}
