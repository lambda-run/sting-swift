#if os(macOS)
    import Foundation
    import CryptoKit
    import Security
    import StingProtocol

    public actor ChatGPTAccount: ModelProvider {
        struct Credential: Codable, Sendable, Equatable {
            var clientID: String
            var subject: String
            var email: String
            var accessToken: String
            var refreshToken: String?
            var idToken: String
            var expires: Date
            var scopes: [String]
        }
        private struct Accounts: Codable {
            var credentials: [Credential]
            var selected: String?
            var disabled: Set<String>
        }
        public struct Account: Sendable {
            public var id: String
            public var email: String
            public var enabled: Bool
        }
        private var saved = Accounts(credentials: [], selected: nil, disabled: [])
        private var credential: Credential? {
            saved.credentials.first { $0.subject == saved.selected } ?? saved.credentials.first
        }
        private func commit(_ next: Accounts) throws {
            try saveAccounts(next)
            saved = next
        }
        private var refreshTasks:
            [String: (source: Credential, id: UUID, task: Task<Credential, Error>)] =
                [:]
        private let saveAccounts: @Sendable (Accounts) throws -> Void
        private let refreshCredential: @Sendable (Credential) async throws -> Credential
        private var selectedModel = ""
        private var signingIn = false
        public init(restoreCredentials: Bool = true, storage: CredentialStore = .shared) {
            saveAccounts = { try Self.save($0, storage: storage) }
            refreshCredential = Self.refresh
            if restoreCredentials, let restored = try? Self.readAccounts(storage: storage) {
                saved = restored
            }
            selectedModel = UserDefaults.standard.string(forKey: .chatGPTModel) ?? ""
        }
        // In-memory dependencies keep refresh interleaving tests away from Keychain and the network.
        init(
            credentials: [Credential], selected: String,
            refresh: @escaping @Sendable (Credential) async throws -> Credential
        ) {
            saved = Accounts(credentials: credentials, selected: selected, disabled: [])
            saveAccounts = { _ in }
            refreshCredential = refresh
        }
        public func accounts() -> [Account] {
            saved.credentials.map {
                Account(
                    id: $0.subject, email: $0.email, enabled: !saved.disabled.contains($0.subject))
            }
        }
        public func selectAccount(_ id: String) throws {
            guard saved.credentials.contains(where: { $0.subject == id }) else { return }
            var next = saved
            next.selected = id
            try commit(next)
        }
        public func setEnabled(_ id: String, enabled: Bool) throws {
            var next = saved
            if enabled { next.disabled.remove(id) } else { next.disabled.insert(id) }
            try commit(next)
        }
        public func removeAccount(_ id: String) throws {
            var next = saved
            next.credentials.removeAll { $0.subject == id }
            next.disabled.remove(id)
            if next.selected == id { next.selected = next.credentials.first?.subject }
            try commit(next)
        }
        public func poolCredentials(model: String, roundRobin: Bool) async throws
            -> [ModelConnectionCredential]
        {
            let enabled = saved.credentials.filter { !saved.disabled.contains($0.subject) }
            let chosen =
                roundRobin
                ? enabled
                : Array(
                    (enabled.first { $0.subject == saved.selected }).map { [$0] }
                        ?? Array(enabled.prefix(1)))
            var result: [ModelConnectionCredential] = []
            for account in chosen {
                let token: String
                do { token = try await accessToken(for: account) }
                catch {
                    if !roundRobin || Task.isCancelled { throw error }
                    continue
                }
                guard saved.credentials.contains(where: { $0.subject == account.subject }),
                    !saved.disabled.contains(account.subject)
                else { continue }
                result.append(
                    .init(
                        baseURL: "https://api.openai.com/v1", model: model, style: .responses,
                        key: token, accountID: "chat:" + account.subject))
            }
            return result
        }
        public func connectedEmail() -> String? { credential?.email }
        public func model() -> String { selectedModel }
        public func selectModel(_ value: String) { selectedModel = value }
        public func inferenceSession(model: String) async throws -> ChatGPTSession {
            guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkspaceError.chatGPTModelRequired
            }
            guard let selected = credential else {
                throw WorkspaceError.chatGPTSignInRequired
            }
            let refreshed = try await refreshedCredential(selected)
            return ChatGPTSession(
                accessToken: refreshed.accessToken, model: model, expiresAt: refreshed.expires)
        }
        public func models(accountID: String? = nil) async throws -> [String] {
            try await catalog(accountID: accountID).map(\.id)
        }
        public func catalog(accountID: String? = nil, session: URLSession = .shared) async throws -> [ModelDescriptor] {
            let token: String
            if let accountID {
                guard let account = saved.credentials.first(where: { $0.subject == accountID }) else {
                    throw WorkspaceError.chatGPTAccountUnavailable
                }
                token = try await accessToken(for: account)
            } else {
                token = try await accessToken()
            }
            return try await ProxyModelProvider(
                endpoint: ProxyEndpoint(
                    baseURL: "https://api.openai.com/v1", model: "", style: .responses,
                    apiKey: token), session: session
            ).catalog()
        }
        public func signIn(
            accountID: String? = nil, openBrowser: @escaping @Sendable (URL) async throws -> Void,
            progress: @escaping @Sendable (String) async -> Void = { _ in }
        ) async throws -> String {
            guard !signingIn else {
                throw WorkspaceError.chatGPTSignInInProgress
            }
            signingIn = true
            defer { signingIn = false }
            let returning = saved.credentials.first { $0.subject == accountID }
            if accountID != nil, returning == nil { throw WorkspaceError.chatGPTAccountUnavailable }
            let defaults = UserDefaults.standard
            let host =
                defaults.string(forKey: .chatGPTHost) ?? "urn:uuid:"
                + UUID().uuidString.lowercased()
            defaults.set(host, forKey: .chatGPTHost)
            let value = try await Self.exchangeAuthorizationCode(
                clientID: returning?.clientID,
                authorize: { client in
                    try await Self.authorize(client: client, returning: returning, host: host,
                        openBrowser: openBrowser, progress: progress)
                },
                exchange: { authorization in
                    let tokens = try await Self.tokenRequest([
                        "grant_type": "authorization_code", "client_id": authorization.clientID,
                        "code": authorization.code, "code_verifier": authorization.verifier,
                        "redirect_uri": authorization.redirect.absoluteString,
                        "resource": "https://api.openai.com/v1",
                    ])
                    guard let id = tokens["id_token"] as? String,
                        let access = tokens["access_token"] as? String
                    else { throw WorkspaceError.chatGPTTokensMissing }
                    let identity = try await Self.verifyIDToken(id, client: authorization.clientID, nonce: authorization.nonce)
                    if let returning, returning.subject != identity.subject {
                        throw WorkspaceError.chatGPTAccountMismatch
                    }
                    let scopes = (tokens["scope"] as? String ?? "").split(separator: " ").map(String.init)
                    guard scopes.contains("chatgpt.tokens.use.direct") else {
                        throw WorkspaceError.chatGPTPlanUsageRequired
                    }
                    return Credential(clientID: authorization.clientID, subject: identity.subject, email: identity.email,
                        accessToken: access, refreshToken: tokens["refresh_token"] as? String, idToken: id,
                        expires: Date().addingTimeInterval(tokens["expires_in"] as? Double ?? 3600), scopes: scopes)
                },
                retrying: { await progress("The browser code was rejected. Starting a fresh approval…") })
            try Task.checkCancellation()
            var next = saved
            if let returning {
                guard let index = next.credentials.firstIndex(where: {
                    $0.subject == returning.subject && $0.clientID == returning.clientID
                }) else { throw WorkspaceError.chatGPTAccountUnavailable }
                next.credentials[index] = value
            } else {
                next.credentials.removeAll { $0.subject == value.subject }
                next.credentials.append(value)
                next.selected = value.subject
                next.disabled.remove(value.subject)
            }
            try commit(next)
            return value.email
        }

        struct AuthorizationCode: Sendable {
            let clientID, code, nonce, verifier: String
            let redirect: URL
        }

        static func exchangeAuthorizationCode<Value: Sendable>(
            clientID: String?, authorize: @Sendable (String?) async throws -> AuthorizationCode,
            exchange: @Sendable (AuthorizationCode) async throws -> Value, retrying: @Sendable () async -> Void
        ) async throws -> Value {
            let first = try await authorize(clientID)
            do {
                return try await exchange(first)
            } catch let failure as TokenEndpointFailure where failure.code == "invalid_grant" {
                try Task.checkCancellation()
                await retrying()
                let fresh = try await authorize(first.clientID)
                return try await exchange(fresh)
            }
        }

        private static func authorize(
            client savedClient: String?, returning: Credential?, host: String,
            openBrowser: @Sendable (URL) async throws -> Void, progress: @Sendable (String) async -> Void
        ) async throws -> AuthorizationCode {
            try Task.checkCancellation()
            let state = try Self.random(), nonce = try Self.random(), verifier = try Self.random()
            let callback = OAuthLoopback(state: state)
            await progress("Preparing the local sign-in callback…")
            let redirect = try await callback.start()
            let timeout = Task {
                try? await Task.sleep(for: .seconds(300))
                if !Task.isCancelled { await callback.cancel() }
            }
            defer {
                timeout.cancel()
                Task { await callback.cancel() }
            }
            var items = [
                URLQueryItem(name: "client_id", value: savedClient ?? "dynamic_agent_client"),
                URLQueryItem(name: "ext_agent_host_id", value: host),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "redirect_uri", value: redirect.absoluteString),
                URLQueryItem(
                    name: "scope",
                    value:
                        "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
                ),
                URLQueryItem(name: "resource", value: "https://api.openai.com/v1"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "nonce", value: nonce),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(
                    name: "code_challenge",
                    value: Self.base64(Data(SHA256.hash(data: Data(verifier.utf8))))),
            ]
            if savedClient == nil {
                items.append(URLQueryItem(name: "agent_name_hint", value: "Sting"))
            }
            if let returning {
                items.append(URLQueryItem(name: "id_token_hint", value: returning.idToken))
            }
            var url = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
            url.queryItems = items
            await progress("Opening ChatGPT in your browser…")
            try await openBrowser(url.url!)
            await progress(
                "Waiting for your browser approval. You can close this window to cancel.")
            let result = try await withTaskCancellationHandler {
                try await callback.wait()
            } onCancel: {
                Task { await callback.cancel() }
            }
            if result["error"] != nil {
                throw WorkspaceError.chatGPTSignInDeclined
            }
            await progress("Verifying the ChatGPT connection…")
            guard let code = result["code"], !code.isEmpty, let issuedClient = result["client_id"] ?? savedClient,
                !issuedClient.isEmpty, issuedClient != "dynamic_agent_client",
                savedClient == nil || issuedClient == savedClient
            else { throw WorkspaceError.chatGPTRegistrationIncomplete }
            try Task.checkCancellation()
            return AuthorizationCode(clientID: issuedClient, code: code, nonce: nonce,
                verifier: verifier, redirect: redirect)
        }
        private func accessToken() async throws -> String {
            guard let saved = credential else {
                throw WorkspaceError.chatGPTConnectionRequired
            }
            return try await accessToken(for: saved)
        }
        private func accessToken(for saved: Credential) async throws -> String {
            try await refreshedCredential(saved).accessToken
        }
        private func refreshedCredential(_ original: Credential) async throws -> Credential {
            if original.expires.timeIntervalSinceNow > 60 { return original }
            let task: Task<Credential, Error>, refreshID: UUID
            if let pending = refreshTasks[original.subject], pending.source == original {
                task = pending.task
                refreshID = pending.id
            } else {
                task = Task { try await refreshCredential(original) }
                refreshID = UUID()
                refreshTasks[original.subject] = (original, refreshID, task)
            }
            defer {
                if refreshTasks[original.subject]?.id == refreshID {
                    refreshTasks[original.subject] = nil
                }
            }
            let refreshed = try await task.value
            guard
                let index = saved.credentials.firstIndex(where: { $0.subject == original.subject }),
                saved.credentials[index] == original || saved.credentials[index] == refreshed
            else {
                throw WorkspaceError.chatGPTAccountChanged
            }
            if saved.credentials[index] != refreshed {
                var next = saved
                next.credentials[index] = refreshed
                try commit(next)
            }
            return refreshed
        }
        private static func refresh(_ original: Credential) async throws -> Credential {
            guard let refresh = original.refreshToken else {
                throw WorkspaceError.chatGPTReauthenticationRequired
            }
            let tokens: [String: Any]
            do {
                tokens = try await tokenRequest([
                    "grant_type": "refresh_token", "client_id": original.clientID,
                    "refresh_token": refresh, "resource": "https://api.openai.com/v1",
                ])
            } catch let failure as TokenEndpointFailure where failure.requiresReauthorization {
                throw WorkspaceError.chatGPTReauthenticationRequired
            }
            guard let access = tokens["access_token"] as? String else {
                throw WorkspaceError.chatGPTReconnectRequired
            }
            var next = original
            next.accessToken = access
            next.refreshToken = tokens["refresh_token"] as? String ?? refresh
            next.expires = Date().addingTimeInterval(tokens["expires_in"] as? Double ?? 3600)
            return next
        }
        public nonisolated var supportsTools: Bool { true }
        public nonisolated func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<
            ModelEvent, Error
        > { stream(ModelRequest(messages: messages)) }
        public nonisolated func stream(_ request: ModelRequest) -> AsyncThrowingStream<
            ModelEvent, Error
        > {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let token = try await accessToken(), model = await selectedModel
                        let provider = ProxyModelProvider(
                            endpoint: ProxyEndpoint(
                                baseURL: "https://api.openai.com/v1", model: model,
                                style: .responses, apiKey: token))
                        for try await event in provider.stream(request) {
                            continuation.yield(event)
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { @Sendable _ in task.cancel() }
            }
        }
        struct TokenEndpointFailure: LocalizedError {
            let status: Int
            let code: String?
            private static let expiredGrants: Set<String> = [
                "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                "refresh_token_invalidated", "refresh_token_reused",
            ]

            init(status: Int, data: Data) {
                self.status = status
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let error = body?["error"]
                let received = error as? String ?? (error as? [String: Any])?["code"] as? String
                // OAuth response descriptions may contain account or request data.
                code = received.flatMap { value in
                    Self.expiredGrants.contains(value) || value == "invalid_client" ? value : nil
                }
            }

            var requiresReauthorization: Bool {
                code.map(Self.expiredGrants.contains) ?? false
            }

            var errorDescription: String? {
                let detail = code.map { " (HTTP \(status), \($0))" } ?? " (HTTP \(status))"
                switch code {
                case "invalid_grant": return "ChatGPT rejected the browser code\(detail). Start sign-in again."
                case "invalid_client": return "ChatGPT rejected this app registration\(detail). Reconnect it through Add account."
                default: return "ChatGPT token exchange failed\(detail). Try signing in again."
                }
            }
        }

        private static func tokenRequest(_ fields: [String: String]) async throws -> sending [String: Any] {
            var request = URLRequest(
                url: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!)
            request.httpMethod = "POST"
            request.setValue(
                "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var components = URLComponents()
            components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = components.percentEncodedQuery?.replacingOccurrences(
                of: "+", with: "%2B"
            ).data(using: .utf8)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WorkspaceError.chatGPTTokenExchangeFailed
            }
            guard (200..<300).contains(http.statusCode) else {
                throw TokenEndpointFailure(status: http.statusCode, data: data)
            }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw WorkspaceError.chatGPTTokenExchangeFailed
            }
            return json
        }
        private static func verifyIDToken(_ token: String, client: String, nonce: String)
            async throws -> (subject: String, email: String)
        {
            let parts = token.split(separator: ".").map(String.init)
            guard parts.count == 3, let headerData = decode(parts[0]),
                let payloadData = decode(parts[1]), let signature = decode(parts[2]),
                let header = try JSONSerialization.jsonObject(with: headerData) as? [String: Any],
                header["alg"] as? String == "RS256",
                let kid = header["kid"] as? String,
                let claims = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any]
            else { throw WorkspaceError.invalidChatGPTIdentityToken }
            let (metadataData, _) = try await URLSession.shared.data(
                from: URL(string: "https://auth.openai.com/.well-known/openid-configuration")!)
            guard
                let metadata = try JSONSerialization.jsonObject(with: metadataData)
                    as? [String: Any],
                let jwks = metadata["jwks_uri"] as? String, let url = URL(string: jwks),
                url.scheme == "https", url.host == "auth.openai.com"
            else { throw WorkspaceError.invalidSigningKeyLocation }
            let (keysData, _) = try await URLSession.shared.data(from: url)
            guard let keys = try JSONSerialization.jsonObject(with: keysData) as? [String: Any],
                let list = keys["keys"] as? [[String: Any]],
                let key = list.first(where: {
                    $0["kid"] as? String == kid && $0["kty"] as? String == "RSA"
                }),
                let n = key["n"] as? String, let e = key["e"] as? String, let modulus = decode(n),
                let exponent = decode(e)
            else { throw WorkspaceError.chatGPTSigningKeyMissing }
            let der = asn1(0x30, asn1Integer(modulus) + asn1Integer(exponent))
            let attrs =
                [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
                as CFDictionary
            guard let publicKey = SecKeyCreateWithData(der as CFData, attrs, nil),
                SecKeyVerifySignature(
                    publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                    Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil)
            else { throw WorkspaceError.invalidChatGPTSignature }
            let audiences = (claims["aud"] as? [String]) ?? [claims["aud"] as? String ?? ""]
            guard claims["iss"] as? String == "https://auth.openai.com", audiences.contains(client),
                claims["nonce"] as? String == nonce,
                let expires = claims["exp"] as? Double, expires > Date().timeIntervalSince1970,
                let subject = claims["sub"] as? String
            else { throw WorkspaceError.invalidChatGPTIdentityClaims }
            return (subject, claims["email"] as? String ?? "ChatGPT account")
        }
        private static func asn1Integer(_ data: Data) -> Data {
            asn1(0x02, (data.first ?? 0) > 127 ? Data([0]) + data : data)
        }
        private static func asn1(_ tag: UInt8, _ data: Data) -> Data {
            var length: [UInt8] = []
            var n = data.count
            if n < 128 {
                length = [UInt8(n)]
            } else {
                while n > 0 {
                    length.insert(UInt8(n & 255), at: 0)
                    n >>= 8
                }
                length.insert(0x80 | UInt8(length.count), at: 0)
            }
            return Data([tag] + length) + data
        }
        private static func base64(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        private static func decode(_ text: String) -> Data? {
            let value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
                of: "_", with: "/")
            return Data(
                base64Encoded: value + String(repeating: "=", count: (4 - value.count % 4) % 4))
        }
        private static func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw WorkspaceError.signInChallengeFailed
            }
            return base64(Data(bytes))
        }
        public func requireIdleCredentialStorage() throws {
            guard refreshTasks.isEmpty, !signingIn else {
                throw WorkspaceError.accountOperationInProgress
            }
        }
        public func reloadCredentials(storage: CredentialStore = .shared) throws {
            guard refreshTasks.isEmpty, !signingIn else {
                throw WorkspaceError.accountOperationInProgress
            }
            saved =
                try Self.readAccounts(storage: storage)
                ?? Accounts(credentials: [], selected: nil, disabled: [])
        }
        private static func readAccounts(storage: CredentialStore) throws -> Accounts? {
            guard
                let data = try storage.load(service: "run.lambda.sting.chatgpt", account: "active"),
                !data.isEmpty
            else { return nil }
            if let accounts = try? JSONDecoder().decode(Accounts.self, from: data) {
                return accounts
            }
            let legacy = try JSONDecoder().decode(Credential.self, from: data)
            return Accounts(credentials: [legacy], selected: legacy.subject, disabled: [])
        }
        private static func save(_ value: Accounts, storage: CredentialStore) throws {
            try storage.save(
                JSONEncoder().encode(value), service: "run.lambda.sting.chatgpt", account: "active")
        }
    }
#endif
