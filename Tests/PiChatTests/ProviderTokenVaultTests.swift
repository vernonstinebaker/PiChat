import Foundation
@testable import PiChat
import Testing

struct ProviderTokenVaultTests {
    @Test func `encode and decode round trip`() {
        var vault = ProviderTokenVault()
        vault.set("sk-one", for: "p1")
        vault.set("sk-two", for: "p2")

        let decoded = ProviderTokenVault.decode(vault.encode())

        #expect(decoded == vault)
        #expect(decoded?.token(for: "p1") == "sk-one")
        #expect(decoded?.token(for: "p2") == "sk-two")
    }

    @Test func `empty token removes entry`() {
        var vault = ProviderTokenVault()
        vault.set("sk-one", for: "p1")
        vault.set("", for: "p1")
        #expect(vault.token(for: "p1") == nil)

        vault.set("sk-one", for: "p1")
        vault.set(nil, for: "p1")
        #expect(vault.token(for: "p1") == nil)
    }

    @Test func `decoding garbage yields nil`() {
        #expect(ProviderTokenVault.decode(Data("{not json".utf8)) == nil)
        #expect(ProviderTokenVault.decode(Data()) == nil)
    }

    @Test func `merge legacy never overrides vault values`() {
        var vault = ProviderTokenVault()
        vault.set("new", for: "p1")

        vault.mergeLegacy(["p1": "old", "p2": "legacy"])

        #expect(vault.token(for: "p1") == "new")
        #expect(vault.token(for: "p2") == "legacy")
    }
}
