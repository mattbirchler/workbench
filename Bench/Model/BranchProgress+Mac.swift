import BenchKit
import Foundation

extension BranchProgress {
    /// From what the Mac knows, which names every place a deploy goes.
    init(snapshot: ChangesSnapshot, pullRequest: PullRequestInfo?, isWaitingToMerge: Bool = false,
         isWorking: Bool = false, deploy: DeployInfo? = nil) {
        let sent = deploy.map { info in
            var sent = CompanionSnapshots.deploy(info)
            let places = info.state == .failed && !info.failing.isEmpty ? info.failing : info.environments
            sent.place = places.isEmpty ? nil : places.joined(separator: ", ")
            return sent
        }
        self.init(snapshot: snapshot, pullRequest: pullRequest.map(CompanionSnapshots.pullRequest),
                  isWaitingToMerge: isWaitingToMerge, isWorking: isWorking, deploy: sent)
    }
}
