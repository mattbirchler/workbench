import AppKit
import BenchKit
import Darwin
import Foundation
import Testing
@testable import Bench

/// Stopping the companion server lets go of everything a phone was
/// holding: its connection, its place in the device list, and the file
/// monitor behind its Files screen, whose FSEvents stream used to keep
/// running for the rest of the process.
@MainActor
struct CompanionServerTests {
    /// A port nothing is listening on right now.
    private func freePort() throws -> UInt16 {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                bind(socket, pointer, length) == 0 && getsockname(socket, pointer, &length) == 0
            }
        }
        try #require(bound)
        return UInt16(bigEndian: address.sin_port)
    }

    private func until(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(condition(), "\(what) didn't happen in time")
    }

    private func next(_ task: URLSessionWebSocketTask) async throws -> ServerMessage {
        let message = try await task.receive()
        let data: Data
        switch message {
        case .data(let d): data = d
        case .string(let s): data = Data(s.utf8)
        @unknown default: throw CancellationError()
        }
        return try CompanionCoding.decoder.decode(ServerMessage.self, from: data)
    }

    private func send(_ message: ClientMessage, over task: URLSessionWebSocketTask) async throws {
        try await task.send(.data(CompanionCoding.encoder.encode(message)))
    }

    @Test func stopLetsGoOfAConnectedPhoneAndItsFileMonitor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: folder.appendingPathComponent("README.md"))
        let projectID = UUID()
        let state = folder.appendingPathComponent("state.json")
        try Data("""
        {"projects":[{"id":"\(projectID.uuidString)","path":"\(folder.path)","tabs":[]}],"pins":[],"groups":[]}
        """.utf8).write(to: state)

        let store = AppStore(fileURL: state)
        let project = try #require(store.project(projectID))
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let files = FileListMonitors()
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: files, icons: ProjectIcons(),
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        try await until("the server starting") { server.isRunning }

        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        try await send(.hello(token: "pairing-code", device: "Test phone"), over: task)
        var welcomed = false
        for _ in 0..<5 where !welcomed {
            if case .welcome = try await next(task) { welcomed = true }
        }
        #expect(welcomed)
        try await until("the phone being listed") { server.connectedDevices == ["Test phone"] }

        try await send(.watchFiles(projectID: projectID), over: task)
        let monitor = files.monitor(for: project)
        try await until("the file monitor starting") { monitor.isWatching }

        server.stop()
        #expect(server.connectedDevices.isEmpty)
        #expect(!server.isRunning)
        #expect(!monitor.isWatching)
        // The phone's socket is closed too: nothing more arrives on it.
        await #expect(throws: (any Error).self) {
            for _ in 0..<20 { _ = try await next(task) }
        }
        task.cancel(with: .normalClosure, reason: nil)
    }

    /// Reads until a message `pick` wants turns up, or fails after a while
    /// rather than waiting on a quiet socket for good.
    private func wait<T: Sendable>(on task: URLSessionWebSocketTask, for what: String,
                                   _ pick: @escaping @Sendable (ServerMessage) -> T?) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask {
                while true {
                    let message = try await task.receive()
                    let data: Data
                    switch message {
                    case .data(let d): data = d
                    case .string(let s): data = Data(s.utf8)
                    @unknown default: continue
                    }
                    if let found = pick(try CompanionCoding.decoder.decode(ServerMessage.self, from: data)) { return found }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                // Reading doesn't notice being cancelled, only the socket closing.
                task.cancel(with: .normalClosure, reason: nil)
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return try #require(first, "\(what) didn't arrive in time")
        }
    }

    /// A second device connecting at the moment something changed is sent
    /// the new list, and the first one still has to hear about it too.
    @Test func aDeviceConnectingDoesntHideAChangeFromTheOthers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let projectID = UUID()
        let state = folder.appendingPathComponent("state.json")
        try Data("""
        {"projects":[{"id":"\(projectID.uuidString)","path":"\(folder.path)","tabs":[]}],"pins":[],"groups":[]}
        """.utf8).write(to: state)
        let store = AppStore(fileURL: state)
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: FileListMonitors(), icons: ProjectIcons(),
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        defer { server.stop() }
        try await until("the server starting") { server.isRunning }

        func connect(_ name: String, accepts: [String]? = nil) async throws -> URLSessionWebSocketTask {
            let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
            task.resume()
            try await send(.hello(token: "pairing-code", device: name, accepts: accepts), over: task)
            _ = try await wait(on: task, for: "\(name)'s projects") { if case .projects(let list) = $0 { list } else { nil } }
            return task
        }
        let first = try await connect("First"), second = try await connect("Second")
        let newer = try await connect("Newer", accepts: [CompanionFeature.projectChanges])
        defer { for task in [first, second, newer] { task.cancel(with: .normalClosure, reason: nil) } }

        // Let the project's first git status and the like arrive: any later
        // change would send the whole list again and hide the problem.
        var seen = server.latestSnapshot, quietSince = ContinuousClock.now
        while ContinuousClock.now - quietSince < .seconds(2.5) {
            try await Task.sleep(for: .milliseconds(100))
            if server.latestSnapshot != seen { (seen, quietSince) = (server.latestSnapshot, .now) }
        }

        // Nothing else runs between these two, so the change is news to
        // the welcome rather than to the once-a-second look.
        store.renameProject(projectID, to: "Renamed")
        server.welcome(try #require(server.clients.values.first { $0.device == "Second" }))
        for task in [first, second] {
            _ = try await wait(on: task, for: "the new name") { message -> Bool? in
                if case .projects(let list) = message, list.projects.first?.name == "Renamed" { return true }
                return nil
            }
        }
        // One that can take it is sent only the project that changed.
        let update = try await wait(on: newer, for: "the change") { message -> ProjectsUpdate? in
            if case .projects = message { Issue.record("sent the whole list again") }
            if case .projectChanges(let update) = message, update.projects.first?.name == "Renamed" { return update }
            return nil
        }
        #expect(update.projects.map(\.id) == [projectID])
        #expect(update.order == nil)
        #expect(update.rest == nil)
    }

    /// An older app gets every icon with the welcome. One that says it can
    /// is told what there is, and gets the ones it asks for.
    @Test func iconsAreOnlySentWhenAskedFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let bitmap = try #require(picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("favicon.png"))
        let projectID = UUID()
        let state = folder.appendingPathComponent("state.json")
        try Data("""
        {"projects":[{"id":"\(projectID.uuidString)","path":"\(folder.path)","tabs":[]}],"pins":[],"groups":[]}
        """.utf8).write(to: state)
        let store = AppStore(fileURL: state)
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let icons = ProjectIcons()
        icons.reload(try #require(store.project(projectID)))
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: FileListMonitors(), icons: icons,
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        try await until("the icon loading") { !snapshots.iconData().isEmpty }
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        defer { server.stop() }
        try await until("the server starting") { server.isRunning }
        let url = URL(string: "ws://127.0.0.1:\(port)")!
        let old = URLSession.shared.webSocketTask(with: url), new = URLSession.shared.webSocketTask(with: url)
        defer { for task in [old, new] { task.cancel(with: .normalClosure, reason: nil) } }

        old.resume()
        try await send(.hello(token: "pairing-code", device: "Old"), over: old)
        let all = try await wait(on: old, for: "every icon") { if case .icons(let icons) = $0 { icons } else { nil } }
        let icon = try #require(all[projectID])

        new.resume()
        try await send(.hello(token: "pairing-code", device: "New", accepts: [CompanionFeature.iconList]), over: new)
        let list = try await wait(on: new, for: "the list") { message -> [UUID: String]? in
            if case .icons = message { Issue.record("sent every icon anyway") }
            if case .iconList(let list) = message { return list }
            return nil
        }
        #expect(list == [projectID: IconHash.of(icon)])
        try await send(.wantIcons([projectID, UUID()]), over: new)
        let some = try await wait(on: new, for: "the icon") { if case .someIcons(let icons) = $0 { icons } else { nil } }
        #expect(some == [projectID: icon])
    }

    /// Messages are compressed for a device that says it can read them,
    /// from the first list on, and arrive in the order they were sent.
    @Test func bigMessagesAreCompressedForThoseThatCanReadThem() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let projects = (0..<20).map { #"{"id":"\#(UUID().uuidString)","path":"\#(folder.path)/\#($0)","tabs":[]}"# }
        let state = folder.appendingPathComponent("state.json")
        try Data(#"{"projects":[\#(projects.joined(separator: ","))],"pins":[],"groups":[]}"#.utf8).write(to: state)
        let store = AppStore(fileURL: state)
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: FileListMonitors(), icons: ProjectIcons(),
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        defer { server.stop() }
        try await until("the server starting") { server.isRunning }

        for accepts in [nil, [CompanionFeature.deflate]] {
            let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
            task.resume()
            defer { task.cancel(with: .normalClosure, reason: nil) }
            try await send(.hello(token: "pairing-code", device: "Phone", accepts: accepts), over: task)
            try await send(.ping, over: task)
            var order: [String] = [], packed = false
            while order.last != "pong", order.count < 10 {
                guard case .data(let frame) = try await task.receive() else { continue }
                let message = try CompanionCoding.decoder.decode(ServerMessage.self, from: try #require(PackedFrame.unpack(frame)))
                switch message {
                case .welcome: order.append("welcome")
                case .icons: order.append("icons")
                case .projects(let list) where order.last != "projects":
                    order.append("projects")
                    #expect(list.projects.count == 20)
                    packed = frame.first != UInt8(ascii: "{")
                case .pong: order.append("pong")
                default: break
                }
            }
            #expect(order == ["welcome", "icons", "projects", "pong"])
            #expect(packed == (accepts != nil))
        }
    }

    /// Another Mac saves a file it edited, looks through this Mac's
    /// folders, and adds one as a project.
    @Test func anotherMacSavesAFileAndAddsAProject() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-server-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        let other = folder.appendingPathComponent("other-project")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("hello\n".utf8).write(to: folder.appendingPathComponent("README.md"))
        let projectID = UUID()
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("bench-state-\(UUID().uuidString).json")
        try Data("""
        {"projects":[{"id":"\(projectID.uuidString)","path":"\(folder.path)","tabs":[]}],"pins":[],"groups":[]}
        """.utf8).write(to: state)

        let store = AppStore(fileURL: state)
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: FileListMonitors(), icons: ProjectIcons(),
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        defer { server.stop() }
        try await until("the server starting") { server.isRunning }

        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }
        try await send(.hello(token: "pairing-code", device: "Test Mac"), over: task)
        let features = try await wait(on: task, for: "the welcome") { message -> [String]? in
            if case .welcome(_, _, let features, _) = message { return features ?? [] }
            return nil
        }
        #expect(features.contains(CompanionFeature.editFiles))
        #expect(features.contains(CompanionFeature.addProject))

        // Saving a file the project lists.
        try await send(.writeFile(projectID: projectID, path: "README.md", text: "edited\n"), over: task)
        let saveProblem = try await wait(on: task, for: "the save's answer") { message -> String?? in
            if case .fileSaved(_, "README.md", let problem) = message { return .some(problem) }
            return nil
        }
        #expect(saveProblem == nil)
        #expect(try String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8) == "edited\n")

        // The same file a part at a time, and only from inside the project.
        #expect(features.contains(CompanionFeature.fileParts))
        try await send(.readFilePart(projectID: projectID, path: "README.md", offset: 2, length: 3), over: task)
        let part = try await wait(on: task, for: "part of the file") { message -> FilePart? in
            if case .filePart(_, "README.md", 2, 3, let part, _) = message { return part }
            return nil
        }
        #expect(part.data == Data("ite".utf8))
        #expect(part.total == 7)
        try await send(.readFilePart(projectID: projectID, path: "../\(state.lastPathComponent)", offset: 0, length: 10), over: task)
        let refused = try await wait(on: task, for: "the refused part") { message -> Bool? in
            if case .filePart(_, _, 0, 10, let part, let problem) = message { return part == nil && problem != nil }
            return nil
        }
        #expect(refused)

        // A path that climbs out of the project is refused and nothing is written.
        try await send(.writeFile(projectID: projectID, path: "../escaped.txt", text: "no\n"), over: task)
        let escapeProblem = try await wait(on: task, for: "the refusal") { message -> String?? in
            if case .fileSaved(_, "../escaped.txt", let problem) = message { return .some(problem) }
            return nil
        }
        #expect(escapeProblem != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent("escaped.txt").path))

        // Looking through folders, then adding one.
        try await send(.browseFolder(path: folder.path), over: task)
        let listing = try await wait(on: task, for: "the folder") { message -> FolderListing? in
            if case .folder(let listing) = message { return listing }
            return nil
        }
        #expect(listing.folders == ["other-project"])

        try await send(.addProject(path: other.path), over: task)
        let added = try await wait(on: task, for: "the new project") { message -> UUID?? in
            if case .projectAdded(_, let id, _) = message { return .some(id) }
            return nil
        }
        let newID = try #require(added)
        #expect(store.project(newID)?.path == other.path)
        // It waits on its start page: no agent was started for it.
        #expect(store.project(newID)?.tabs.isEmpty == true)

        try await send(.addProject(path: folder.appendingPathComponent("missing").path), over: task)
        let missing = try await wait(on: task, for: "the missing folder's answer") { message -> String?? in
            if case .projectAdded(_, nil, let problem) = message { return .some(problem) }
            return nil
        }
        #expect(missing != nil)
    }

    /// Another Mac asks for the terminal of a session, which only works
    /// once it has said it knows what that is.
    @Test func terminalsAreOfferedAndOnlyToThoseThatAsk() async throws {
        #expect(CompanionServer.features.contains(CompanionFeature.terminal))
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("bench-state-\(UUID().uuidString).json")
        let store = AppStore(fileURL: state)
        let terminals = TerminalManager(store: store)
        let pullRequests = PullRequests()
        let snapshots = CompanionSnapshots(store: store, terminals: terminals, pullRequests: pullRequests, deployments: Deployments(),
                                           monitors: RepoMonitors(), files: FileListMonitors(), icons: ProjectIcons(),
                                           cleaner: WorktreeCleaner(store: store, terminals: terminals, pullRequests: pullRequests),
                                           shortcuts: TabShortcuts(), ports: PortScanner())
        let port = try freePort()
        let server = CompanionServer(snapshots: snapshots, token: { "pairing-code" }, port: port)
        server.start()
        defer { server.stop() }
        try await until("the server starting") { server.isRunning }
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        func watching() -> Int { server.clients.values.reduce(0) { $0 + $1.watchingTerminals.count } }
        let tab = UUID()
        try await send(.hello(token: "pairing-code", device: "Test Mac"), over: task)
        // Without the feature: ignored. The ping's answer says it was read.
        try await send(.watchTerminal(sessionID: tab), over: task)
        try await send(.ping, over: task)
        _ = try await wait(on: task, for: "the pong") { if case .pong = $0 { true } else { nil } }
        #expect(watching() == 0)

        try await send(.features([CompanionFeature.terminal]), over: task)
        try await send(.watchTerminal(sessionID: tab), over: task)
        try await until("watching") { watching() == 1 }
        // A tab that isn't there is no trouble, typed into or let go of.
        try await send(.terminalInput(sessionID: tab, input: .typed("x")), over: task)
        try await send(.unwatchTerminal(sessionID: tab), over: task)
        try await until("letting go") { watching() == 0 }
    }
}
