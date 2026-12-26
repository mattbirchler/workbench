import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Feeds the system player a file that's on the Mac, a part at a time as
/// it asks, so a long video starts right away and can be skipped through
/// without all of it being sent.
///
/// The player keeps only a weak hold on it, so whoever shows the player
/// has to hold on to this too.
@MainActor
public final class RemoteFileLoader: NSObject {
    public typealias Fetch = @MainActor (_ offset: Int, _ length: Int) async throws -> FilePart

    private let fetch: Fetch
    private let path: String
    private let version: String
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    /// `version` is the copy of the file to play. Once there's a newer
    /// one, what's asked for fails rather than mixing the two.
    public init(path: String, version: String, fetch: @escaping Fetch) {
        self.path = path
        self.version = version
        self.fetch = fetch
    }

    /// What to make a player from. The address isn't a real one, which is
    /// what has the player ask here.
    public func asset() -> AVURLAsset {
        var address = URLComponents()
        address.scheme = "bench-file"
        address.host = "mac"
        address.path = "/" + (path as NSString).lastPathComponent
        let asset = AVURLAsset(url: address.url ?? URL(string: "bench-file://mac/file")!)
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    public func cancel() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
    }

    /// A part, waiting out a dropped connection: the phone loses it every
    /// time it's put away, and the video should carry on after.
    private func part(_ offset: Int, _ length: Int) async throws -> FilePart {
        while true {
            try Task.checkCancellation()
            do {
                let part = try await fetch(offset, length)
                guard part.version == version else { throw FilePartError.changed }
                return part
            } catch FilePartError.disconnected {
                try await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    private func answer(_ request: AVAssetResourceLoadingRequest) async {
        do {
            if let about = request.contentInformationRequest {
                let file = try await part(0, 0)
                about.contentType = UTType(filenameExtension: (path as NSString).pathExtension)?.identifier
                about.contentLength = Int64(file.total)
                about.isByteRangeAccessSupported = true
            }
            if let wanted = request.dataRequest {
                var offset = Int(wanted.currentOffset)
                var end = wanted.requestsAllDataToEndOfResource ? Int.max : Int(wanted.requestedOffset) + wanted.requestedLength
                while offset < end {
                    let next = try await part(offset, min(FilePart.limit, end - offset))
                    try Task.checkCancellation()
                    end = min(end, next.total)
                    if next.data.isEmpty { break }
                    wanted.respond(with: next.data)
                    offset += next.data.count
                }
            }
            if !request.isCancelled { request.finishLoading() }
        } catch {
            if !request.isCancelled { request.finishLoading(with: error) }
        }
        tasks[ObjectIdentifier(request)] = nil
    }
}

extension RemoteFileLoader: AVAssetResourceLoaderDelegate {
    public nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                                           shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        // Called on the queue given to setDelegate: the main one.
        MainActor.assumeIsolated {
            tasks[ObjectIdentifier(loadingRequest)] = Task { await answer(loadingRequest) }
        }
        return true
    }

    public nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        MainActor.assumeIsolated {
            tasks.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
        }
    }
}
