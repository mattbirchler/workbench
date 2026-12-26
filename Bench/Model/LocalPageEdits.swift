import Foundation

/// When a file on disk was last changed, as far as a quick look can tell:
/// its modification date and size. A write that keeps both the same is
/// rare enough not to matter for a page someone is watching.
nonisolated struct FileStamp: Equatable, Sendable {
    var modified: Date
    var size: Int

    init(modified: Date, size: Int) {
        self.modified = modified
        self.size = size
    }

    /// nil while the file isn't there, which is also how it looks for a
    /// moment while an editor swaps a new copy in.
    init?(_ file: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        self.modified = modified
        size = (attributes[.size] as? NSNumber)?.intValue ?? 0
    }
}

/// Decides when a browser tab showing an HTML file on this Mac should
/// reload, so a page an agent is writing updates as it goes.
///
/// It's shown each look at the file and says yes once the file has
/// changed since the page loaded and has stayed the same for one more
/// look. That second look keeps a page from reloading halfway through a
/// write, and turns a quick run of saves into one reload.
struct LocalPageEdits: Equatable {
    /// The file this is about. A tab that goes to another file starts over.
    let file: URL
    /// The file as it was when the page last started loading.
    private(set) var loaded: FileStamp?
    /// A change seen on the last look, waiting to hold still.
    private var settling: FileStamp?

    init(file: URL, loaded: FileStamp?) {
        self.file = file
        self.loaded = loaded
    }

    /// The page started loading the file as it is now.
    mutating func load(_ stamp: FileStamp?) {
        loaded = stamp
        settling = nil
    }

    /// One look at the file. True means reload now; the page is taken to
    /// have the file as it is from here on.
    mutating func look(_ stamp: FileStamp?) -> Bool {
        // Gone, maybe for a moment while it's swapped: look again later.
        guard let stamp else {
            settling = nil
            return false
        }
        guard stamp != loaded else {
            settling = nil
            return false
        }
        guard settling == stamp else {
            settling = stamp
            return false
        }
        load(stamp)
        return true
    }

    /// The file a page address points at, without any `#section` or
    /// query, when it's an HTML file on this Mac.
    static func file(for url: URL?) -> URL? {
        guard let url, WebLinks.isLocalPage(url) else { return nil }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.fragment = nil
        parts?.query = nil
        return parts?.url?.standardizedFileURL
    }
}
