#if os(macOS)
    import Foundation
    import StingProtocol

    /// Credentials and endpoint configuration stay outside resource snapshots and exports.
    public actor ConnectionVault {
        public struct Entry: Codable, Sendable, Equatable {
            public var name: String
            public var accountID: String?
            public var label: String?
            public var enabled: Bool?
            public var id: String { accountID ?? name }
            public var baseURL: String
            public var model: String
            public var style: ProxyStyle
            public var key: String
            public var authentication: ModelAuthentication?
            public init(name: String, endpoint: ProxyEndpoint) {
                self.name = name
                baseURL = endpoint.baseURL
                model = endpoint.model
                style = endpoint.style
                key = endpoint.apiKey
                authentication = endpoint.authentication
            }
            public var endpoint: ProxyEndpoint {
                .init(
                    baseURL: baseURL, model: model, style: style, apiKey: key,
                    authentication: authentication ?? .apiKey)
            }
        }
        public struct GeneralModel: Equatable, Sendable {
            public let provider: String
            public let selection: ConnectionSelection
            public let requestProvider: String
        }
        public struct State: Codable, Sendable, Equatable {
            public var entries: [Entry] = []
            public var selected: String = BuiltinProvider.unconfigured.rawValue
            public var chatGPTModel: String?
            public var roundRobin: Bool?
            public var preferredAccounts: [String: String]?
            public var routing: ConnectionRouting?
            public var accountOrder: [String]?
            public var defaults: [ConnectionRole.RawValue: ConnectionSelection]?
            public var taskVMKeys: [String: String]?
            public init() {}
            /// Resolve both Settings and outgoing requests from the same enabled account.
            public func generalModel(enabledChatIDs: [String]) -> GeneralModel? {
                let chat = BuiltinProvider.chatGPTPlan.rawValue
                let enabled = entries.filter { $0.enabled ?? true }
                var accounts = enabled.map { (provider: $0.name, selection: ConnectionSelection(
                    accountID: "api:" + $0.id, model: $0.model)) }
                if let chatGPTModel, !chatGPTModel.isEmpty {
                    accounts += enabledChatIDs.map { (chat, ConnectionSelection(
                        accountID: "chat:" + $0, model: chatGPTModel)) }
                }
                if let choice = defaults?[ConnectionRole.general.rawValue],
                    let account = accounts.first(where: { $0.selection.accountID == choice.accountID }) {
                    return GeneralModel(provider: account.provider, selection: choice,
                        requestProvider: ConnectionRole.general.routingID)
                }
                let preferred = preferredAccounts?[selected].map { "api:" + $0 }
                guard let account = accounts.first(where: { $0.provider == selected && $0.selection.accountID == preferred })
                    ?? accounts.first(where: { $0.provider == selected }) ?? accounts.first else { return nil }
                let rotate = routing.map { $0 == .roundRobin } ?? (roundRobin ?? false)
                let namedRoute = rotate || account.provider == LocalModel.route
                return GeneralModel(provider: account.provider, selection: account.selection,
                    requestProvider: namedRoute ? account.provider : ConnectionRole.general.routingID)
            }
            public func credentials(for role: ConnectionRole, from ordered: [ModelConnectionCredential],
                general: ConnectionSelection?, routing: ConnectionRouting) -> [ModelConnectionCredential] {
                let choice = role == .general ? general : defaults?[role.rawValue] ?? general
                var pool = ordered
                if let choice, let index = pool.firstIndex(where: { $0.accountID == choice.accountID }) {
                    var account = pool.remove(at: index)
                    account.model = choice.model
                    pool.insert(account, at: routing == .priority ? index : 0)
                }
                if role == .decision, let choice, choice.model == GeminiDecisionClient.modelID {
                    pool = pool.filter { $0.accountID == choice.accountID }
                }
                if routing == .roundRobin, let first = pool.first {
                    pool = pool.filter { $0.baseURL == first.baseURL && $0.style == first.style }
                }
                return pool.map { credential in
                    var credential = credential
                    credential.routing = routing
                    return credential
                }
            }
            public mutating func upsert(_ entry: Entry) {
                entries.removeAll { $0.id == entry.id }
                entries.append(entry)
                selected = entry.name
            }
        }
        private let service: String
        private let storage: CredentialStore
        public init(
            service: String = "run.lambda.sting.connections", storage: CredentialStore = .shared
        ) {
            self.service = service
            self.storage = storage
        }
        public func load() throws -> State {
            guard let data = try storage.load(service: service, account: "active"), !data.isEmpty
            else { return State() }
            return try JSONDecoder().decode(State.self, from: data)
        }
        public func save(_ state: State) throws {
            try storage.save(JSONEncoder().encode(state), service: service, account: "active")
        }
    }
#endif
