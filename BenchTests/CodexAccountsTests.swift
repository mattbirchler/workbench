import Foundation
import Testing
@testable import Bench

/// Codex accounts: what an account's `auth.json` says, how accounts made
/// outside Workbench are found, and what a new one shares with the main one.
struct CodexAccountsTests {
    /// A JWT with these claims. Only the middle part is read.
    private func token(_ claims: [String: Any]) -> String {
        let json = try! JSONSerialization.data(withJSONObject: claims)
        let body = json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "e30.\(body).sig"
    }

    private func auth(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    private func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("codex-accounts-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aChatGPTSignInNamesTheEmailAndPlan() {
        let idToken = token(["email": "you@example.com",
                             "https://api.openai.com/auth": ["chatgpt_plan_type": "plus"]])
        let status = CodexAccounts.status(fromAuth: auth(["auth_mode": "chatgpt", "tokens": ["id_token": idToken]]))
        #expect(status?.loggedIn == true)
        #expect(status?.email == "you@example.com")
        #expect(status?.summary == "Plus plan")
        #expect(status?.billing == .plan)
    }

    @Test func anAPIKeyIsPerToken() {
        let status = CodexAccounts.status(fromAuth: auth(["OPENAI_API_KEY": "sk-test", "tokens": NSNull()]))
        #expect(status?.loggedIn == true)
        #expect(status?.summary == "API key")
    }

    @Test func anEmptyAuthFileIsSignedOut() {
        let status = CodexAccounts.status(fromAuth: auth(["OPENAI_API_KEY": NSNull()]))
        #expect(status?.loggedIn == false)
        #expect(CodexAccounts.status(fromAuth: Data("not json".utf8)) == nil)
    }

    @Test func foldersGetReadableNames() {
        #expect(CodexAccounts.name(forFolder: "/Users/me/.codex-work") == "Work")
        #expect(CodexAccounts.name(forFolder: "/Users/me/.codex_side_project/") == "Side Project")
        #expect(CodexAccounts.name(forFolder: "/Users/me/.codex2") == "Account 2")
        #expect(CodexAccounts.name(forFolder: "/Users/me/.config/codex") == "Account 2")
    }

    @Test func anyAccountCanBeMainAndTheFirstCanGo() throws {
        let old = #"{"profiles":[{"id":"\#(CodexProfile.standardID.uuidString)","name":"Main"}],"ignored":[]}"#
        var list = try JSONDecoder().decode(AccountList<CodexProfile>.self, from: Data(old.utf8))
        let work = CodexProfile(id: UUID(), name: "Work", folder: "/tmp/me/.codex-work")
        list.add(work)
        #expect(list.main.isStandard)
        list.makeMain(work.id)
        list.remove(CodexProfile.standardID)
        list = try JSONDecoder().decode(AccountList<CodexProfile>.self, from: JSONEncoder().encode(list))
        #expect(list.main == work)
        #expect(list.profiles == [work])
        // Its old tabs still run in ~/.codex.
        #expect(list.profile(ofTab: nil, project: nil).isStandard)
        #expect(list.known.contains { $0.id == CodexProfile.standardID && $0.name == "Account 1" })
    }

    @Test func backgroundWorkRunsAsItsAccount() {
        var command = BackgroundCommand(arguments: [])
        CodexBackground.use(.standard(), for: &command)
        #expect(command.environment.isEmpty)
        CodexBackground.use(CodexProfile(id: UUID(), name: "Work", folder: "/tmp/me/.codex-work"), for: &command)
        #expect(command.environment["CODEX_HOME"] == "/tmp/me/.codex-work")
    }

    @Test func shellProfilesNameTheirFolders() {
        let texts = [
            "export CODEX_HOME=~/.codex-work\n# export CODEX_HOME=~/.codex-old",
            "alias cw='CODEX_HOME=\"$HOME/.codex-client\" codex'",
            "set -x CODEX_HOME /opt/codex-team",
        ]
        #expect(CodexAccounts.profileSettings(texts: texts) == ["~/.codex-work", "$HOME/.codex-client", "/opt/codex-team"])
    }

    @Test func onlyFoldersThatLookLikeCodexAreFound() throws {
        let home = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent(".codex-work/sessions"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex-empty"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
        try Data().write(to: home.appendingPathComponent("elsewhere/config.toml"))
        let found = CodexAccounts.candidateFolders(home: home.path, profileText: ["export CODEX_HOME=~/elsewhere"])
        let names = found.map { ($0 as NSString).lastPathComponent }
        #expect(names.sorted() == [".codex-work", "elsewhere"])
    }

    @Test func aNewAccountSharesSettingsButNotItsSignIn() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("main")
        let fm = FileManager.default
        try fm.createDirectory(at: main.appendingPathComponent("skills"), withIntermediateDirectories: true)
        try Data("model = \"gpt\"".utf8).write(to: main.appendingPathComponent("config.toml"))
        try Data("{}".utf8).write(to: main.appendingPathComponent("auth.json"))
        let folder = root.appendingPathComponent("work").path
        try CodexAccounts.makeFolder(folder, sharing: true, main: main)
        let made = try fm.contentsOfDirectory(atPath: folder).sorted()
        #expect(made == ["config.toml", "skills"])
        #expect(try fm.destinationOfSymbolicLink(atPath: folder + "/config.toml") == main.appendingPathComponent("config.toml").path)
    }

    @Test func aNonMainAccountSetsCodexHome() {
        let profile = CodexProfile(id: UUID(), name: "Work", folder: "/Users/me/.codex work")
        #expect(profile.shellPrefix == "CODEX_HOME='/Users/me/.codex work' ")
        #expect(CodexProfile.standard().shellPrefix == "")
        #expect(profile.sessionsFolder.path == "/Users/me/.codex work/sessions")
    }

    // MARK: Noticing a sign-in

    private let you = ClaudeAccount.Status(loggedIn: true, authMethod: "oauth_token", subscriptionType: "plus", email: "you@example.com")
    private let other = ClaudeAccount.Status(loggedIn: true, authMethod: "oauth_token", subscriptionType: "pro", email: "other@example.com")
    private let signedOut = ClaudeAccount.Status(loggedIn: false, authMethod: "none")

    private func stamp(_ text: String, at seconds: TimeInterval) -> CodexSignInWatch.Stamp {
        CodexSignInWatch.Stamp(modified: Date(timeIntervalSince1970: seconds), contents: Data(text.utf8))
    }

    @Test func signingInAgainAsTheSamePersonIsNoticed() {
        // Issue #43: the same email and plan as before, but a new auth.json.
        var watch = CodexSignInWatch(status: you, stamp: stamp("old", at: 100))
        let r1 = watch.isSignedIn(status: you, stamp: stamp("old", at: 100))
        #expect(!r1)
        let r2 = watch.isSignedIn(status: you, stamp: stamp("new", at: 200))
        #expect(r2)
    }

    @Test func aRewrittenAuthFileCountsEvenWithTheSameTime() {
        var watch = CodexSignInWatch(status: you, stamp: stamp("old", at: 100))
        let r3 = watch.isSignedIn(status: you, stamp: stamp("new", at: 100))
        #expect(r3)
    }

    @Test func aFirstSignInIsNoticed() {
        var watch = CodexSignInWatch(status: signedOut, stamp: nil)
        let r4 = watch.isSignedIn(status: signedOut, stamp: nil)
        #expect(!r4)
        let r5 = watch.isSignedIn(status: you, stamp: stamp("new", at: 200))
        #expect(r5)
        // Without an auth.json, as when Codex keeps it in the Keychain.
        var keychain = CodexSignInWatch(status: nil, stamp: nil)
        let r6 = keychain.isSignedIn(status: you, stamp: nil)
        #expect(r6)
    }

    @Test func anotherPersonWithoutAnAuthFileIsNoticed() {
        var watch = CodexSignInWatch(status: you, stamp: nil)
        let r7 = watch.isSignedIn(status: you, stamp: nil)
        #expect(!r7)
        let r8 = watch.isSignedIn(status: other, stamp: nil)
        #expect(r8)
    }

    @Test func theSamePersonAfterASignOutIsNoticed() {
        // "Sign In Again" in the Add Account sheet signs out first. With the
        // sign-in in the Keychain, the status is all there is to go on.
        var watch = CodexSignInWatch(status: you, stamp: nil)
        let r9 = watch.isSignedIn(status: signedOut, stamp: nil)
        #expect(!r9)
        let r10 = watch.isSignedIn(status: you, stamp: nil)
        #expect(r10)
        // And with an auth.json that was removed, then written again.
        var file = CodexSignInWatch(status: you, stamp: stamp("same", at: 100))
        let r11 = file.isSignedIn(status: signedOut, stamp: nil)
        #expect(!r11)
        let r12 = file.isSignedIn(status: you, stamp: stamp("same", at: 100))
        #expect(r12)
    }

    @Test func aMissingStatusIsNotASignIn() {
        var watch = CodexSignInWatch(status: you, stamp: stamp("old", at: 100))
        let r13 = watch.isSignedIn(status: nil, stamp: stamp("new", at: 200))
        #expect(!r13)
    }
}
