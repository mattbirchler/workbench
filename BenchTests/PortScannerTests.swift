import Testing
@testable import Bench

/// The agents' own ports stay out of a tab's list of servers.
struct PortScannerTests {
    @Test func agentsAreRecognizedByProgramName() {
        #expect(PortScanner.isAgent(["claude", "--settings", "hooks.json"]))
        #expect(PortScanner.isAgent(["/Users/me/.local/bin/claude"]))
        #expect(PortScanner.isAgent(["/opt/homebrew/bin/codex", "resume"]))
    }

    @Test func otherServersStay() {
        #expect(!PortScanner.isAgent(["node", "/app/node_modules/.bin/vite"]))
        #expect(!PortScanner.isAgent(["bun", "run", "dev"]))
        #expect(!PortScanner.isAgent(["python3", "-m", "http.server"]))
        #expect(!PortScanner.isAgent(["claude-proxy"]))
        #expect(!PortScanner.isAgent([]))
    }

    @Test func androidBuildToolsAreHidden() {
        #expect(PortScanner.isHidden(["adb", "-L", "tcp:5037", "fork-server", "server", "--reply-fd", "4"]))
        #expect(PortScanner.isHidden(["/opt/jdk/bin/java", "-Xmx2g", "-cp", "gradle-daemon-main.jar",
                                      "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.9.4"]))
        #expect(PortScanner.isHidden(["/opt/jdk/bin/java", "-cp", "kotlin.jar",
                                      "org.jetbrains.kotlin.daemon.KotlinCompileDaemon", "--daemon-runFilesPath"]))
        #expect(PortScanner.isHidden(["/sdk/emulator/netsimd"]))
        #expect(PortScanner.isHidden(["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless", "-avd", "phone"]))
    }

    @Test func javaServersAndOtherMachinesStay() {
        #expect(!PortScanner.isHidden(["/opt/jdk/bin/java", "-jar", "build/libs/server.jar"]))
        #expect(!PortScanner.isHidden(["java", "-cp", "app.jar", "com.example.ApplicationKt"]))
        #expect(!PortScanner.isHidden(["/opt/homebrew/bin/qemu-system-aarch64", "-nic", "user,hostfwd=tcp::8080-:80"]))
        #expect(!PortScanner.isHidden(["node", "/app/node_modules/.bin/vite"]))
        #expect(!PortScanner.isHidden([]))
    }
}
