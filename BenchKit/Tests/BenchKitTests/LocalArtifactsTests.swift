import Foundation
import Testing
@testable import BenchKit

/// Pages agents make with `bench artifact new`.
struct LocalArtifactsTests {
    @Test func titlesBecomeShortFileNames() {
        #expect(LocalArtifacts.slug("Settings screen redesign") == "settings-screen-redesign")
        #expect(LocalArtifacts.slug("  How sync works: v2!  ") == "how-sync-works-v2")
        #expect(LocalArtifacts.slug("Café réglages") == "cafe-reglages")
        #expect(LocalArtifacts.slug("🎨 ✨") == "artifact")
        #expect(LocalArtifacts.slug(String(repeating: "word ", count: 40)).count <= 60)
        #expect(!LocalArtifacts.slug(String(repeating: "word ", count: 40)).hasSuffix("-"))
    }

    @Test func aTakenNameGetsANumber() {
        let folder = URL(fileURLWithPath: "/p/.bench/artifacts")
        let taken: Set<String> = ["/p/.bench/artifacts/plan.html", "/p/.bench/artifacts/plan-2.html"]
        #expect(LocalArtifacts.unusedFile(for: "Plan", in: folder) { taken.contains($0.path) }.lastPathComponent == "plan-3.html")
        #expect(LocalArtifacts.unusedFile(for: "Report", in: folder) { taken.contains($0.path) }.lastPathComponent == "report.html")
    }

    @Test func aPageCarriesWhoMadeIt() {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let info = LocalArtifacts.Info(title: "Sync <explained> & more", agent: "codex", session: "abc-123", created: created)
        let page = LocalArtifacts.template(info)
        let read = LocalArtifacts.Info(html: page, fallbackTitle: "x")
        #expect(read == info)
    }

    @Test func aPageWithoutTheTagStillHasATitle() {
        let read = LocalArtifacts.Info(html: "<html><head><title>  Hand made </title></head>", fallbackTitle: "hand-made")
        #expect(read.title == "Hand made")
        #expect(read.agent == nil)
        #expect(LocalArtifacts.Info(html: "<p>no head</p>", fallbackTitle: "bare").title == "bare")
    }

    @Test func theTemplateIsOneFileWithBothLooks() {
        let page = LocalArtifacts.template(LocalArtifacts.Info(title: "T"))
        #expect(page.hasPrefix("<!doctype html>"))
        #expect(page.contains("prefers-color-scheme: dark"))
        #expect(page.contains("name=\"viewport\""))
        #expect(!page.contains("<link"))
        #expect(!page.contains("<script src"))
    }

    @Test func aNewPageIsAPlaceholderWithTheBuildingBlocksReady() {
        let page = LocalArtifacts.template(LocalArtifacts.Info(title: "Settings mockup"))
        let body = page.components(separatedBy: "<body>").last ?? ""
        #expect(body.contains(#"role="status""#))
        #expect(body.contains("<h1>Settings mockup</h1>"))
        #expect(body.contains("Creating artifact…"))
        #expect(page.contains("prefers-reduced-motion: no-preference"))
        #expect(!body.contains("Sample"))
        #expect(!body.contains("42"))
        // What the agent builds with is still in the head.
        for name in [".card", ".grid", ".table-wrap", ".callout", ".device", "--accent"] {
            #expect(page.contains(name), "\(name)")
        }
    }

    @Test func gitIgnoresTheFolderOnce() {
        let added = LocalArtifacts.excluding("# git ls-files --others\n*.swp\n")
        #expect(added == "# git ls-files --others\n*.swp\n# Pages agents make in Workbench\n/.bench/artifacts/\n")
        #expect(LocalArtifacts.excluding(added!) == nil)
        #expect(LocalArtifacts.excluding("*.swp") == "*.swp\n# Pages agents make in Workbench\n/.bench/artifacts/\n")
        #expect(LocalArtifacts.excluding(".bench/\n") == nil)
    }

    @Test func worktreesShareTheRepoExcludeFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo")
        let worktreeGit = repo.appendingPathComponent(".git/worktrees/feature")
        try FileManager.default.createDirectory(at: worktreeGit, withIntermediateDirectories: true)
        try "../..\n".write(to: worktreeGit.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        let worktree = root.appendingPathComponent("feature")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: \(worktreeGit.path)\n".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)

        let expected = repo.appendingPathComponent(".git/info/exclude").standardizedFileURL
        #expect(LocalArtifacts.excludeFile(forProject: repo) == expected)
        #expect(LocalArtifacts.excludeFile(forProject: worktree) == expected)
        #expect(LocalArtifacts.excludeFile(forProject: root) == nil)

        LocalArtifacts.ignoreInGit(project: worktree)
        LocalArtifacts.ignoreInGit(project: repo)
        let text = try String(contentsOf: expected, encoding: .utf8)
        #expect(text.components(separatedBy: LocalArtifacts.excludeLine).count == 2)
    }

    @Test func aProjectsPagesAreListedNewestFirst() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: project) }
        #expect(LocalArtifacts.links(inProject: project).isEmpty)
        let folder = project.appendingPathComponent(LocalArtifacts.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let older = folder.appendingPathComponent("sync-explainer.html")
        try LocalArtifacts.template(.init(title: "How sync works", agent: "codex", session: "s1")).write(to: older, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: older.path)
        let newer = folder.appendingPathComponent("hand-made.html")
        try "<p>no head</p>".write(to: newer, atomically: true, encoding: .utf8)
        try "not a page".write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let links = LocalArtifacts.links(inProject: project) { $0 == "codex" ? "Codex" : nil }
        #expect(links.map(\.title) == ["Hand made", "How sync works"])
        #expect(links.filter(\.isLocal).count == 2)
        #expect(links[1].agentName == "Codex")
        #expect(links[1].sessionID == "s1")
        #expect(links[0].agentName == nil)
    }

    @Test func onlyAProjectsOwnPagesCanBeAskedFor() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("project")
        let folder = project.appendingPathComponent(LocalArtifacts.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "<p>hi</p>".write(to: folder.appendingPathComponent("plan.html"), atomically: true, encoding: .utf8)
        try "private".write(to: root.appendingPathComponent("secret.html"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.html"),
                                                   withDestinationURL: root.appendingPathComponent("secret.html"))

        let listed = try #require(LocalArtifacts.links(inProject: project).first { $0.url.hasSuffix("plan.html") })
        let url = try #require(URL(string: listed.url))
        #expect(LocalArtifacts.page(at: url, inProject: project)?.absoluteString == listed.url)
        for path in ["link.html", "../../../secret.html", "../../index.html", "notes.txt"] {
            #expect(LocalArtifacts.page(at: URL(fileURLWithPath: folder.path + "/" + path), inProject: project) == nil)
        }
        #expect(LocalArtifacts.page(at: URL(string: "https://example.com/plan.html")!, inProject: project) == nil)
        #expect(LocalArtifacts.page(at: url, inProject: root) == nil)
    }

    @Test func onlyAPageMadeJustNowIsNew() {
        func tab(_ created: Date?) -> CompanionArtifactTab {
            CompanionArtifactTab(id: UUID(), url: "file:///a.html", title: "A", revision: "1", created: created)
        }
        #expect(tab(.now.addingTimeInterval(-5)).isNew())
        #expect(!tab(.now.addingTimeInterval(-600)).isNew())
        #expect(!tab(nil).isNew())
    }

    @Test func oldLinksWithoutAnAgentStillDecode() throws {
        let json = #"{"url":"https://claude.ai/artifact/abc","title":"T","updated":0}"#
        let link = try JSONDecoder().decode(ArtifactLink.self, from: Data(json.utf8))
        #expect(link.agentName == nil)
        #expect(!link.isLocal)
    }
}
