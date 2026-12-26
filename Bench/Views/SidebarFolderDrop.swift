import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Folders dragged in from the Finder become projects wherever they land
/// in the sidebar. The rows and group headers have drop targets of their
/// own for reordering, and those sit over most of the list: on its own,
/// one of them would take a folder dropped on a project row and do
/// nothing with it, so only the empty space under the list ever worked.
enum FolderDrop {
    /// What a sidebar drop target listens for: a dragged row (its id as
    /// text) or a folder from the Finder.
    static let types: [UTType] = [.text, .fileURL]

    /// A dragged row carries only its id as text, so anything with a file
    /// in it came from outside. That holds even when a row drag that ended
    /// outside the sidebar has left `dragging` set.
    static func carriesFiles(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    /// Reads the dropped files and adds the folders among them.
    @MainActor
    static func add(_ info: DropInfo, to store: AppStore) {
        let providers = info.itemProviders(for: [.fileURL])
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [(Int, URL)] = []
        for (index, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL {
                    lock.lock()
                    urls.append((index, url))
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            add(urls.sorted { $0.0 < $1.0 }.map(\.1), to: store)
        }
    }

    /// Adds the folders and selects the last; says so when none of what
    /// was dropped is a folder, rather than doing nothing.
    @MainActor
    static func add(_ urls: [URL], to store: AppStore) {
        guard !urls.isEmpty else { return }
        if !store.addProjects(urls, source: .drop) {
            Toasts.shared.show(urls.count == 1 ? "Only a folder can be a project" : "Only folders can be projects",
                               symbol: "folder.badge.questionmark",
                               tone: .warning,
                               dedupeKey: "folder-drop")
        }
    }
}

/// Which sidebar drop target a folder is over, so the sidebar can say it
/// will take the folder wherever the pointer is.
@MainActor
@Observable
final class FolderDropHover {
    static let shared = FolderDropHover()
    private(set) var target: UUID?

    func entered(_ id: UUID) { target = id }

    /// Only the target that's showing can clear it: moving from one row
    /// to the next can enter the new row before leaving the old one.
    func exited(_ id: UUID) {
        if target == id { target = nil }
    }
}

extension View {
    /// A sidebar drop target: `delegate` reorders dragged rows, and a
    /// folder from the Finder is added as a project.
    func sidebarDrop(_ delegate: some DropDelegate) -> some View {
        modifier(SidebarDrop(delegate: delegate))
    }
}

private struct SidebarDrop<Reorder: DropDelegate>: ViewModifier {
    @Environment(AppStore.self) private var store
    @State private var id = UUID()
    let delegate: Reorder

    func body(content: Content) -> some View {
        content.onDrop(of: FolderDrop.types, delegate: FolderOrReorder(id: id, reorder: delegate, store: store))
    }
}

/// Hands a dragged row to the reorder delegate, and adds a folder.
private struct FolderOrReorder<Reorder: DropDelegate>: DropDelegate {
    let id: UUID
    let reorder: Reorder
    let store: AppStore

    func validateDrop(info: DropInfo) -> Bool {
        FolderDrop.carriesFiles(info) || reorder.validateDrop(info: info)
    }

    func dropEntered(info: DropInfo) {
        if FolderDrop.carriesFiles(info) {
            FolderDropHover.shared.entered(id)
        } else {
            reorder.dropEntered(info: info)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        FolderDrop.carriesFiles(info) ? DropProposal(operation: .copy) : reorder.dropUpdated(info: info)
    }

    func dropExited(info: DropInfo) {
        FolderDropHover.shared.exited(id)
        if !FolderDrop.carriesFiles(info) { reorder.dropExited(info: info) }
    }

    func performDrop(info: DropInfo) -> Bool {
        FolderDropHover.shared.exited(id)
        guard FolderDrop.carriesFiles(info) else { return reorder.performDrop(info: info) }
        FolderDrop.add(info, to: store)
        return true
    }
}
