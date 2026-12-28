import Foundation
import Testing
@testable import Bench

/// A model provider of your own in Codex's settings, which takes the
/// place of an OpenAI sign-in.
@MainActor
struct CodexConfigTests {
    private static let gateway = """
        # Everything goes through the gateway.
        model = "big-one"   # the usual
        model_provider = "gateway"
        model_reasoning_effort = "high"
        developer_instructions = \"\"\"
        Be brief.
        [not a table]
        \"\"\"

        [model_providers.gateway]
        name = "Work gateway"
        base_url = "https://gateway.example.com/v1"
        env_key = "GATEWAY_API_KEY"
        wire_api = "responses"
        request_max_retries = 4
        query_params = { api-version = "2026-01-01" }

        [model_providers.gateway.env_http_headers]
        "x-gateway-team" = "GATEWAY_TEAM"

        [[skills.config]]
        model_provider = "ignored"

        [mcp_servers.docs]
        command = "npx"
        args = [
          "-y",
          "docs-server", # trailing comment
        ]
        """

    @Test func readsTheProviderYourSettingsChoose() throws {
        let provider = try #require(CodexCustomProvider.read(config: Self.gateway))
        #expect(provider.id == "gateway" && provider.name == "Work gateway" && provider.model == "big-one")
        #expect(provider.variables == ["GATEWAY_API_KEY", "GATEWAY_TEAM"])
        #expect(provider.status.loggedIn && provider.status.summary == "Work gateway" && provider.status.billing == .perToken)
    }

    @Test func handsTheProviderToALaunchThatLeavesYourSettingsOut() throws {
        let provider = try #require(CodexCustomProvider.read(config: Self.gateway))
        #expect(provider.overrides.count == 4 && provider.overrides[1] == #"model_provider="gateway""#)
        // What's passed reads back as the same table, and nothing else
        // of yours (the MCP server, the instructions) goes with it.
        let passed = try #require(CodexTOML.parse(provider.overrides[3]))
        let table = try #require(passed["model_providers"]?["gateway"])
        #expect(table["base_url"]?.string == "https://gateway.example.com/v1")
        #expect(table["request_max_retries"]?.raw == "4")
        #expect(table["query_params"]?["api-version"]?.string == "2026-01-01")
        #expect(table["env_http_headers"]?["x-gateway-team"]?.string == "GATEWAY_TEAM")
        #expect(!provider.overrides[3].contains("npx") && !provider.overrides[3].contains("\n"))
    }

    @Test func openAIIsNotAProviderOfYourOwn() {
        #expect(CodexCustomProvider.read(config: "") == nil)
        #expect(CodexCustomProvider.read(config: #"model = "gpt-6-luna""#) == nil)
        #expect(CodexCustomProvider.read(config: #"model_provider = "openai""#) == nil)
        // Defined but not chosen.
        #expect(CodexCustomProvider.read(config: "[model_providers.gateway]\nname = \"G\"\nbase_url = \"http://x\"") == nil)
        // One that signs in with OpenAI still needs the sign-in.
        #expect(CodexCustomProvider.read(config: """
            model_provider = "proxy"
            [model_providers.proxy]
            name = "Proxy"
            base_url = "https://proxy.example.com/v1"
            requires_openai_auth = true
            """) == nil)
        // A name with no table that Codex doesn't know.
        #expect(CodexCustomProvider.read(config: #"model_provider = "nowhere""#) == nil)
    }

    @Test func aProfileNamedAtTheTopWins() throws {
        let provider = try #require(CodexCustomProvider.read(config: """
            model = "gpt-6-luna"
            profile = "work"

            [profiles.work]
            model = "big-one"
            model_provider = "local-llm"

            [model_providers."local-llm"]
            base_url = 'http://localhost:8080/v1'
            """))
        #expect(provider.id == "local-llm" && provider.name == "local-llm" && provider.model == "big-one" && provider.variables.isEmpty)
        #expect(provider.overrides[3] == #"model_providers={"local-llm"={"base_url"="http://localhost:8080/v1"}}"#)
    }

    @Test func codexsBuiltInLocalProvidersNeedNoTable() throws {
        let provider = try #require(CodexCustomProvider.read(config: #"model_provider = "ollama""#))
        #expect(provider.overrides == ["-c", #"model_provider="ollama""#] && provider.status.loggedIn)
    }

    @Test func settingsItCannotFollowAreLeftAlone() {
        #expect(CodexTOML.parse("model_provider = ") == nil)
        #expect(CodexTOML.parse("model = \"unterminated") == nil)
        #expect(CodexCustomProvider.read(config: "model_provider = \"gateway\"\n[model_providers.gateway\nname = \"G\"") == nil)
        // A variable name a shell couldn't be asked for is dropped.
        let odd = CodexCustomProvider.read(config: """
            model_provider = "gateway"
            [model_providers.gateway]
            name = "G"
            env_key = "KEY; rm -rf ~"
            """)
        #expect(odd?.variables == [])
    }

    @Test func readsStringsTheWaysTOMLWritesThem() {
        let parsed = CodexTOML.parse(#"""
            a = "tab\there \u00e9 \"q\""
            b = 'C:\raw'
            c = """
            two
            lines"""
            d.e = true
            f = [1, 2.5, "x"]
            g = 2026-12-23T10:00:00Z
            """#)
        #expect(parsed?["a"]?.string == "tab\there é \"q\"")
        #expect(parsed?["b"]?.string == #"C:\raw"#)
        #expect(parsed?["c"]?.string == "two\nlines")
        #expect(parsed?["d"]?["e"]?.raw == "true")
        #expect(parsed?["f"] == .array([.raw("1"), .raw("2.5"), .string("x")]))
        #expect(parsed?["g"]?.raw == "2026-12-23T10:00:00Z")
    }

    // MARK: Whether Codex is ready

    @Test func aProviderOfYourOwnCountsAsSetUpWithoutASignIn() throws {
        let provider = try #require(CodexCustomProvider.read(config: Self.gateway))
        let signedOut = CodexBackground.status(from: "Not logged in", plan: nil)
        #expect(CodexBackground.status(signedOut, custom: provider)?.summary == "Work gateway")
        #expect(CodexBackground.status(nil, custom: provider)?.loggedIn == true)
        // Without one, signed out is still signed out.
        #expect(CodexBackground.status(signedOut, custom: nil)?.loggedIn == false)
        // A real sign-in is shown as it always was.
        let plan = CodexBackground.status(from: "Logged in using ChatGPT", plan: "pro")
        #expect(CodexBackground.status(plan, custom: provider) == plan)
    }

    @Test func anAccountFolderWithAProviderShowsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("codex-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(CodexCustomProvider.read(home: folder) == nil)
        try Self.gateway.write(to: folder.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        #expect(CodexCustomProvider.read(home: folder)?.name == "Work gateway")
        // An auth.json that says signed out doesn't hide it.
        try Data("{}".utf8).write(to: folder.appendingPathComponent("auth.json"))
        let status = CodexAccounts.readStatus(CodexProfile(id: UUID(), name: "Work", folder: folder.path))
        #expect(status?.loggedIn == true && status?.summary == "Work gateway")
    }

    // MARK: Background questions

    @Test func backgroundQuestionsGoToYourProviderWithItsKey() throws {
        let provider = try #require(CodexCustomProvider.read(config: Self.gateway))
        let background = CodexBackground(customProvider: { provider }, shellVariables: { names in
            #expect(names == ["GATEWAY_API_KEY", "GATEWAY_TEAM"])
            return ["GATEWAY_API_KEY": "secret"]
        })
        let quick = background.oneShot(instructions: "x", model: .small, profile: .main())
        #expect(quick.arguments == ["exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "-s", "read-only", "--json"]
            + provider.overrides + ["-m", "big-one", "-c", #"developer_instructions="x""#, "-"])
        #expect(quick.environment == ["GATEWAY_API_KEY": "secret"] && quick.replyModel == "big-one")
        // A model you named is still the one asked.
        #expect(background.oneShot(instructions: "x", model: .named("other"), profile: .main()).arguments.contains("other"))

        let deep = try #require(background.deepReview(instructions: "x", model: nil, profile: .main()))
        #expect(deep.arguments.contains(provider.overrides[3]) && deep.arguments.contains("big-one"))
        #expect(deep.environment == ["GATEWAY_API_KEY": "secret"])

        // A side question reads your settings itself, so it only needs the key.
        let side = background.sideQuestion("why?", sessionID: "abc", model: nil, profile: .main())
        #expect(side.arguments == ["exec", "fork", "abc", "--ephemeral", "--json", "-c", #"sandbox_mode="read-only""#, "why?"])
        #expect(side.environment == ["GATEWAY_API_KEY": "secret"])
    }

    @Test func aProviderWithNoModelLeavesTheModelToCodex() throws {
        let provider = try #require(CodexCustomProvider.read(config: #"model_provider = "lmstudio""#))
        let background = CodexBackground(customProvider: { provider }, shellVariables: { _ in [:] })
        let quick = background.oneShot(instructions: "x", model: .small, profile: .main())
        #expect(!quick.arguments.contains("-m") && quick.environment.isEmpty)
    }

    @Test func withoutAProviderBackgroundQuestionsAreAsTheyWere() {
        let background = CodexBackground(customProvider: { nil }, shellVariables: { _ in
            Issue.record("No shell should be asked")
            return [:]
        })
        let quick = background.oneShot(instructions: "x", model: .named("gpt-6-luna"), profile: .main())
        #expect(quick.arguments == ["exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "-s", "read-only", "--json",
                                    "-m", "gpt-6-luna", "-c", #"developer_instructions="x""#, "-"])
        #expect(quick.environment.isEmpty)
        #expect(background.sideQuestion("why?", sessionID: "abc", model: nil, profile: .main()).environment.isEmpty)
    }

    // MARK: The key, from your shell

    @Test func asksYourShellOnlyForWhatTheAppLacks() {
        CodexShellVariables.forget()
        defer { CodexShellVariables.forget() }
        let asked = Asked()
        let ask: @Sendable ([String], TimeInterval) -> [String: String] = { names, timeout in
            asked.add(names, timeout)
            return ["BENCH_TEST_GATEWAY_KEY": "from-shell"]
        }
        let app = ["BENCH_TEST_HAVE": "already", "BENCH_TEST_EMPTY": ""]
        let names = ["BENCH_TEST_GATEWAY_KEY", "BENCH_TEST_HAVE", "BENCH_TEST_EMPTY"]
        let found = CodexShellVariables.values(for: names, environment: app, onMain: false, ask: ask)
        // The one the app has is left to it, and the one nobody sets is left out.
        #expect(found == ["BENCH_TEST_GATEWAY_KEY": "from-shell"])
        #expect(asked.names == [["BENCH_TEST_GATEWAY_KEY", "BENCH_TEST_EMPTY"]])
        // Kept for a while, so the next question doesn't start a shell.
        #expect(CodexShellVariables.values(for: names, environment: app, onMain: true, ask: ask) == found)
        #expect(asked.names.count == 1)
    }

    @Test func aFirstReadOnTheMainThreadIsShort() {
        CodexShellVariables.forget()
        defer { CodexShellVariables.forget() }
        let asked = Asked()
        let found = CodexShellVariables.values(for: ["BENCH_TEST_GATEWAY_KEY"], environment: [:], onMain: true) { names, timeout in
            asked.add(names, timeout)
            return ["BENCH_TEST_GATEWAY_KEY": "from-shell"]
        }
        #expect(found == ["BENCH_TEST_GATEWAY_KEY": "from-shell"] && asked.timeouts == [3])
    }

    @Test func readsWhatTheShellPrinted() {
        let names = ["A_KEY", "B_KEY", "C_KEY"]
        #expect(CodexShellVariables.command(for: ["A_KEY"]) == #"printf '__BENCH_VAR__%s__BENCH_END__' "$A_KEY""#)
        // A shell's own startup chatter around the values is ignored.
        let output = "Welcome back\n__BENCH_VAR__one__BENCH_END____BENCH_VAR____BENCH_END____BENCH_VAR__three=3\n__BENCH_END__"
        #expect(CodexShellVariables.parse(output, names: names) == ["A_KEY": "one", "C_KEY": "three=3\n"])
        #expect(CodexShellVariables.parse("zsh: nope", names: names).isEmpty)
    }

    private nonisolated final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [([String], TimeInterval)] = []
        var names: [[String]] { lock.withLock { all.map(\.0) } }
        var timeouts: [TimeInterval] { lock.withLock { all.map(\.1) } }
        func add(_ names: [String], _ timeout: TimeInterval) { lock.withLock { all.append((names, timeout)) } }
    }
}
