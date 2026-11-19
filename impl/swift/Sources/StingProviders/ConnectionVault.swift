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
        public struct State: Codable, Sendable, Equatable {
            public var entries: [Entry] = []
            public var selected: String = BuiltinProvider.unconfigured.rawValue
            public var chatGPTModel: String?
            public var roundRobin: Bool?
            public var preferredAccounts: [String: String]?
            public var routing: ConnectionRouting?
            public var accountOrder: [String]?
            public var defaults: [ConnectionRole.RawValue: ConnectionSelection]?
            public init() {}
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
