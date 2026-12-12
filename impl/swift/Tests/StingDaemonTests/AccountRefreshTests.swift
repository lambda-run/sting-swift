#if os(macOS)
    import Foundation
    import Testing
    import StingProtocol
    @testable import StingProviders

    private final class CatalogFixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer second")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"data":[{"id":"second-model"}]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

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
        private actor AuthorizationFixture {
            var requestedClients: [String?] = []
            var exchangedCodes: [String] = []
            var retries = 0
            let rejection: String
            let alwaysReject: Bool

            init(rejection: String, alwaysReject: Bool = false) {
                self.rejection = rejection
                self.alwaysReject = alwaysReject
            }

            func authorize(_ clientID: String?) -> ChatGPTAccount.AuthorizationCode {
                requestedClients.append(clientID)
                let attempt = requestedClients.count
                return .init(clientID: "issued", code: "code-\(attempt)", nonce: "nonce-\(attempt)",
                    verifier: "verifier-\(attempt)", redirect: URL(string: "http://127.0.0.1:\(4000 + attempt)/auth/callback")!)
            }

            func exchange(_ authorization: ChatGPTAccount.AuthorizationCode) throws -> String {
                exchangedCodes.append(authorization.code)
                if exchangedCodes.count == 1 || alwaysReject {
                    throw ChatGPTAccount.TokenEndpointFailure(status: 400,
                        data: Data("{\"error\":\"\(rejection)\",\"error_description\":\"private response\"}".utf8))
                }
                return authorization.verifier
            }

            func recordRetry() { retries += 1 }
        }

        @Test func rejectedBrowserCodeStartsFreshWithTheIssuedClient() async throws {
            let fixture = AuthorizationFixture(rejection: "invalid_grant")
            let result = try await ChatGPTAccount.exchangeAuthorizationCode(
                clientID: nil, authorize: { await fixture.authorize($0) },
                exchange: { try await fixture.exchange($0) }, retrying: { await fixture.recordRetry() })
            #expect(result == "verifier-2")
            #expect(await fixture.requestedClients == [nil, "issued"])
            #expect(await fixture.exchangedCodes == ["code-1", "code-2"])
            #expect(await fixture.retries == 1)
        }

        @Test(arguments: ["invalid_client", "invalid_grant"])
        func recoveryIsBoundedAndDoesNotRetryRejectedClients(_ code: String) async {
            let fixture = AuthorizationFixture(rejection: code, alwaysReject: true)
            await #expect(throws: ChatGPTAccount.TokenEndpointFailure.self) {
                try await ChatGPTAccount.exchangeAuthorizationCode(
                    clientID: "issued", authorize: { await fixture.authorize($0) },
                    exchange: { try await fixture.exchange($0) }, retrying: { await fixture.recordRetry() })
            }
            #expect(await fixture.retries == (code == "invalid_grant" ? 1 : 0))
        }

        @Test func tokenRejectionsExposeStatusAndKnownCodesWithoutResponseDetails() {
            let expired = ChatGPTAccount.TokenEndpointFailure(status: 401,
                data: Data(#"{"error":{"code":"refresh_token_expired","message":"private response"}}"#.utf8))
            let unavailable = ChatGPTAccount.TokenEndpointFailure(status: 503,
                data: Data(#"{"error":"private response"}"#.utf8))
            #expect(expired.requiresReauthorization)
            #expect(expired.localizedDescription.contains("HTTP 401, refresh_token_expired"))
            #expect(!unavailable.requiresReauthorization)
            #expect(unavailable.localizedDescription.contains("HTTP 503"))
            #expect(!expired.localizedDescription.contains("private response"))
            #expect(!unavailable.localizedDescription.contains("private response"))
        }

        @Test func catalogUsesClickedAccountWithoutChangingSelection() async throws {
            let first = credential("first", expires: .distantFuture)
            let second = credential("second", expires: .distantFuture)
            let account = ChatGPTAccount(credentials: [first, second], selected: first.subject) { $0 }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [CatalogFixture.self]
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let models = try await account.catalog(accountID: second.subject, session: session)
            #expect(models.map(\.id) == ["second-model"])
            #expect(await account.connectedEmail() == first.email)
            await #expect(throws: WorkspaceError.self) {
                try await account.catalog(accountID: "removed", session: session)
            }
        }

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
