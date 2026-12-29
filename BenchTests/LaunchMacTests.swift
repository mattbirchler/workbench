import BenchKit
import Foundation
import Testing
@testable import Bench

/// Opening to another Mac's projects at launch (BIR-735).
@MainActor
struct LaunchMacTests {
    private let folder: URL
    private var file: URL { folder.appendingPathComponent("remote-macs.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-launch-mac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Nothing listens on port 1, so these never connect.
    private func info(_ port: Int = 1, mac: String? = nil) -> PairingInfo {
        PairingInfo(host: "ws://127.0.0.1:\(port)", token: "test",
                    local: mac.map { .init(mac: $0, fingerprint: "test") })
    }

    private func snapshot(_ names: String...) -> ProjectsSnapshot {
        ProjectsSnapshot(projects: names.map {
            CompanionProject(id: UUID(), name: $0, repoName: $0, path: "/tmp/\($0)", activity: .idle)
        })
    }

    @Test func theChoiceIsSavedAndOnlyOneMacHasIt() {
        let macs = RemoteMacs(file: file)
        macs.add(info(1))
        macs.add(info(2))
        #expect(macs.launchHost == nil)
        macs.openAtLaunch(host: info(1).host)
        macs.openAtLaunch(host: info(2).host)
        #expect(RemoteMacs(file: file).launchHost == info(2).host)
        macs.openAtLaunch(host: nil)
        #expect(RemoteMacs(file: file).launchHost == nil)
    }

    @Test func forgettingTheMacGoesBackToThisOne() {
        let macs = RemoteMacs(file: file)
        macs.add(info(1))
        macs.add(info(2))
        macs.openAtLaunch(host: info(1).host)
        macs.forget(host: info(1).host)
        #expect(macs.launchHost == nil)
        #expect(RemoteMacs(file: file).launchHost == nil)
    }

    @Test func pairingAgainKeepsTheChoice() {
        let macs = RemoteMacs(file: file)
        macs.add(info(1, mac: "mini"))
        macs.openAtLaunch(host: info(1).host)
        macs.add(info(1, mac: "mini"))
        #expect(macs.launchHost == info(1).host)
        // The same Mac at a new address.
        macs.add(info(2, mac: "mini"))
        #expect(macs.macs.map(\.host) == [info(2).host])
        #expect(macs.launchHost == info(2).host)
    }

    @Test func macsSavedBeforeThisStillLoad() throws {
        try Data(#"[{"host":"ws://127.0.0.1:1","token":"test"}]"#.utf8).write(to: file)
        let macs = RemoteMacs(file: file)
        #expect(macs.macs.count == 1)
        #expect(macs.launchHost == nil)
    }

    @Test func aProjectOpensOnceTheMacConnects() throws {
        let store = AppStore(fileURL: folder.appendingPathComponent("state.json"))
        let projects = snapshot("Shop", "Blog")
        #expect(store.remoteToOpen(in: projects) == nil)
        store.sidebarHost = "mini"
        // Offline or still connecting.
        #expect(store.remoteToOpen(in: nil) == nil)
        // Settings, opened while waiting, isn't closed.
        store.settingsSection = .general
        #expect(store.remoteToOpen(in: projects) == nil)
        store.settingsSection = nil
        let first = try #require(store.remoteToOpen(in: projects))
        #expect(first == RemoteSelection(host: "mini", projectID: projects.projects[0].id))
        store.selectedRemote = first
        #expect(store.remoteToOpen(in: projects) == nil)
    }

    @Test func aProjectPickedOnAThirdMacStaysOpen() {
        let store = AppStore(fileURL: folder.appendingPathComponent("state.json"))
        store.sidebarHost = "mini"
        let picked = RemoteSelection(host: "studio", projectID: UUID())
        store.selectedRemote = picked
        #expect(store.sidebarHost == "studio")
        #expect(store.remoteToOpen(in: snapshot("Shop")) == nil)
        // From this Mac's list, a pinned project elsewhere leaves the sidebar be.
        store.sidebarHost = nil
        store.selectedRemote = RemoteSelection(host: "mini", projectID: UUID())
        #expect(store.sidebarHost == nil)
    }
}
