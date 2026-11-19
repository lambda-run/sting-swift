#if os(macOS)
    import Foundation
    import Testing
    import StingProtocol
    @testable import StingProviders

    private actor AccountRefreshGate {
        let started: AsyncStream<Void>.Continuation
        private var pending: CheckedContinuation<ChatGPTAccount.Credential, Never>?
        init(started: AsyncStream<Void>.Continuation) { self.started = started }
        func refresh(_ credential: ChatGPTAccount.Credential) async -> ChatGPTAccount.Credential {
            await withCheckedContinuation {
                pending = $0
                started.yield(())
            }
        }
        func release(_ credential: ChatGPTAccount.Credential) {
            pending?.resume(returning: credential)
            pending = nil
        }
    }

    struct AccountRefreshTests {
        private func credential(_ subject: String, expires: Date) -> ChatGPTAccount.Credential {
            .init(
                clientID: "fixture", subject: subject, email: subject, accessToken: subject,
                refreshToken: "fixture", idToken: "fixture", expires: expires, scopes: [])
        }

        @Test(.timeLimit(.minutes(1)))
        func selectionDuringRefreshKeepsTokenAndExpiryFromOneAccount() async throws {
            let started = AsyncStream<Void>.makeStream()
            let gate = AccountRefreshGate(started: started.continuation)
            let first = credential("first", expires: .distantPast)
            let second = credential("second", expires: .distantFuture)
            var refreshed = first
            refreshed.accessToken = "refreshed-first"
            refreshed.expires = Date(timeIntervalSince1970: 4_000_000_000)
            let account = ChatGPTAccount(credentials: [first, second], selected: first.subject) {
                await gate.refresh($0)
            }
            let request = Task { try await account.inferenceSession(model: "fixture") }
            var iterator = started.stream.makeAsyncIterator()
            await iterator.next()
            try await account.selectAccount(second.subject)
            await gate.release(refreshed)
            let session = try await request.value
            #expect(
                session.accessToken == refreshed.accessToken
                    && session.expiresAt == refreshed.expires)
            let selected = try await account.inferenceSession(model: "fixture")
            #expect(
                selected.accessToken == second.accessToken && selected.expiresAt == second.expires)
        }

        @Test(.timeLimit(.minutes(1))) func removedAccountCannotPublishItsPendingRefresh()
            async throws
        {
            let started = AsyncStream<Void>.makeStream()
            let gate = AccountRefreshGate(started: started.continuation)
            let first = credential("first", expires: .distantPast)
            let account = ChatGPTAccount(credentials: [first], selected: first.subject) {
                await gate.refresh($0)
            }
            let request = Task { try await account.inferenceSession(model: "fixture") }
            var iterator = started.stream.makeAsyncIterator()
            await iterator.next()
            try await account.removeAccount(first.subject)
            var refreshed = first
            refreshed.expires = .distantFuture
            await gate.release(refreshed)
            await #expect(throws: WorkspaceError.self) { try await request.value }
            #expect(await account.accounts().isEmpty)
        }
    }
#endif
