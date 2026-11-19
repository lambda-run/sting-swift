#if os(macOS)
    import StingProviders
#endif
import Foundation
import Network
import Security
import StingProtocol

public struct LinkEndpoint: Codable, Sendable, Equatable, Hashable {
    public let host: String
    public let port: UInt16
    public init(host: String, port: UInt16) throws {
        guard !host.isEmpty, host.utf8.count <= 255, port > 0,
            host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            !host.contains(where: { "/?#@".contains($0) })
        else {
            throw WorkspaceError.invalid("Invalid connection address.")
        }
        self.host = host
        self.port = port
    }
    var endpoint: NWEndpoint {
        .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
    }
}

public struct LinkPairing: Codable, Sendable, Equatable {
    public static let serviceType = "_sting-link._tcp"
    public let name: String
    public let key: Data
    public let host: String?
    public let port: UInt16?
    public let endpoints: [LinkEndpoint]
    public init(
        name: String, key: Data, host: String? = nil, port: UInt16? = nil,
        endpoints: [LinkEndpoint] = []
    ) throws {
        guard !name.isEmpty, name.utf8.count <= 80, key.count == 32,
            (host == nil && port == nil) || (host?.isEmpty == false && port != nil && port != 0)
        else {
            throw WorkspaceError.invalid("Invalid Sting pairing details.")
        }
        guard endpoints.count <= 8 else {
            throw WorkspaceError.invalid("Too many connection addresses.")
        }
        for endpoint in endpoints { _ = try LinkEndpoint(host: endpoint.host, port: endpoint.port) }
        self.name = name
        self.key = key
        self.host = host
        self.port = port
        self.endpoints = Array(Set(endpoints)).sorted { ($0.host, $0.port) < ($1.host, $1.port) }
    }
    private enum CodingKeys: String, CodingKey { case name, key, host, port, endpoints }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: values.decode(String.self, forKey: .name),
            key: values.decode(Data.self, forKey: .key),
            host: values.decodeIfPresent(String.self, forKey: .host),
            port: values.decodeIfPresent(UInt16.self, forKey: .port),
            endpoints: values.decodeIfPresent([LinkEndpoint].self, forKey: .endpoints) ?? [])
    }
    public static func fresh(name: String) throws -> Self {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw WorkspaceError.invalid("Could not generate a pairing key.")
        }
        return try Self(name: name, key: Data(bytes))
    }
    public init(url: URL) throws {
        guard url.scheme == "sting-link", url.host == "pair",
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else {
            throw WorkspaceError.invalid("Scan or paste a Sting pairing link from your Mac.")
        }
        let grouped = Dictionary(grouping: items, by: \.name)
        guard grouped.values.allSatisfy({ $0.count == 1 }), grouped["v"]?.first?.value == "1",
            let name = grouped["name"]?.first?.value, let raw = grouped["key"]?.first?.value,
            let key = Data(base64Encoded: raw)
        else { throw WorkspaceError.invalid("Invalid Sting pairing link.") }
        var routes: [LinkEndpoint] = []
        if let raw = grouped["routes"]?.first?.value {
            guard let data = Data(base64Encoded: raw) else {
                throw WorkspaceError.invalid("Invalid connection addresses.")
            }
            routes = try JSONDecoder().decode([LinkEndpoint].self, from: data)
        }
        try self.init(
            name: name, key: key, host: grouped["host"]?.first?.value,
            port: grouped["port"]?.first?.value.flatMap(UInt16.init), endpoints: routes)
    }
    /// This URL is a credential. Show it only in the pairing UI; never log it.
    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "sting-link"
        parts.host = "pair"
        parts.queryItems = [
            .init(name: "v", value: "1"), .init(name: "name", value: name),
            .init(name: "key", value: key.base64EncodedString()),
        ]
        if let host, let port {
            parts.queryItems! += [
                .init(name: "host", value: host), .init(name: "port", value: String(port)),
            ]
        }
        if !endpoints.isEmpty, let data = try? JSONEncoder().encode(endpoints) {
            parts.queryItems!.append(.init(name: "routes", value: data.base64EncodedString()))
        }
        return parts.url!
    }
    var endpoint: NWEndpoint {
        if let host, let port {
            return .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        }
        return .service(name: name, type: Self.serviceType, domain: "local.", interface: nil)
    }
    public func withEndpoints(_ endpoints: [LinkEndpoint]) throws -> Self {
        try Self(name: name, key: key, host: host, port: port, endpoints: endpoints)
    }
    var connectionEndpoints: [NWEndpoint] {
        var values = [endpoint]
        for route in endpoints where !values.contains(route.endpoint) {
            values.append(route.endpoint)
        }
        return values
    }
    var parameters: NWParameters {
        let tls = NWProtocolTLS.Options()
        // Authenticate both peers using the random pairing key; require AEAD encryption.
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(
            tls.securityProtocolOptions,
            tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let identity = Data(("sting-link-v1:" + name).utf8)
        key.withUnsafeBytes { keyBytes in
            identity.withUnsafeBytes { idBytes in
                sec_protocol_options_add_pre_shared_key(
                    tls.securityProtocolOptions,
                    DispatchData(bytes: keyBytes) as __DispatchData,
                    DispatchData(bytes: idBytes) as __DispatchData)
            }
        }
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = true
        return parameters
    }
}

public struct LinkHostInfo: Codable, Sendable, Equatable {
    public var name: String
    public var model: String
    public var canSend: Bool
    public var theme: String?
    public init(name: String, model: String, canSend: Bool, theme: String? = nil) {
        self.name = name
        self.model = model
        self.canSend = canSend
        self.theme = theme
    }
}
public struct LinkReply: Codable, Sendable {
    public let reply: WireReply
    public let host: LinkHostInfo
    public let endpoints: [LinkEndpoint]?
    public init(reply: WireReply, host: LinkHostInfo, endpoints: [LinkEndpoint]? = nil) {
        self.reply = reply
        self.host = host
        self.endpoints = endpoints
    }
}

/// Account names are immutable; Keychain serializes the individual storage operations.
struct PairingKeychainRecord<Value: Codable & Sendable>: Sendable {
    let service: String
    let account: String
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
    func load() throws -> Value? {
        #if os(macOS)
            guard let data = try CredentialStore.shared.load(service: service, account: account),
                !data.isEmpty
            else { return nil }
            return try JSONDecoder().decode(Value.self, from: data)
        #else
            var query = query
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else {
                throw WorkspaceError.invalid("Could not read saved pairing from Keychain.")
            }
            return try JSONDecoder().decode(Value.self, from: data)
        #endif
    }
    func save(_ value: Value) throws {
        let data = try JSONEncoder().encode(value)
        #if os(macOS)
            try CredentialStore.shared.save(data, service: service, account: account)
        #else
            var status = SecItemUpdate(
                query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else {
                throw WorkspaceError.invalid("Could not save pairing in Keychain.")
            }
        #endif
    }
    func remove() throws {
        #if os(macOS)
            try CredentialStore.shared.save(nil, service: service, account: account)
        #else
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw WorkspaceError.invalid("Could not remove saved pairing.")
            }
        #endif
    }
}

public actor LinkPairingStore {
    private let record = PairingKeychainRecord<LinkPairing>(
        service: "run.lambda.sting.mobile-pairing", account: "mac")
    public init() {}
    public func load() throws -> LinkPairing? { try record.load() }
    public func save(_ pairing: LinkPairing) throws { try record.save(pairing) }
    public func refreshEndpoints(_ pairing: LinkPairing) throws {
        guard let current = try record.load(), current.name == pairing.name,
            current.key == pairing.key
        else { return }
        try record.save(current.withEndpoints(pairing.endpoints))
    }
    public func remove() throws { try record.remove() }
}
