import Foundation
import Testing
@testable import BenchKit

@MainActor
struct ProjectsUpdateTests {
    private func project(_ name: String, sessions: Int = 0) -> CompanionProject {
        CompanionProject(id: UUID(), name: name, repoName: name, path: "/tmp/\(name)", activity: .idle,
                         sessions: (0..<sessions).map { CompanionSession(id: UUID(), title: "\($0)", activity: .idle) }, isGit: true)
    }

    @Test func onlyWhatChangedIsSent() throws {
        let old = ProjectsSnapshot(projects: [project("a", sessions: 2), project("b"), project("c")], inactiveAfter: 60)
        var new = old
        new.projects[0].sessions[1].activity = .working
        let update = try #require(ProjectsUpdate(from: old, to: new))
        #expect(update.projects == [new.projects[0]])
        #expect(update.order == nil)
        #expect(update.rest == nil)
        #expect(update.applied(to: old) == new)
    }

    /// Any change at all comes out the same on the other end, after the
    /// trip through JSON, one after another as they'd arrive.
    @Test func aRunOfRandomChangesArrivesIntact() throws {
        var generator = SystemRandomNumberGenerator()
        var mac = ProjectsSnapshot(projects: (0..<8).map { project("p\($0)", sessions: $0 % 3) })
        var phone = mac
        for step in 0..<300 {
            switch Int.random(in: 0..<7, using: &generator) {
            case 0: mac.projects.insert(project("new\(step)", sessions: 1), at: Int.random(in: 0...mac.projects.count))
            case 1 where !mac.projects.isEmpty: mac.projects.remove(at: Int.random(in: 0..<mac.projects.count))
            case 2: mac.projects.shuffle()
            case 3: mac.selectedProjectID = mac.projects.randomElement()?.id
            case 4: mac.groups = Bool.random() ? nil : [CompanionGroup(id: UUID(), name: "g", projectIDs: mac.projects.prefix(2).map(\.id))]
            default:
                guard let index = mac.projects.indices.randomElement() else { break }
                mac.projects[index].name = "renamed\(step)"
                if Bool.random() { mac.projects[index].sessions = [] }
            }
            let update = try #require(ProjectsUpdate(from: phone, to: mac))
            let arrived = try CompanionCoding.decoder.decode(ProjectsUpdate.self, from: CompanionCoding.encoder.encode(update))
            phone = try #require(arrived.applied(to: phone))
            #expect(phone == mac)
        }
    }

    @Test func aChangeToSomeOtherListIsRefused() throws {
        let old = ProjectsSnapshot(projects: [project("a"), project("b")])
        var new = old
        new.projects.swapAt(0, 1)
        let moved = try #require(ProjectsUpdate(from: old, to: new))
        #expect(moved.applied(to: ProjectsSnapshot(projects: [project("else")])) == nil)
        new = old
        new.projects[0].name = "z"
        #expect(try #require(ProjectsUpdate(from: old, to: new)).applied(to: ProjectsSnapshot(projects: [])) == nil)
        // Two with one id can't be told apart: the whole list goes instead.
        #expect(ProjectsUpdate(from: old, to: ProjectsSnapshot(projects: [old.projects[0], old.projects[0]])) == nil)
    }

    @Test func theClientShowsTheNewList() throws {
        let client = CompanionClient(deviceName: "Test")
        let old = ProjectsSnapshot(projects: [project("a"), project("b")])
        var new = old
        new.projects[1].name = "renamed"
        var news: [[String]] = []
        client.willUpdateProjects = { news.append($1.projects.map(\.name)) }
        client.apply(.projects(old))
        client.apply(.projectChanges(try #require(ProjectsUpdate(from: old, to: new))))
        #expect(client.snapshot == new)
        #expect(news == [["a", "renamed"]])
    }
}
