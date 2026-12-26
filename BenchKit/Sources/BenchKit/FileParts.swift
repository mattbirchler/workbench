import Foundation

/// Files shown as what they are rather than as text or a picture. They can
/// be any size, so they're read a part at a time, not into memory.
public enum MediaKind: Equatable, Sendable {
    case video, audio, pdf

    private static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "qt", "webm", "mkv", "avi", "3gp", "mpg", "mpeg"]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "caf", "flac", "ogg", "oga", "opus"]

    /// By extension alone. `.ts` stays out: here it's TypeScript.
    public init?(path: String) {
        let ext = (path as NSString).pathExtension.lowercased()
        if Self.videoExtensions.contains(ext) {
            self = .video
        } else if Self.audioExtensions.contains(ext) {
            self = .audio
        } else if ext == "pdf" {
            self = .pdf
        } else {
            return nil
        }
    }
}

/// Some of a file's bytes, and which copy of the file they came from.
public struct FilePart: Codable, Sendable, Equatable {
    /// The whole file's size.
    public var total: Int
    /// Changes whenever the file does, so parts of two copies never mix.
    public var version: String
    public var data: Data

    /// The most one part holds. Small enough that the messages around it
    /// aren't held up for long.
    public static let limit = 512 << 10
    /// The biggest video, sound, PDF or picture sent through the relay,
    /// whose traffic costs something. A bigger picture goes as a smaller
    /// copy, and anything else isn't sent.
    public static let relayLimit = 1_000_000

    public init(total: Int, version: String, data: Data) {
        self.total = total
        self.version = version
        self.data = data
    }

    /// Reads from disk. Nil when there's no file there. An offset past the
    /// end gives no bytes, and so does a length of 0, which is a way to ask
    /// about the file alone.
    public static func read(_ url: URL, offset: Int, length: Int) throws -> FilePart? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType != .typeDirectory else { return nil }
        let total = attributes[.size] as? Int ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        var data = Data()
        if offset >= 0, offset < total, length > 0 {
            let count = min(length, limit, total - offset)
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            try file.seek(toOffset: UInt64(offset))
            data = try file.read(upToCount: count) ?? Data()
        }
        return FilePart(total: total, version: "\(modified)-\(total)", data: data)
    }
}

/// Why a part of a file didn't come.
public enum FilePartError: Error, Equatable {
    /// Not connected, or the connection dropped first. Worth another try.
    case disconnected
    /// The Mac said no, and why.
    case refused(String)
    /// A newer copy of the file took its place.
    case changed
}
