import BenchKit
import Foundation
import Synchronization

/// A model provider of your own in Codex's `config.toml`: a gateway or a
/// local server that Codex talks to in place of OpenAI, with a key from
/// your environment instead of an OpenAI sign-in.
///
///     model = "big-one"
///     model_provider = "gateway"
///
///     [model_providers.gateway]
///     name = "Work gateway"
///     base_url = "https://gateway.example.com/v1"
///     env_key = "GATEWAY_API_KEY"
///
/// Codex tabs read that file themselves. This is for the two places
/// Workbench has to know about it: saying whether Codex is ready to use
/// (`codex login status` says "Not logged in" for these), and running
/// Codex out of sight, where it's told to leave your settings out.
/// The file is only ever read.
nonisolated struct CodexCustomProvider: Equatable, Sendable {
    /// What `model_provider` names.
    var id: String
    /// What the provider calls itself, or its id.
    var name: String
    /// The model your settings start with, when they name one.
    var model: String?
    /// The provider's own table, as an inline TOML table. Nil for one
    /// that's built in to Codex, like `ollama`.
    var table: String?
    /// The environment variables the provider's key and headers come from.
    var variables: [String]

    /// Providers Codex knows without a table of their own. `openai` is
    /// the one that needs a sign-in, so it never counts as custom.
    private static let builtIn: Set<String> = ["ollama", "lmstudio"]

    /// The provider these settings choose, or nil when they leave Codex
    /// on OpenAI, or the provider signs in with OpenAI anyway.
    static func read(config text: String) -> CodexCustomProvider? {
        guard let root = CodexTOML.parse(text) else { return nil }
        // A profile named at the top overrides the top-level keys.
        let profile = root["profile"]?.string.flatMap { root["profiles"]?[$0] }
        guard let id = profile?["model_provider"]?.string ?? root["model_provider"]?.string,
              !id.isEmpty, id != "openai" else { return nil }
        let model = profile?["model"]?.string ?? root["model"]?.string
        guard let provider = root["model_providers"]?[id] else {
            return builtIn.contains(id) ? CodexCustomProvider(id: id, name: id, model: model, table: nil, variables: []) : nil
        }
        guard provider["requires_openai_auth"]?.raw != "true" else { return nil }
        var variables: [String] = []
        if let key = provider["env_key"]?.string { variables.append(key) }
        if case .table(let headers)? = provider["env_http_headers"] {
            variables += headers.keys.sorted().compactMap { headers[$0]?.string }
        }
        // Only names a shell can be asked for.
        variables = variables.filter { $0.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]*/#) != nil }
        let name = provider["name"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? id
        return CodexCustomProvider(id: id, name: name, model: model, table: provider.toml, variables: variables)
    }

    /// The provider in a Codex folder's settings, or nil.
    static func read(home: URL) -> CodexCustomProvider? {
        (try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)).flatMap(read(config:))
    }

    /// The flags that give one launch this provider when the rest of your
    /// settings are left out (`--ignore-user-config`).
    var overrides: [String] {
        var flags = ["-c", "model_provider=" + tomlQuote(id)]
        if let table { flags += ["-c", "model_providers={\(tomlQuote(id))=\(table)}"] }
        return flags
    }

    /// Someone using this provider, in the terms accounts are shown in:
    /// "Work gateway" where a plan's name would be.
    var status: ClaudeAccount.Status {
        ClaudeAccount.Status(loggedIn: true, authMethod: "third_party", apiProvider: name)
    }
}

/// The environment variables a provider's key comes from, as your shell
/// sets them. Workbench itself is started by the Finder, which doesn't
/// read your shell's startup files, so a key exported in `.zshrc` is in
/// every tab but not in the app. Values are asked of the shell, kept in
/// memory for a few minutes, and never written anywhere.
nonisolated enum CodexShellVariables {
    private static let cache = Mutex<[String: (value: String?, read: Date)]>([:])
    private static let lifetime: TimeInterval = 10 * 60
    private static let open = "__BENCH_VAR__", close = "__BENCH_END__"

    /// What to add to a background Codex's environment so it has `names`.
    /// Ones the app already has, and ones the shell doesn't set, are left out.
    ///
    /// Asking the shell takes a moment. On the main thread, what was read
    /// before is given as it is and read again in the background, and a
    /// first read is given only a few seconds. `warm` reads ahead of time
    /// so that first read rarely happens there.
    static func values(for names: [String], environment: [String: String] = ProcessInfo.processInfo.environment,
                       onMain: Bool = Thread.isMainThread,
                       ask: @escaping @Sendable ([String], TimeInterval) -> [String: String] = askShell) -> [String: String] {
        let wanted = names.filter { environment[$0]?.isEmpty != false }
        guard !wanted.isEmpty else { return [:] }
        let now = Date()
        let (stale, unread) = cache.withLock { cache in
            (wanted.filter { cache[$0].map { now.timeIntervalSince($0.read) > lifetime } ?? true }, wanted.filter { cache[$0] == nil })
        }
        if !stale.isEmpty {
            let refresh: @Sendable (TimeInterval) -> Void = { timeout in
                let found = ask(stale, timeout)
                cache.withLock { cache in for name in stale { cache[name] = (found[name], now) } }
            }
            if !onMain {
                refresh(10)
            } else if !unread.isEmpty {
                refresh(3)
            } else {
                DispatchQueue.global(qos: .utility).async { refresh(10) }
            }
        }
        return cache.withLock { cache in
            wanted.reduce(into: [:]) { result, name in result[name] = cache[name]?.value }
        }
    }

    /// Reads a provider's variables now, from a background thread, so the
    /// first question asked from the main thread has them.
    static func warm(_ provider: CodexCustomProvider?) {
        if let provider, !provider.variables.isEmpty { _ = values(for: provider.variables) }
    }

    static func forget() { cache.withLock { $0 = [:] } }

    /// The command that prints each variable between markers.
    static func command(for names: [String]) -> String {
        names.map { "printf '\(open)%s\(close)' \"$\($0)\"" }.joined(separator: "; ")
    }

    /// What that command printed, by name. Empty ones are left out.
    static func parse(_ output: String, names: [String]) -> [String: String] {
        var found: [String: String] = [:]
        var rest = output[...]
        for name in names {
            guard let start = rest.range(of: open), let end = rest.range(of: close, range: start.upperBound..<rest.endIndex) else { break }
            let value = String(rest[start.upperBound..<end.lowerBound])
            if !value.isEmpty { found[name] = value }
            rest = rest[end.upperBound...]
        }
        return found
    }

    @Sendable private static func askShell(_ names: [String], timeout: TimeInterval) -> [String: String] {
        // Not from a test run, which shouldn't start your shell.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let output = Tools.runInShell(command(for: names), timeout: timeout, requireSuccess: false) else { return [:] }
        return parse(output, names: names)
    }
}

/// As much of TOML as Codex's settings use: tables, dotted and quoted
/// keys, strings, arrays and inline tables. Numbers, booleans and dates
/// are kept as written. A file with something this can't follow reads
/// as nothing at all, so Workbench carries on as if there were no
/// settings rather than guess.
nonisolated indirect enum CodexTOML: Equatable, Sendable {
    case string(String)
    /// A number, boolean or date, as written.
    case raw(String)
    case array([CodexTOML])
    case table([String: CodexTOML])

    subscript(key: String) -> CodexTOML? {
        if case .table(let table) = self { table[key] } else { nil }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var raw: String? { if case .raw(let value) = self { value } else { nil } }

    /// Written back out on one line, as an inline value.
    var toml: String {
        switch self {
        case .string(let value): tomlQuote(value)
        case .raw(let value): value
        case .array(let values): "[" + values.map(\.toml).joined(separator: ",") + "]"
        case .table(let table): "{" + table.keys.sorted().map { tomlQuote($0) + "=" + table[$0]!.toml }.joined(separator: ",") + "}"
        }
    }

    static func parse(_ text: String) -> CodexTOML? {
        var reader = Reader(text: Array(text.unicodeScalars))
        return reader.document()
    }

    private struct Reader {
        let text: [Unicode.Scalar]
        var at = 0

        var next: Unicode.Scalar? { at < text.count ? text[at] : nil }

        func has(_ word: String) -> Bool {
            let scalars = Array(word.unicodeScalars)
            return at + scalars.count <= text.count && Array(text[at..<at + scalars.count]) == scalars
        }

        /// Spaces and tabs, and with `lines` also line ends and comments.
        mutating func skip(lines: Bool) {
            while let c = next {
                if c == " " || c == "\t" {
                    at += 1
                } else if lines, c == "\n" || c == "\r" {
                    at += 1
                } else if lines, c == "#" {
                    while let c = next, c != "\n" { at += 1 }
                } else {
                    return
                }
            }
        }

        /// What's left of a line after a value: nothing, or a comment.
        mutating func endLine() -> Bool {
            skip(lines: false)
            if next == "#" { while let c = next, c != "\n" { at += 1 } }
            if next == "\r" { at += 1 }
            guard let c = next else { return true }
            guard c == "\n" else { return false }
            at += 1
            return true
        }

        mutating func document() -> CodexTOML? {
            var root: [String: CodexTOML] = [:]
            /// Where keys go. Nil inside an array of tables (`[[x]]`),
            /// which Codex's provider settings don't use.
            var path: [String]? = []
            while true {
                skip(lines: true)
                guard let c = next else { return .table(root) }
                if c == "[" {
                    let isArray = has("[[")
                    at += isArray ? 2 : 1
                    guard let keys = self.keys() else { return nil }
                    guard has(isArray ? "]]" : "]") else { return nil }
                    at += isArray ? 2 : 1
                    path = isArray ? nil : keys
                } else {
                    guard let keys = self.keys(), next == "=" else { return nil }
                    at += 1
                    skip(lines: false)
                    guard let value = self.value() else { return nil }
                    if let path { Self.set(value, at: path + keys, in: &root) }
                }
                guard endLine() else { return nil }
            }
        }

        static func set(_ value: CodexTOML, at path: [String], in table: inout [String: CodexTOML]) {
            guard let first = path.first else { return }
            if path.count == 1 {
                table[first] = value
                return
            }
            var inner: [String: CodexTOML] = [:]
            if case .table(let existing)? = table[first] { inner = existing }
            set(value, at: Array(path.dropFirst()), in: &inner)
            table[first] = .table(inner)
        }

        /// `a`, `a.b`, `a."b.c"`: one key or several joined by dots.
        mutating func keys() -> [String]? {
            var keys: [String] = []
            while true {
                skip(lines: false)
                if next == "\"" || next == "'" {
                    guard let key = quoted() else { return nil }
                    keys.append(key)
                } else {
                    var key = ""
                    while let c = next, c == "-" || c == "_" || (c.isASCII && (c.properties.isAlphabetic || ("0"..."9").contains(c))) {
                        key.unicodeScalars.append(c)
                        at += 1
                    }
                    guard !key.isEmpty else { return nil }
                    keys.append(key)
                }
                skip(lines: false)
                guard next == "." else { return keys }
                at += 1
            }
        }

        /// A string in either kind of quote, on one line or (in three
        /// quotes) over several.
        mutating func quoted() -> String? {
            guard let quote = next else { return nil }
            let fence = String(String.UnicodeScalarView([quote, quote, quote]))
            let isLong = has(fence)
            at += isLong ? 3 : 1
            // A line end right after the opening quotes isn't part of it.
            if isLong, next == "\r" { at += 1 }
            if isLong, next == "\n" { at += 1 }
            var out = String.UnicodeScalarView()
            while let c = next {
                if isLong, has(fence) {
                    at += 3
                    // Up to two more quotes belong to the string.
                    for _ in 0..<2 where next == quote {
                        out.append(quote)
                        at += 1
                    }
                    return String(out)
                }
                at += 1
                if !isLong, c == quote { return String(out) }
                if !isLong, c == "\n" { return nil }
                guard c == "\\", quote == "\"" else {
                    out.append(c)
                    continue
                }
                guard let escape = next else { return nil }
                at += 1
                switch escape {
                case "\n", "\r", " ", "\t":
                    // A backslash at a line's end joins it to the next.
                    guard isLong else { return nil }
                    while let c = next, c == " " || c == "\t" || c == "\n" || c == "\r" { at += 1 }
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "b": out.append("\u{8}")
                case "f": out.append("\u{C}")
                case "e": out.append("\u{1B}")
                case "\"", "\\": out.append(escape)
                case "u", "U", "x":
                    let count = escape == "u" ? 4 : escape == "U" ? 8 : 2
                    guard at + count <= text.count,
                          let code = UInt32(String(String.UnicodeScalarView(text[at..<at + count])), radix: 16),
                          let scalar = Unicode.Scalar(code) else { return nil }
                    out.append(scalar)
                    at += count
                default: return nil
                }
            }
            return nil
        }

        mutating func value() -> CodexTOML? {
            guard let c = next else { return nil }
            switch c {
            case "\"", "'":
                return quoted().map { .string($0) }
            case "[":
                at += 1
                var values: [CodexTOML] = []
                while true {
                    skip(lines: true)
                    if next == "]" { break }
                    guard let value = self.value() else { return nil }
                    values.append(value)
                    skip(lines: true)
                    if next == "," { at += 1 } else if next != "]" { return nil }
                }
                at += 1
                return .array(values)
            case "{":
                at += 1
                var table: [String: CodexTOML] = [:]
                while true {
                    skip(lines: true)
                    if next == "}" { break }
                    guard let keys = self.keys(), next == "=" else { return nil }
                    at += 1
                    skip(lines: true)
                    guard let value = self.value() else { return nil }
                    Self.set(value, at: keys, in: &table)
                    skip(lines: true)
                    if next == "," { at += 1 } else if next != "}" { return nil }
                }
                at += 1
                return .table(table)
            default:
                var raw = ""
                while let c = next, c != "," && c != "]" && c != "}" && c != "#" && c != "\n" && c != "\r" {
                    raw.unicodeScalars.append(c)
                    at += 1
                }
                raw = raw.trimmingCharacters(in: .whitespaces)
                // Nothing a shell or TOML would read as more than a word.
                guard !raw.isEmpty, raw.wholeMatch(of: #/[A-Za-z0-9_+\-.:]+( [0-9:.+\-Z]+)?/#) != nil else { return nil }
                return .raw(raw)
            }
        }
    }
}
