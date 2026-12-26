import Foundation

/// The effort level Claude Code saved for a model in its settings. Shown
/// until the transcript says what a session really runs at.
nonisolated enum ClaudeEffort {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (date: Date, settings: [String: Any])?

    /// Like "high", for a model named like "Opus 5.5". nil when nothing is
    /// saved, so Claude Code uses the model's own default. The older
    /// top-level "effortLevel" is left out: Claude Code doesn't apply it to
    /// newer models, so it would show a level the session isn't using.
    static func saved(forModel name: String?) -> String? {
        saved(forModel: name, in: read())
    }

    static func saved(forModel name: String?, in settings: [String: Any]) -> String? {
        guard let id = name.map(modelID),
              let perModel = (settings["modelSettings"] as? [String: Any])?[id] as? [String: Any] else { return nil }
        return perModel["effortLevel"] as? String
    }

    /// "claude-opus-5-5" from "Opus 5.5".
    static func modelID(_ name: String) -> String {
        "claude-" + name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: ".", with: "-")
    }

    /// Claude Code's settings, read again only when the file changes.
    private static func read() -> [String: Any] {
        let home = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let file = home.appendingPathComponent("settings.json")
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.date == date { return cached.settings }
        let settings = (try? Data(contentsOf: file))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        cached = (date, settings)
        return settings
    }
}
