import Foundation

/// Pictures that go with a new agent's first prompt. The prompt is handed
/// to the agent as it starts, before there's a message box to paste a
/// picture into, so the pictures are saved in the new worktree and the
/// prompt says where they are. Unlike the temporary files a chat message's
/// pictures use, these stay for as long as the worktree does, so an agent
/// picked up again days later can still look at them.
enum AgentPictures {
    /// The folder in the worktree the pictures are saved in. Git ignores
    /// it, through a .gitignore inside it, so they're never committed.
    static let folder = ".workbench-attachments"

    /// A picture ready to save, with the name it's saved under.
    struct File: Equatable {
        var name: String
        var data: Data
    }

    /// The pictures in a form agents can read, named in order. Data that
    /// isn't a picture is left out.
    static func files(for pictures: [Data]) -> [File] {
        var files: [File] = []
        for picture in pictures {
            guard let (data, ext) = AttachedPictures.readable(picture) else { continue }
            files.append(File(name: "picture-\(files.count + 1).\(ext)", data: data))
        }
        return files
    }

    /// The prompt with a note under it saying where the pictures are.
    static func prompt(_ prompt: String?, naming files: [File]) -> String? {
        let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !files.isEmpty else { return prompt.nilIfEmpty }
        let list = files.map { "- \(folder)/\($0.name)" }.joined(separator: "\n")
        let note = files.count == 1
            ? "A picture is attached. Look at it before you start:"
            : "\(files.count) pictures are attached. Look at them before you start:"
        return (prompt.isEmpty ? "" : prompt + "\n\n") + note + "\n" + list
    }

    /// Writes the pictures into a worktree, with the .gitignore that keeps
    /// them out of git.
    static func save(_ files: [File], in worktree: URL) throws {
        guard !files.isEmpty else { return }
        let folder = worktree.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "*\n".write(to: folder.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        for file in files {
            try file.data.write(to: folder.appendingPathComponent(file.name))
        }
    }
}
