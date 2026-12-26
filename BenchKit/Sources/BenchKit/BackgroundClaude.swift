import Foundation

/// What `claude -p --output-format json` printed for a background call.
public struct BackgroundReply {
    public var text: String
    /// True when Claude Code reports the call failed, even with exit status 0.
    public var isError: Bool
    /// The model that answered, like "claude-haiku-5-5".
    public var model: String?
    /// Token counts, in the same shape as a transcript's `usage`.
    public var usage: [String: Any]?

    public init(text: String, isError: Bool, model: String?, usage: [String: Any]?) {
        self.text = text
        self.isError = isError
        self.model = model
        self.usage = usage
    }

    /// Nil when the output isn't Claude Code's JSON result.
    public static func parse(_ output: String) -> BackgroundReply? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
              object["type"] as? String == "result" else { return nil }
        let models = object["modelUsage"] as? [String: Any]
        return BackgroundReply(text: (object["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                               isError: object["is_error"] as? Bool ?? false,
                               model: mainModel(models),
                               usage: object["usage"] as? [String: Any])
    }

    /// The model that did most of the work: the one that cost the most,
    /// since Claude Code also asks a small model things along the way.
    static func mainModel(_ models: [String: Any]?) -> String? {
        guard let models else { return nil }
        func cost(_ key: String) -> Double { ((models[key] as? [String: Any])?["costUSD"] as? NSNumber)?.doubleValue ?? 0 }
        return models.keys.sorted().max { cost($0) < cost($1) }
    }
}

/// Which Claude account a session belongs to, going by where its transcript is.
public enum TranscriptOwner {
    /// The index of the projects folder holding `transcript`, or nil if none
    /// does. The deepest wins, in case one account's folder is inside another's.
    public static func index(of transcript: String, amongProjectFolders folders: [String]) -> Int? {
        let path = URL(fileURLWithPath: transcript).standardizedFileURL.path
        var best: (index: Int, length: Int)?
        for (index, folder) in folders.enumerated() {
            let root = URL(fileURLWithPath: folder).standardizedFileURL.path + "/"
            if path.hasPrefix(root), root.count > (best?.length ?? 0) { best = (index, root.count) }
        }
        return best?.index
    }
}
