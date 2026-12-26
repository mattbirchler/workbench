import BenchKit
import Foundation
import Testing
@testable import Bench

/// The artifact tabs and pages a paired phone gets.
@MainActor
struct ArtifactTabsTests {
    @Test func anOpenArtifactIsSharedAndChangesWithItsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pages = folder.appendingPathComponent(LocalArtifacts.folder)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let file = pages.appendingPathComponent("plan.html")
        try LocalArtifacts.template(.init(title: "The plan", agent: "codex", created: .now)).write(to: file, atomically: true, encoding: .utf8)
        let other = folder.appendingPathComponent("index.html")
        try "<p>site</p>".write(to: other, atomically: true, encoding: .utf8)

        var project = Project(path: folder.path)
        let tabs = ArtifactTabs()
        project.tabs = [TabRecord(previewURL: URL(string: "http://localhost:5173")!), TabRecord(previewURL: other)]
        #expect(tabs.open(in: project) == nil)

        project.tabs.append(TabRecord(previewURL: file))
        let first = try #require(tabs.open(in: project)?.first)
        #expect(tabs.open(in: project)?.count == 1)
        #expect(first.id == project.tabs[2].id)
        #expect(first.title == "The plan")
        #expect(first.isNew())
        #expect(first.url == LocalArtifacts.links(inProject: folder).first?.url)
        #expect(ArtifactTabs.read(first.url, inProject: folder).revision == first.revision)

        try "<title>Done</title><p>written</p>".write(to: file, atomically: true, encoding: .utf8)
        let second = try #require(tabs.open(in: project)?.first)
        #expect(second.title == "Done")
        #expect(second.revision != first.revision)
        #expect(ArtifactTabs.read(second.url, inProject: folder).html?.contains("written") == true)

        let refused = ArtifactTabs.read(other.absoluteString, inProject: folder)
        #expect(refused.html == nil)
        #expect(refused.problem != nil)
    }
}
