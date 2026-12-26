import BenchKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures a reply points to in Markdown, read in so the chat can show
/// them. Codex (and sometimes Claude) ends a turn with a line like
/// `![Before and after](./build/compare.png)`, a path relative to the
/// folder the agent works in. Its own terminal draws the file there; this
/// reads the file and attaches it to the reply, where `MarkdownText`
/// draws it in place of the line. Attached pictures go to a phone the
/// same way pasted ones do.
///
/// Only files on this Mac are read. Web addresses stay as they are.
nonisolated enum MarkdownImages {
    /// Bigger files are left as their description.
    static let largest = 30 << 20

    /// Attaches the pictures each reply names, read from disk now. Ids
    /// carry the file's modification time, so a picture the agent redraws
    /// later under the same name isn't mistaken for the one cached.
    static func attach(_ messages: inout [TranscriptMessage], transcript path: String) {
        guard messages.contains(where: { $0.role == .assistant && $0.text.contains("![") }) else { return }
        let base = workingDirectory(of: path)
        for index in messages.indices where messages[index].role == .assistant && messages[index].text.contains("![") {
            let message = messages[index]
            var seen = Set(message.images.compactMap(\.source))
            var number = 0
            for source in sources(in: message.text) where seen.insert(source).inserted {
                defer { number += 1 }
                guard let file = file(for: source, base: base), let image = read(file, source: source, id: "\(message.id)/md\(number)") else { continue }
                messages[index].images.append(image)
            }
        }
    }

    /// The sources of the pictures on lines of their own, in order.
    static func sources(in text: String) -> [String] {
        text.split(separator: "\n").flatMap { line in
            MarkdownText.images(onLine: line.trimmingCharacters(in: .whitespaces))?.map(\.source) ?? []
        }
    }

    /// The file a source names: an absolute path, a home path, a file URL,
    /// or a path relative to `base`. Nil for web addresses and the like.
    static func file(for source: String, base: String?) -> URL? {
        if source.hasPrefix("file:") {
            guard let url = URL(string: source), url.isFileURL else { return nil }
            return url.standardizedFileURL
        }
        guard !source.contains("://"), !source.hasPrefix("data:") else { return nil }
        // Spaces may be written as %20; try the path as written first.
        var candidates = [source]
        if let decoded = source.removingPercentEncoding, decoded != source { candidates.append(decoded) }
        for candidate in candidates {
            let expanded = (candidate as NSString).expandingTildeInPath
            let url: URL
            if expanded.hasPrefix("/") {
                url = URL(fileURLWithPath: expanded)
            } else if let base {
                url = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(expanded)
            } else {
                continue
            }
            let standard = url.standardizedFileURL
            if FileManager.default.fileExists(atPath: standard.path) { return standard }
        }
        return nil
    }

    /// The picture in `file`, when it's one ImageIO can draw and isn't huge.
    static func read(_ file: URL, source: String, id: String) -> TranscriptImage? {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= largest,
              values.contentType?.conforms(to: .image) == true,
              let data = try? Data(contentsOf: file),
              let picture = CGImageSourceCreateWithData(data as CFData, nil),
              let kind = CGImageSourceGetType(picture), CGImageSourceGetCount(picture) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(picture, 0, nil) as? [CFString: Any]
        let mediaType = UTType(kind as String)?.preferredMIMEType ?? values.contentType?.preferredMIMEType ?? "image/png"
        let stamp = Int(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return TranscriptImage(id: "\(id)@\(stamp)", mediaType: mediaType, data: data,
                               width: properties?[kCGImagePropertyPixelWidth] as? Int,
                               height: properties?[kCGImagePropertyPixelHeight] as? Int,
                               source: source)
    }

    // MARK: Where the agent works

    private static let lock = NSLock()
    nonisolated(unsafe) private static var folders: [String: String] = [:]

    /// The folder the session started in, which relative paths are from.
    /// Claude Code writes `cwd` on each entry, Codex in the session's
    /// first line; either way the first one near the top of the file.
    static func workingDirectory(of transcript: String) -> String? {
        lock.lock()
        if let known = folders[transcript] { lock.unlock(); return known }
        lock.unlock()
        guard let handle = FileHandle(forReadingAtPath: transcript) else { return nil }
        defer { try? handle.close() }
        // Codex's first line carries its whole system prompt, so read well past it.
        guard let head = try? handle.read(upToCount: 2 << 20),
              let folder = firstWorkingDirectory(in: String(decoding: head, as: UTF8.self)) else { return nil }
        lock.lock()
        folders[transcript] = folder
        lock.unlock()
        return folder
    }

    /// The first `"cwd":"…"` value in some JSON lines, unescaped.
    static func firstWorkingDirectory(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = cwdPattern.firstMatch(in: text, range: range), let quoted = Range(match.range(at: 1), in: text),
              let value = try? JSONSerialization.jsonObject(with: Data(text[quoted].utf8), options: .fragmentsAllowed) as? String,
              value.hasPrefix("/") else { return nil }
        return value
    }

    // NSRegularExpression is safe to share between threads.
    nonisolated(unsafe) private static let cwdPattern = try! NSRegularExpression(pattern: #""cwd"\s*:\s*("(?:[^"\\]|\\.)*")"#)
}
