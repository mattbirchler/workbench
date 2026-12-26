import Foundation

/// The title an agent gives its terminal, without the mark some put in
/// front of it. Claude Code writes "✳ Fix the sidebar" when it's idle and a
/// spinner there while it works. iOS draws ✳ as a green emoji, and the app
/// has marks of its own for how a session stands.
public enum AgentTitle {
    /// Only the marks agents are known to use go, and only with a space
    /// after them, so an emoji in a name you gave a tab stays.
    public static func withoutMark(_ title: String) -> String {
        guard let first = title.first, first.unicodeScalars.first.map(isMark) == true,
              title.dropFirst().first?.isWhitespace == true else { return title }
        return title.dropFirst().trimmingCharacters(in: .whitespaces)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00B7, 0x2722, 0x2733, 0x2736, 0x273B, 0x273D: true // · ✢ ✳ ✶ ✻ ✽
        case 0x25D0...0x25D3: true // ◐ ◑ ◒ ◓
        case 0x2800...0x28FF: true // braille spinners
        default: false
        }
    }
}
