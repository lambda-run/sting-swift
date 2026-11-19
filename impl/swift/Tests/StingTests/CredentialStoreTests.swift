import Foundation
import Testing
import StingProviders

struct CredentialStoreTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @Test func localChoicePersistsWithoutKeychainAndSharesOneJSON() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CredentialStore(directory: directory)
        #expect(!store.hasChosenMode)
        try store.select(.localJSON)
        try store.save(Data("api-fixture".utf8), service: "connections", account: "active")
        try store.save(Data("chat-fixture".utf8), service: "chatgpt", account: "active")
        let reopened = CredentialStore(directory: directory)
        #expect(reopened.mode == .localJSON)
        #expect(reopened.hasChosenMode)
        #expect(
            try reopened.load(service: "connections", account: "active") == Data("api-fixture".utf8)
        )
        #expect(
            try reopened.load(service: "chatgpt", account: "active") == Data("chat-fixture".utf8))
        let attrs = try FileManager.default.attributesOfItem(atPath: reopened.fileURL.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let json =
            try JSONSerialization.jsonObject(with: Data(contentsOf: reopened.fileURL))
            as? [String: Any]
        #expect((json?["records"] as? [String: String])?.count == 2)
    }

    @Test func chatGPTAccountUsesTheChosenStoreWithoutKeychain() async throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CredentialStore(directory: directory)
        try store.select(.localJSON)
        let data = try JSONSerialization.data(withJSONObject: [
            "credentials": [
                [
                    "clientID": "fixture", "subject": "user", "email": "user@example.invalid",
                    "accessToken": "fixture-access", "idToken": "fixture-id",
                    "expires": 2_000_000_000,
                    "scopes": ["openid"],
                ]
            ], "selected": "user", "disabled": [],
        ])
        try store.save(data, service: "run.lambda.sting.chatgpt", account: "active")
        let account = ChatGPTAccount(storage: store)
        let accounts = await account.accounts()
        #expect(accounts.count == 1)
        #expect(accounts.first?.email == "user@example.invalid")
        try await account.removeAccount("user")
        let reopened = ChatGPTAccount(storage: CredentialStore(directory: directory))
        #expect(await reopened.accounts().isEmpty)
    }

    @Test func separateInstancesMergeRecordsAndDeletionPersists() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = CredentialStore(directory: directory)
        try a.select(.localJSON)
        let b = CredentialStore(directory: directory)
        try a.save(Data("one".utf8), service: "first", account: "active")
        _ = try b.load(service: "first", account: "active")
        try a.save(Data("two".utf8), service: "second", account: "active")
        try b.save(Data("three".utf8), service: "third", account: "active")
        #expect(try a.load(service: "second", account: "active") == Data("two".utf8))
        #expect(try a.load(service: "third", account: "active") == Data("three".utf8))
        try b.save(nil, service: "first", account: "active")
        #expect(try a.load(service: "first", account: "active") == nil)
    }

    @Test func localFileRejectsSymlinkAndDoesNotOverwriteTarget() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CredentialStore(directory: directory)
        try store.select(.localJSON)
        let target = directory.appendingPathComponent("target")
        try Data("untouched".utf8).write(to: target)
        try FileManager.default.removeItem(at: store.fileURL)
        try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: target)
        #expect(throws: (any Error).self) {
            try store.save(Data(), service: "test", account: "active")
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "untouched")
    }
}
