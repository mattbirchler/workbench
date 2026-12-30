import Foundation

/// Whether something an agent is about to run starts an iOS simulator or
/// an Android emulator, so Workbench can have agents take turns.
///
/// This reads the command, not what it does: a script that boots a
/// simulator inside looks like any other script. It leans toward letting
/// things through, since holding back a command that had nothing to do
/// with simulators would be the more confusing mistake.
public enum SimulatorCommand: Equatable, Sendable {
    /// Boots one, or runs tests that will.
    case starts
    /// Works with one that's already running.
    case uses

    // MARK: Reading a tool call

    /// Reads the JSON an agent hands its before-a-tool hook.
    public static func inHookEvent(_ json: String) -> SimulatorCommand? {
        guard let event = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        if let input = event["tool_input"] as? [String: Any] {
            if let command = input["command"] as? String { return inShell(command) }
            if let words = input["command"] as? [String] { return inWords(words, whole: words.joined(separator: " "), depth: 0) }
        }
        return (event["tool_name"] as? String).flatMap(inToolName)
    }

    /// An MCP tool, by its name: "mcp__XcodeBuildMCP__boot_sim".
    static func inToolName(_ name: String) -> SimulatorCommand? {
        guard name.hasPrefix("mcp__"), let last = name.components(separatedBy: "__").last else { return nil }
        let words = Set(last.lowercased().split { $0 == "_" || $0 == "-" }.map(String.init))
        guard !words.isDisjoint(with: ["sim", "simulator", "simulators", "emulator"]) else { return nil }
        return words.isDisjoint(with: ["boot", "launch", "run", "start", "test"]) ? .uses : .starts
    }

    // MARK: Reading a shell command

    public static func inShell(_ command: String) -> SimulatorCommand? { inShell(command, depth: 0) }

    private static func inShell(_ command: String, depth: Int) -> SimulatorCommand? {
        guard depth < 4 else { return nil }
        var found: SimulatorCommand?
        for words in commands(in: command) {
            switch inWords(words, whole: command, depth: depth) {
            case .starts: return .starts
            case .uses: found = .uses
            case nil: break
            }
        }
        return found
    }

    /// Words that come before the command they run.
    private static let prefixes: Set<String> = [
        "xcrun", "env", "time", "nohup", "exec", "command", "sudo", "caffeinate", "nice", "arch", "builtin", "npx", "bunx", "pnpm", "yarn", "bundle",
        "do", "then", "else", "elif", "if", "while", "until", "!", "{", "}",
    ]
    private static let shells: Set<String> = ["sh", "bash", "zsh"]

    private static func inWords(_ words: [String], whole: String, depth: Int) -> SimulatorCommand? {
        var words = words[...]
        // Get to the program: past variables, `xcrun`, `timeout 60` and so on.
        while let word = words.first {
            let name = program(word)
            if word.firstMatch(of: #/^[A-Za-z_][A-Za-z0-9_]*=/#) != nil || prefixes.contains(name) {
                words = words.dropFirst()
                while let option = words.first, option.hasPrefix("-") {
                    words = words.dropFirst()
                    if ["-sdk", "--sdk", "-n", "-u"].contains(option) { words = words.dropFirst() }
                }
            } else if name == "timeout" || name == "gtimeout" {
                words = words.dropFirst().drop { $0.hasPrefix("-") }.dropFirst()
            } else {
                break
            }
        }
        guard let first = words.first else { return nil }
        let arguments = Array(words.dropFirst())
        switch program(first) {
        case let name where shells.contains(name):
            // bash -lc '…'
            guard let flag = arguments.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") }),
                  flag + 1 < arguments.count else { return nil }
            return inShell(arguments[flag + 1], depth: depth + 1)
        case "eval":
            return inShell(arguments.joined(separator: " "), depth: depth + 1)
        case "simctl":
            return simctl(arguments)
        case "xcodebuild":
            return xcodebuild(arguments, whole: whole)
        case "open":
            return arguments.contains { ["Simulator", "Simulator.app", "com.apple.iphonesimulator"].contains(program($0)) } ? .starts : nil
        case "emulator":
            return arguments.contains { $0 == "-avd" || ($0.hasPrefix("@") && $0.count > 1) } ? .starts : nil
        case "gradlew", "gradle":
            // connectedDebugAndroidTest, :app:connectedCheck
            return arguments.contains { !$0.hasPrefix("-") && ($0.split(separator: ":").last ?? "").hasPrefix("connected") } ? .starts : nil
        case "expo", "react-native":
            return arguments.contains { ["run:ios", "run:android", "run-ios", "run-android"].contains($0) } ? .starts : nil
        default:
            return nil
        }
    }

    private static func program(_ word: String) -> String { word.split(separator: "/").last.map(String.init) ?? word }

    private static func simctl(_ arguments: [String]) -> SimulatorCommand? {
        var rest = arguments[...]
        while let option = rest.first, option.hasPrefix("-") {
            rest = rest.dropFirst(option == "--set" ? 2 : 1)
        }
        switch rest.first {
        case "boot": return .starts
        // Waits for one to finish booting, and with -b boots it first.
        case "bootstatus": return rest.contains("-b") ? .starts : .uses
        case "install", "launch", "io", "openurl", "spawn", "terminate", "ui", "push", "privacy", "status_bar", "location",
             "addmedia", "pbcopy", "pbpaste", "keychain", "uninstall", "get_app_container": return .uses
        default: return nil
        }
    }

    /// Testing boots the simulator it's aimed at. Building doesn't, and
    /// neither does testing on the Mac or on a real device.
    private static func xcodebuild(_ arguments: [String], whole: String) -> SimulatorCommand? {
        guard arguments.contains("test") || arguments.contains("test-without-building") else { return nil }
        let destinations = arguments.indices.filter { arguments[$0] == "-destination" && $0 + 1 < arguments.count }
            .map { arguments[$0 + 1] }
        return destinations.contains { destination in
            if destination.contains("Simulator") { return true }
            if destination.contains("macOS") || destination.contains("platform=") { return false }
            // A variable: go by what the rest of the command says.
            if destination.hasPrefix("$") || destination.hasPrefix("id=$") { return !whole.contains("platform=macOS") }
            // Simulators have UUIDs. Real devices' IDs are shorter, or have no dashes.
            return destination.hasPrefix("id=") && UUID(uuidString: String(destination.dropFirst(3))) != nil
        } ? .starts : nil
    }

    // MARK: Splitting

    /// The commands in a piece of shell, each as its words with the quotes
    /// taken off. Commands inside `$(…)` are listed too. Comments and what
    /// a here-document holds are left out: writing about simulators, or
    /// searching for them, isn't running one.
    static func commands(in script: String) -> [[String]] {
        var result: [[String]] = []
        var words: [String] = []
        var word: String?
        var heredocs: [(tag: String, stripsTabs: Bool)] = []
        let text = Array(script)
        var i = 0

        func endWord() {
            if let done = word { words.append(done) }
            word = nil
        }
        func endCommand() {
            endWord()
            if !words.isEmpty { result.append(words) }
            words = []
        }
        /// From just inside `$(`, the text up to its closing parenthesis.
        func substitution(from start: Int) -> (inner: String, end: Int) {
            var level = 1
            var j = start
            var quote: Character?
            while j < text.count {
                let c = text[j]
                if c == "\\", quote != "'" { j += 2; continue }
                if let open = quote {
                    if c == open { quote = nil }
                } else if c == "'" || c == "\"" {
                    quote = c
                } else if c == "(" {
                    level += 1
                } else if c == ")" {
                    level -= 1
                    if level == 0 { break }
                }
                j += 1
            }
            let end = min(j, text.count)
            return (String(text[min(start, end)..<end]), end + 1)
        }

        while i < text.count {
            let c = text[i]
            let next = i + 1 < text.count ? text[i + 1] : nil
            switch c {
            case "\\":
                // A line that carries on, or a character taken as it is.
                if let next, next != "\n" { word = (word ?? "") + String(next) }
                i += 2
            case "'":
                word = word ?? ""
                i += 1
                while i < text.count, text[i] != "'" { word!.append(text[i]); i += 1 }
                i += 1
            case "\"":
                word = word ?? ""
                i += 1
                while i < text.count, text[i] != "\"" {
                    if text[i] == "\\", i + 1 < text.count {
                        word!.append(text[i + 1])
                        i += 2
                    } else if text[i] == "$", i + 1 < text.count, text[i + 1] == "(" {
                        let inside = substitution(from: i + 2)
                        result += commands(in: inside.inner)
                        word!.append("$()")
                        i = inside.end
                    } else {
                        word!.append(text[i])
                        i += 1
                    }
                }
                i += 1
            case "$" where next == "(":
                let inside = substitution(from: i + 2)
                result += commands(in: inside.inner)
                word = (word ?? "") + "$()"
                i = inside.end
            case "#" where word == nil:
                while i < text.count, text[i] != "\n" { i += 1 }
            case "<" where next == "<" && !(i + 2 < text.count && text[i + 2] == "<"):
                endWord()
                i += 2
                var stripsTabs = false
                if i < text.count, text[i] == "-" { stripsTabs = true; i += 1 }
                while i < text.count, text[i] == " " { i += 1 }
                var tag = ""
                while i < text.count, !text[i].isWhitespace, !";|&)<>".contains(text[i]) {
                    if !"'\"\\".contains(text[i]) { tag.append(text[i]) }
                    i += 1
                }
                if !tag.isEmpty { heredocs.append((tag, stripsTabs)) }
            case "&" where word?.last == ">" || word?.last == "<" || next == ">":
                // 2>&1 and &>file aren't the end of a command.
                word = (word ?? "") + "&"
                i += 1
            case ";", "|", "&", "(", ")", "`":
                endCommand()
                i += 1
            case "\n":
                endCommand()
                i += 1
                for heredoc in heredocs {
                    while i < text.count {
                        let start = i
                        while i < text.count, text[i] != "\n" { i += 1 }
                        let line = text[start..<i]
                        i += 1
                        if String(heredoc.stripsTabs ? line.drop { $0 == "\t" } : line) == heredoc.tag { break }
                    }
                }
                heredocs = []
            case _ where c.isWhitespace:
                endWord()
                i += 1
            default:
                word = (word ?? "") + String(c)
                i += 1
            }
        }
        endCommand()
        return result
    }
}
