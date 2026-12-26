import Darwin
import Foundation

/// Reading what a running Android emulator is, and shutting it down.
///
/// Each emulator is one process: the Android SDK's own copy of QEMU, started
/// with the name of a virtual device. That device's folder says what it is.
nonisolated enum AndroidEmulator {
    /// What the process's program is called, up to the Mac's chip and
    /// whether it has a window: "qemu-system-aarch64-headless".
    static let processPrefix = "qemu-system-"

    /// The SDK folder an emulator runs from, or nil when this is some other
    /// QEMU machine. The program is at
    /// <SDK>/emulator/qemu/<platform>/qemu-system-<chip>.
    static func sdk(forProgram path: String) -> URL? {
        guard let range = path.range(of: "/emulator/qemu/", options: .backwards) else { return nil }
        return URL(fileURLWithPath: String(path[..<range.lowerBound]))
    }

    /// The virtual device named when it was started: "-avd Pixel_9" or "@Pixel_9".
    static func deviceName(in arguments: [String]) -> String? {
        if let flag = arguments.firstIndex(of: "-avd"), flag + 1 < arguments.count { return arguments[flag + 1] }
        return arguments.dropFirst().first { $0.hasPrefix("@") && $0.count > 1 }.map { String($0.dropFirst()) }
    }

    static func describe(pid: pid_t, started: Date, sdk: URL, arguments: [String],
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Simulator {
        let device = deviceName(in: arguments)
        let config = device.map { self.config(of: $0, home: home) } ?? [:]
        // The same device can run more than once, so its name isn't an ID.
        return Simulator(id: "android-\(pid)", pid: pid,
                         name: name(of: device, config: config),
                         runtime: runtimeName(target: config["target"] ?? ""),
                         kind: kind(config), bootedAt: started, deviceSet: nil,
                         androidSDK: sdk, hasNoWindow: arguments.contains("-no-window"))
    }

    /// The name shown in Android Studio. Without one, the device's file
    /// name, which has underscores for spaces.
    static func name(of device: String?, config: [String: String]) -> String {
        if let shown = config["avd.ini.displayname"], !shown.isEmpty { return shown }
        return device?.replacingOccurrences(of: "_", with: " ") ?? "Android Emulator"
    }

    /// "android-37.2" becomes "Android 17". Devices carry the API level, and
    /// since Android 13 (level 33) the two have moved together. Older or
    /// preview levels are shown as they are.
    static func runtimeName(target: String) -> String {
        guard let level = target.split(separator: "-").last, target.contains("-") else { return "Android" }
        guard let major = level.split(separator: ".").first.flatMap({ Int($0) }), major >= 33 else {
            return "Android API \(level)"
        }
        return "Android \(major - 20)"
    }

    static func kind(_ config: [String: String]) -> Simulator.Kind {
        let tag = config["tag.id"] ?? ""
        if tag.contains("wear") { return .watch }
        if tag.contains("tv") { return .tv }
        if tag.contains("xr") { return .vision }
        if tag.contains("automotive") { return .other }
        // Android calls a screen at least 600 points across a tablet. An
        // open foldable is that wide too, but it's still a phone.
        if config["hw.sensor.hinge"] != "yes",
           let width = config["hw.lcd.width"].flatMap(Int.init), let height = config["hw.lcd.height"].flatMap(Int.init),
           let density = config["hw.lcd.density"].flatMap(Int.init), density > 0,
           min(width, height) * 160 / density >= 600 {
            return .tablet
        }
        return .phone
    }

    /// A device's settings, from <home>/.android/avd/<name>.ini, which says
    /// where its folder is.
    private static func config(of device: String, home: URL) -> [String: String] {
        let devices = home.appendingPathComponent(".android/avd")
        let pointer = read(devices.appendingPathComponent("\(device).ini"))
        let folder = pointer["path"].map { URL(fileURLWithPath: $0) } ?? devices.appendingPathComponent("\(device).avd")
        return pointer.merging(read(folder.appendingPathComponent("config.ini"))) { _, new in new }
    }

    private static func read(_ file: URL) -> [String: String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [:] }
        return settings(in: text)
    }

    /// Lines like "hw.lcd.width = 1080", with or without the spaces.
    static func settings(in text: String) -> [String: String] {
        var found: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            found[line[..<equals].trimmingCharacters(in: .whitespaces)] =
                line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return found
    }

    // MARK: Memory

    /// What an emulator really holds, from the figure macOS gives. macOS
    /// (and so Activity Monitor) counts the virtual device's own memory
    /// twice: as the program's, and again as the virtual machine's. That
    /// made a 4 GB emulator look like 8.
    static func memory(footprint: UInt64, device: UInt64) -> UInt64 {
        footprint > device ? footprint - device : footprint
    }

    /// The size of the virtual device's own memory. It's the unlabeled
    /// memory the program shares with the virtual machine.
    static func deviceMemory(of pid: pid_t) -> UInt64 {
        var total: UInt64 = 0
        var address: UInt64 = 0
        var region = proc_regioninfo()
        let size = Int32(MemoryLayout<proc_regioninfo>.size)
        while proc_pidinfo(pid, PROC_PIDREGIONINFO, address, &region, size) == size {
            if region.pri_share_mode == UInt32(SM_TRUESHARED), region.pri_user_tag == 0 { total += region.pri_size }
            let next = region.pri_address + region.pri_size
            guard next > address else { break }
            address = next
        }
        return total
    }

    // MARK: Shutting down

    /// The adb command that shuts an emulator down: the program and its
    /// arguments. Nil when adb has no way to reach it.
    ///
    /// adb knows an emulator by its console port. That has to be the port it
    /// holds, not the one it was started with: two can be started with the
    /// same one, and the second would be shut down in place of the first.
    static func shutDownCommand(sdk: URL, listeningOn ports: Set<Int>) -> (program: URL, arguments: [String])? {
        guard let port = consolePort(in: ports) else { return nil }
        let adb = sdk.appendingPathComponent("platform-tools/adb")
        return (adb, ["-s", "emulator-\(port)", "emu", "kill"])
    }

    /// An emulator's console is on an even port with adb's on the one after,
    /// from 5554 up.
    static func consolePort(in ports: Set<Int>) -> Int? {
        ports.sorted().first { $0 >= 5554 && $0 <= 5682 && $0.isMultiple(of: 2) && ports.contains($0 + 1) }
    }

    /// The TCP ports a process is listening on.
    static func listeningPorts(of pid: pid_t) -> Set<Int> {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 32)
        let filled = files.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        var ports: Set<Int> = []
        for file in files.prefix(max(0, Int(filled)) / stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var socket = socket_fdinfo()
            let length = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, length) == length,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP),
                  socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let port = socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport
            ports.insert(Int(UInt16(truncatingIfNeeded: port).byteSwapped))
        }
        return ports
    }
}
