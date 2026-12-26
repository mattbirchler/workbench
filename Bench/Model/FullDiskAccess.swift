import AppKit
import Foundation

/// Whether macOS lets Workbench, and so everything run in its tabs, read
/// other apps' data.
///
/// macOS holds Workbench responsible for what its tabs do. Without Full
/// Disk Access a tool in a tab can't read another app's container, and
/// since macOS 27 it's refused without the user ever being asked. That's
/// what stops 1Password's `op` from finding the 1Password app: it looks
/// for the app's settings in 1Password's group container.
enum FullDiskAccess {
    /// Files only an app with Full Disk Access can open. Opening one never
    /// makes macOS ask for anything.
    private static let guarded = [
        NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
        "/Library/Application Support/com.apple.TCC/TCC.db",
    ]

    /// Whether this Workbench has it. macOS settles this when an app
    /// starts, so turning it on in System Settings shows here, and reaches
    /// tabs, only after Workbench restarts.
    static var isGranted: Bool { isGranted(opening: guarded) }

    /// True if any of the files opens for reading.
    static func isGranted(opening paths: [String]) -> Bool {
        paths.contains { path in
            let descriptor = open(path, O_RDONLY | O_CLOEXEC)
            guard descriptor >= 0 else { return false }
            close(descriptor)
            return true
        }
    }

    /// Opens System Settings at Privacy & Security › Full Disk Access.
    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}
