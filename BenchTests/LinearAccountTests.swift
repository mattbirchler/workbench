import BenchKit
import Foundation
import Testing
@testable import Bench

/// Settings > Accounts > Linear: connecting with a key and disconnecting.
/// The key store and Linear itself are stood in for, so nothing here
/// touches the Keychain or the network.
@MainActor
struct LinearAccountTests {
    private func file() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("LinearAccountTests-\(UUID().uuidString)")
            .appendingPathComponent("linear-account.json")
    }

    @Test func aGoodKeyConnectsAndIsRemembered() async {
        let file = file()
        let account = LinearAccount(file: file)
        #expect(!account.isConnected)
        var saved: [String] = []
        await account.connect("  lin_api_good\n", check: { key in
            #expect(key == "lin_api_good")
            return .success("Matt B")
        }, save: { saved.append($0); return true })
        #expect(account.name == "Matt B")
        #expect(account.problem == nil)
        #expect(saved == ["lin_api_good"])
        // The next launch knows without asking Linear or reading the key.
        #expect(LinearAccount(file: file).name == "Matt B")
    }

    @Test func aRejectedKeyIsNotKept() async {
        let account = LinearAccount(file: file())
        var saved = 0
        await account.connect("lin_api_bad", check: { _ in .failure(.rejectedKey) }, save: { _ in saved += 1; return true })
        #expect(!account.isConnected)
        #expect(saved == 0)
        #expect(account.problem == "Linear didn't accept that key. Copy it again and paste the whole thing.")
        await account.connect("lin_api_bad", check: { _ in .failure(.unreachable) }, save: { _ in true })
        #expect(account.problem == LinearFailure.unreachable.message)
    }

    @Test func aKeyThatCantBeSavedDoesntConnect() async {
        let account = LinearAccount(file: file())
        await account.connect("lin_api_good", check: { _ in .success("Matt B") }, save: { _ in false })
        #expect(!account.isConnected)
        #expect(account.problem == "Couldn't save the key in your Keychain.")
    }

    @Test func anEmptyKeyAsksNothing() async {
        let account = LinearAccount(file: file())
        var asked = 0
        await account.connect("   ", check: { _ in asked += 1; return .success("x") }, save: { _ in true })
        #expect(asked == 0)
        #expect(!account.isConnected)
    }

    @Test func disconnectingForgetsEverything() async {
        let file = file()
        let account = LinearAccount(file: file)
        await account.connect("lin_api_good", check: { _ in .success("Matt B") }, save: { _ in true })
        var removed = 0
        account.disconnect(remove: { removed += 1 })
        #expect(!account.isConnected)
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!LinearAccount(file: file).isConnected)
    }
}
