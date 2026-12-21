import Foundation
import Testing
@testable import Bench

/// A project added with a Claude account keeps it; the main account, or
/// none, leaves it following the default.
@MainActor
struct AddProjectAccountTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-account-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func keepsTheChosenAccount() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let account = UUID()
        guard case .added(let project) = store.addProject(path: try folder().path, claudeAccountID: account, source: .folderPicker) else {
            throw CancellationError()
        }
        #expect(project.claudeAccountID == account)
        #expect(store.project(project.id)?.tabs.first?.claudeAccountID == nil)
    }

    @Test func mainAccountIsLeftUnset() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let main) = store.addProject(path: try folder().path, claudeAccountID: ClaudeProfile.mainID, source: .folderPicker),
              case .added(let none) = store.addProject(path: try folder().path, source: .drop) else {
            throw CancellationError()
        }
        #expect(main.claudeAccountID == nil)
        #expect(none.claudeAccountID == nil)
    }

    @Test func oneAlreadyHereKeepsItsAccount() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        let path = try folder().path
        store.addProject(path: path, source: .folderPicker)
        store.addProjects([URL(fileURLWithPath: path)], claudeAccountID: UUID(), source: .folderPicker)
        #expect(store.projects.first?.claudeAccountID == nil)
    }
}
