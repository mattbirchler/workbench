import Foundation
import Testing
@testable import Bench

/// Reading what an Android emulator is from how it was started and its
/// device's settings, and the command that shuts it down.
struct AndroidEmulatorTests {
    private let sdk = URL(fileURLWithPath: "/opt/android")

    @Test func onlyTheSDKsOwnQEMUIsAnEmulator() {
        #expect(AndroidEmulator.sdk(forProgram: "/opt/android/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless")?.path
                == "/opt/android")
        #expect(AndroidEmulator.sdk(forProgram: "/opt/homebrew/bin/qemu-system-aarch64") == nil)
    }

    @Test func theDeviceIsNamedEitherWay() {
        #expect(AndroidEmulator.deviceName(in: ["qemu", "-avd", "Pixel_9", "-no-window"]) == "Pixel_9")
        #expect(AndroidEmulator.deviceName(in: ["qemu", "@Pixel_9"]) == "Pixel_9")
        #expect(AndroidEmulator.deviceName(in: ["qemu", "-avd"]) == nil)
    }

    @Test func namesReadLikeAndroidStudio() {
        #expect(AndroidEmulator.name(of: "Pixel_9", config: ["avd.ini.displayname": "Pixel 9 Pro"]) == "Pixel 9 Pro")
        #expect(AndroidEmulator.name(of: "Pixel_9", config: [:]) == "Pixel 9")
        #expect(AndroidEmulator.name(of: nil, config: [:]) == "Android Emulator")
    }

    @Test func versionsComeFromTheAPILevel() {
        #expect(AndroidEmulator.runtimeName(target: "android-37.2") == "Android 17")
        #expect(AndroidEmulator.runtimeName(target: "android-33") == "Android 13")
        #expect(AndroidEmulator.runtimeName(target: "android-30") == "Android API 30")
        #expect(AndroidEmulator.runtimeName(target: "android-Baklava") == "Android API Baklava")
        #expect(AndroidEmulator.runtimeName(target: "") == "Android")
    }

    @Test func kindsComeFromTheScreenAndTheSystem() {
        func screen(_ width: Int, _ height: Int, _ density: Int, hinge: String = "no") -> [String: String] {
            ["hw.lcd.width": "\(width)", "hw.lcd.height": "\(height)", "hw.lcd.density": "\(density)",
             "hw.sensor.hinge": hinge, "tag.id": "google_apis_playstore"]
        }
        #expect(AndroidEmulator.kind(screen(1080, 2424, 420)) == .phone)
        #expect(AndroidEmulator.kind(screen(2560, 1600, 320)) == .tablet)
        #expect(AndroidEmulator.kind(screen(2076, 2152, 390, hinge: "yes")) == .phone)
        #expect(AndroidEmulator.kind(["tag.id": "android-wear"]) == .watch)
        #expect(AndroidEmulator.kind(["tag.id": "google-tv"]) == .tv)
        #expect(AndroidEmulator.kind([:]) == .phone)
    }

    @Test func aDeviceIsReadFromItsFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        // Its folder can be anywhere. The .ini beside the others points to it.
        let folder = home.appendingPathComponent("elsewhere/Tab.avd")
        let devices = home.appendingPathComponent(".android/avd")
        for each in [folder, devices] { try FileManager.default.createDirectory(at: each, withIntermediateDirectories: true) }
        try "path=\(folder.path)\ntarget=android-36\n".write(to: devices.appendingPathComponent("Tab.ini"), atomically: true, encoding: .utf8)
        try "avd.ini.displayname = My Tablet\nhw.lcd.width = 2560\nhw.lcd.height = 1600\nhw.lcd.density = 320\n"
            .write(to: folder.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)

        let found = AndroidEmulator.describe(pid: 42, started: Date(), sdk: sdk,
                                             arguments: ["qemu", "-avd", "Tab", "-no-window"], home: home)
        #expect(found.name == "My Tablet")
        #expect(found.runtime == "Android 16")
        #expect(found.kind == .tablet)
        #expect(found.origin == "No window")
        #expect(found.isAndroid)
    }

    @Test func theDevicesMemoryIsCountedOnce() {
        #expect(AndroidEmulator.memory(footprint: 8_100, device: 4_096) == 4_004)
        // Nothing to take off if macOS stops counting it twice.
        #expect(AndroidEmulator.memory(footprint: 4_000, device: 4_096) == 4_000)
    }

    @Test func shuttingDownUsesThePortItHolds() {
        let command = AndroidEmulator.shutDownCommand(sdk: sdk, listeningOn: [8554, 5585, 5584])
        #expect(command?.program.path == "/opt/android/platform-tools/adb")
        #expect(command?.arguments == ["-s", "emulator-5584", "emu", "kill"])
        // One that isn't holding a console port can't be reached by adb.
        #expect(AndroidEmulator.shutDownCommand(sdk: sdk, listeningOn: [59520, 59521]) == nil)
        #expect(AndroidEmulator.consolePort(in: [5555, 5556]) == nil)
    }

    @Test func aReusedProcessIDIsNotTakenForAnEmulator() {
        let stale = Simulator(id: "android-1", pid: getpid(), name: "Pixel 9", runtime: "", kind: .phone,
                              bootedAt: Date(), deviceSet: nil, androidSDK: sdk)
        #expect(!SimulatorScanner.isRunning(stale))
    }
}
