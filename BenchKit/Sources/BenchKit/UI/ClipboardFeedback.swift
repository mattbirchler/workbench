import Foundation

/// Hook that lets shared `BenchKit` views notify the host app when a menu-driven
/// copy action puts something on the clipboard, so Workbench on Mac can confirm
/// it with a toast without `BenchKit` depending on the app's UI.
@MainActor
public enum ClipboardFeedback {
    public static var onCopy: ((_ message: String, _ symbol: String) -> Void)?

    public static func copied(_ message: String, symbol: String = "doc.on.doc") {
        onCopy?(message, symbol)
    }
}
