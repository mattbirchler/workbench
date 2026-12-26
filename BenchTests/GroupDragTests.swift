import Foundation
import Testing
@testable import Bench

/// Dragging a row over another in a custom group puts it in that row's
/// place, whichever way it's going.
@MainActor
struct GroupDragTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-groups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A store with three projects in one group and a fourth in another.
    private func staged() throws -> (store: AppStore, entries: [ActiveEntry], other: ActiveEntry, group: UUID) {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        var entries: [ActiveEntry] = []
        for _ in 0..<4 {
            guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
                throw CocoaError(.fileNoSuchFile)
            }
            entries.append(store.entry(for: project.id))
        }
        let group = store.createGroup(named: "First")
        for entry in entries.prefix(3) { store.move(entry, toGroup: group) }
        store.createGroup(named: "Second", with: entries[3])
        return (store, Array(entries.prefix(3)), entries[3], group)
    }

    private func order(_ store: AppStore, _ group: UUID) -> [String] {
        store.groups.first { $0.id == group }?.entries.map(\.id) ?? []
    }

    @Test func aRowDraggedDownTakesTheNextRowsPlace() throws {
        let (store, entries, _, group) = try staged()
        store.moveGrouped(entries[0].id, over: entries[1].id)
        #expect(order(store, group) == [entries[1].id, entries[0].id, entries[2].id])
        // And on to the last place, which it couldn't reach before.
        store.moveGrouped(entries[0].id, over: entries[2].id)
        #expect(order(store, group) == [entries[1].id, entries[2].id, entries[0].id])
    }

    @Test func aRowDraggedUpTakesThePreviousRowsPlace() throws {
        let (store, entries, _, group) = try staged()
        store.moveGrouped(entries[2].id, over: entries[1].id)
        #expect(order(store, group) == [entries[0].id, entries[2].id, entries[1].id])
        store.moveGrouped(entries[2].id, over: entries[0].id)
        #expect(order(store, group) == [entries[2].id, entries[0].id, entries[1].id])
    }

    @Test func aRowDraggedIntoAnotherGroupGoesAheadOfTheRowItIsOver() throws {
        let (store, entries, other, group) = try staged()
        store.moveGrouped(other.id, over: entries[1].id)
        #expect(order(store, group) == [entries[0].id, other.id, entries[1].id, entries[2].id])
        #expect(store.groupID(of: other.id) == group)
    }
}
