import BenchKit
import Foundation

/// The pages agents made here with `bench artifact new`, for the phone:
/// which are open in a project's tabs, and what's in them.
final class ArtifactTabs {
    /// The biggest page sent. The connection takes 32 MB messages, and a
    /// page grows a little on the way.
    nonisolated static let largest = 16 << 20

    /// What a page's head said, kept until the file changes, since the
    /// snapshot this goes in is built every second.
    private struct Known {
        var page: URL
        var stamp: FileStamp
        var info: LocalArtifacts.Info
        var sessionID: UUID?
    }
    private var known: [UUID: Known] = [:]

    /// The project's tabs that show one of its artifacts, in tab order, or
    /// nil when none do.
    func open(in project: Project) -> [CompanionArtifactTab]? {
        let found = project.tabs.compactMap { tab -> CompanionArtifactTab? in
            guard tab.kind == .preview,
                  let file = LocalPageEdits.file(for: tab.pageURL ?? tab.previewURL),
                  let page = LocalArtifacts.page(at: file, inProject: project.url) else { return nil }
            // Gone for a moment while an editor swaps in a new copy: the
            // tab is still there, so it keeps what it had.
            let before = known[tab.id].flatMap { $0.page == page ? $0 : nil }
            guard let stamp = FileStamp(page) ?? before?.stamp else { return nil }
            if before?.stamp != stamp {
                let head = FileHandle(forReadingAtPath: page.path).flatMap { handle in
                    defer { try? handle.close() }
                    return try? handle.read(upToCount: 16_384)
                } ?? Data()
                let info = LocalArtifacts.Info(html: String(decoding: head, as: UTF8.self),
                                               fallbackTitle: page.deletingPathExtension().lastPathComponent)
                let agent = before?.sessionID ?? info.session.flatMap { AgentSessions.openSessions()[$0] }
                known[tab.id] = Known(page: page, stamp: stamp, info: info, sessionID: agent)
            }
            guard let now = known[tab.id] else { return nil }
            return CompanionArtifactTab(id: tab.id, url: page.absoluteString, title: now.info.title,
                                        revision: Self.revision(stamp), created: now.info.created, sessionID: now.sessionID)
        }
        return found.isEmpty ? nil : found
    }

    nonisolated static func revision(_ stamp: FileStamp) -> String {
        "\(Int(stamp.modified.timeIntervalSince1970 * 1000))-\(stamp.size)"
    }

    /// One of a project's artifacts, whole. Anything else on the Mac is
    /// answered as missing.
    nonisolated static func read(_ url: String, inProject folder: URL) -> ArtifactPage {
        // The revision is from before the read: if the page changes
        // meanwhile, the next snapshot's is different and it's asked for
        // again.
        guard let page = URL(string: url).flatMap({ LocalArtifacts.page(at: $0, inProject: folder) }),
              let stamp = FileStamp(page) else {
            return ArtifactPage(url: url, revision: "", problem: "It's no longer on your Mac.")
        }
        let revision = revision(stamp)
        guard stamp.size <= largest else {
            return ArtifactPage(url: url, revision: revision, problem: "It's too big to send here. Open it on your Mac.")
        }
        guard let data = try? Data(contentsOf: page) else {
            return ArtifactPage(url: url, revision: revision, problem: "Workbench couldn't read it on your Mac.")
        }
        return ArtifactPage(url: url, revision: revision, html: String(decoding: data, as: UTF8.self))
    }
}
