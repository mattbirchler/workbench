import AppKit
import Darwin
import Observation

/// A TCP port that a program started from a Bench tab is listening on.
nonisolated struct ListeningPort: Hashable, Identifiable {
    let port: Int
    /// The processes listening on it. Usually one.
    let pids: Set<pid_t>

    var id: Int { port }
    var url: URL { URL(string: "http://localhost:\(port)")! }
}

/// A local server and the name of the tab it's running in.
nonisolated struct LocalServer: Hashable, Identifiable {
    let port: ListeningPort
    let tabTitle: String?

    var id: Int { port.port }
}

/// Finds local servers (dev servers, previews, and so on) running in each tab.
///
/// Every terminal starts with `BENCH_TAB_ID` in its environment, and programs
/// inherit it. So Bench lists the listening sockets with lsof and reads each
/// listening process's environment to see which tab it came from. macOS hides
/// the environment of its own programs, so for those Bench falls back to the
/// tab's terminal device (see `TerminalSnapshot`).
///
/// The agents themselves are left out: Claude Code opens a local port of its
/// own in every session, which isn't a server you started, so without this
/// every agent tab showed a port. Build tools' own ports are left out too (see
/// `isBuildTool`): one Android build opens a dozen that no browser can use.
@Observable
final class PortScanner {
    private(set) var portsByTab: [UUID: [ListeningPort]] = [:]
    @ObservationIgnored private var timer: PacedTimer?
    @ObservationIgnored private var scanning = false

    nonisolated static let environmentKey = "BENCH_TAB_ID"

    init() {
        // lsof is costly, so it only runs while you're using Workbench, or
        // while another device shows this Mac's ports. Coming back scans
        // straight away.
        timer = PacedTimer(pace: { Attention.shared.pace(focused: 3, glance: nil, away: nil, remote: 3) }) { [weak self] in
            self?.scan()
        }
        scan()
    }

    func ports(forTab id: UUID) -> [ListeningPort] { portsByTab[id] ?? [] }

    /// All ports across a project's tabs, for the sidebar.
    func ports(for project: Project) -> [ListeningPort] {
        var merged: [Int: Set<pid_t>] = [:]
        for tab in project.tabs {
            for port in portsByTab[tab.id] ?? [] { merged[port.port, default: []].formUnion(port.pids) }
        }
        return merged.map { ListeningPort(port: $0.key, pids: $0.value) }.sorted { $0.port < $1.port }
    }

    /// A project's servers, each with the tab it was started from, for the
    /// right sidebar.
    func servers(for project: Project) -> [LocalServer] {
        ports(for: project).map { port in
            let tab = project.tabs.first { tab in portsByTab[tab.id]?.contains { $0.port == port.port } == true }
            return LocalServer(port: port, tabTitle: tab?.displayTitle)
        }
    }

    /// Asks the processes behind these ports to quit.
    func stop(_ ports: [ListeningPort]) {
        for pid in Set(ports.flatMap(\.pids)) { kill(pid, SIGTERM) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.scan() }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.readPorts()
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                if result != self.portsByTab { self.portsByTab = result }
            }
        }
    }

    // MARK: Reading

    nonisolated private static func readPorts() -> [UUID: [ListeningPort]] {
        var byTab: [UUID: [Int: Set<pid_t>]] = [:]
        let sockets = listeningSockets()
        // Built only if some listener's environment can't be read, which is
        // the case for macOS's own programs like /usr/bin/python3.
        var snapshot: TerminalSnapshot?
        for (pid, ports) in sockets {
            let details = ProcessDetails.read(pid)
            if let details, isHidden(details.arguments) { continue }
            var tab = details?.tabID
            if tab == nil {
                if snapshot == nil { snapshot = TerminalSnapshot.capture() }
                if let arguments = snapshot?.processes[pid]?.arguments, isHidden(arguments) { continue }
                tab = snapshot?.tab(of: pid)
            }
            guard let tab else { continue }
            for port in ports { byTab[tab, default: [:]][port, default: []].insert(pid) }
        }
        return byTab.mapValues { ports in
            ports.map { ListeningPort(port: $0.key, pids: $0.value) }.sorted { $0.port < $1.port }
        }
    }

    /// Listening TCP ports for every process this user can see, by pid.
    nonisolated private static func listeningSockets() -> [pid_t: Set<Int>] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pn"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        // -F output is one field per line: "p<pid>" then "n<address>" lines.
        var result: [pid_t: Set<Int>] = [:]
        var pid: pid_t?
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            switch line.first {
            case "p": pid = pid_t(line.dropFirst())
            case "n":
                guard let pid, let colon = line.lastIndex(of: ":"),
                      let port = Int(line[line.index(after: colon)...]) else { continue }
                result[pid, default: []].insert(port)
            default: continue
            }
        }
        return result
    }

    /// The programs the agents run as (see each provider's `program`).
    nonisolated static let agentPrograms = Set(Agents.allBackgrounds.map(\.program))

    /// Whether these are an agent's own arguments, by the program's name:
    /// "claude", "/opt/homebrew/bin/codex", and so on.
    nonisolated static func isAgent(_ arguments: [String]) -> Bool {
        guard let first = arguments.first, let name = first.split(separator: "/").last else { return false }
        return agentPrograms.contains(String(name))
    }

    /// Whether a program's ports are its own business, not a server to open.
    nonisolated static func isHidden(_ arguments: [String]) -> Bool {
        isAgent(arguments) || isBuildTool(arguments)
    }

    /// Android tools that listen only to talk to each other: the device
    /// bridge, and the emulator with its network helper.
    nonisolated static let buildPrograms: Set<String> = ["adb", "netsimd", "emulator"]

    /// Background Java programs that Gradle and Kotlin start for builds, by
    /// main class. A server you run with Gradle gets a process of its own, so
    /// it still shows.
    nonisolated static let buildClasses: Set<String> = [
        "org.gradle.launcher.daemon.bootstrap.GradleDaemon",
        "org.jetbrains.kotlin.daemon.KotlinCompileDaemon",
    ]

    /// Whether these are the arguments of a build tool's background program.
    nonisolated static func isBuildTool(_ arguments: [String]) -> Bool {
        guard let first = arguments.first, let name = first.split(separator: "/").last else { return false }
        if buildPrograms.contains(String(name)) { return true }
        // The emulator runs as its own copy of QEMU. Other QEMU machines can
        // forward a real server's port, so only the emulator's is left out.
        if first.contains("/emulator/qemu/") { return true }
        return name == "java" && arguments.contains(where: buildClasses.contains)
    }
}
