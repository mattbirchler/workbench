import BenchKit
import Foundation
import Testing
@testable import Bench

/// What's written into a worktree for an agent that starts from a Linear
/// ticket.
struct LinearAgentTests {
    private func worktree() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LinearAgentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private let issue = LinearIssue(identifier: "ENG-412", title: "Sidebar flickers on wake",
                                    url: URL(string: "https://linear.app/acme/issue/ENG-412/sidebar-flickers")!,
                                    branchName: "matt/eng-412-sidebar-flickers")

    @Test func savesTheTicketAndItsPicturesOutOfGitsSight() throws {
        let worktree = try worktree()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let address = URL(string: "https://uploads.linear.app/a/flicker.png")!
        let ticket = LinearTicket(issue: issue, description: "Look: ![shot](\(address.absoluteString))",
                                  comments: [.init(author: "Sarah", body: "Me too.")])
        let prepared = LinearAgent.Prepared(ticket: ticket, pictures: [(LinearTask.Image(url: address, name: "image-1.png"), Data([1, 2, 3]))])
        try LinearAgent.save(prepared, in: worktree)

        let folder = worktree.appendingPathComponent(".workbench-linear")
        #expect(try String(contentsOf: folder.appendingPathComponent(".gitignore"), encoding: .utf8) == "*\n")
        #expect(try Data(contentsOf: folder.appendingPathComponent("image-1.png")) == Data([1, 2, 3]))
        let doc = try String(contentsOf: folder.appendingPathComponent("ENG-412.md"), encoding: .utf8)
        #expect(doc.contains("Look: ![shot](image-1.png)"))
        #expect(doc.contains("### Sarah"))
        #expect(doc.contains("- Pictures saved beside this file: image-1.png"))
    }

    @Test func aTicketWithNoPicturesStillGetsItsFile() throws {
        let worktree = try worktree()
        defer { try? FileManager.default.removeItem(at: worktree) }
        try LinearAgent.save(LinearAgent.Prepared(ticket: LinearTicket(issue: issue, description: "Plain."), pictures: []), in: worktree)
        let names = try FileManager.default.contentsOfDirectory(atPath: worktree.appendingPathComponent(".workbench-linear").path).sorted()
        #expect(names == [".gitignore", "ENG-412.md"])
    }
}

/// The ticket an agent was started from, kept with its project.
struct LinearLinkTests {
    @Test func aProjectRemembersItsTicket() throws {
        var project = Project(path: "/tmp/acme/eng-412")
        project.linear = LinearLink(identifier: "ENG-412", url: URL(string: "https://linear.app/acme/issue/ENG-412/x")!)
        let saved = try JSONEncoder().encode(project)
        #expect(try JSONDecoder().decode(Project.self, from: saved).linear?.identifier == "ENG-412")
    }

    @Test func projectsSavedBeforeLinearStillLoad() throws {
        let old = Data(#"{"id":"11111111-1111-4111-8111-111111111111","path":"/tmp/acme","tabs":[]}"#.utf8)
        #expect(try JSONDecoder().decode(Project.self, from: old).linear == nil)
    }
}

/// What Pick Up Tickets remembers and notices on this Mac.
@MainActor
struct TicketPickupTests {
    private let issue = LinearIssue(identifier: "ENG-412", title: "T", url: URL(string: "https://linear.app/acme/issue/ENG-412/t")!,
                                    branchName: "matt/eng-412-t", teamKey: "ENG", teamName: "Engineering", project: "Mac app")

    @Test func remembersWhereTicketsWent() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TicketPickupTests-\(UUID().uuidString)/linear-projects.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(TicketPickup.mappings(file: file).isEmpty)
        let mac = UUID(), phone = UUID()
        TicketPickup.remember(issue, projectID: mac, file: file)
        var other = issue
        other.project = nil
        TicketPickup.remember(other, projectID: phone, file: file)
        let saved = TicketPickup.mappings(file: file)
        #expect(saved == ["project:ENG/Mac app": mac, "team:ENG": phone])
        #expect(LinearPickup.remembered(for: issue, in: saved, projects: [mac, phone]) == mac)
    }
}
