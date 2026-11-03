import Foundation
import Security
import StingProtocol

/// Credentials and endpoint configuration stay outside resource snapshots and exports.
public actor ConnectionVault {
    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        public var baseURL: String
        public var model: String
        public var style: ProxyStyle
        public var key: String
        public init(name:String,endpoint:ProxyEndpoint) {
            self.name=name; baseURL=endpoint.baseURL; model=endpoint.model; style=endpoint.style; key=endpoint.apiKey
        }
        public var endpoint:ProxyEndpoint { .init(baseURL:baseURL,model:model,style:style,apiKey:key) }
    }
    public struct State: Codable, Sendable, Equatable {
        public var entries:[Entry]=[]
        public var selected:String=BuiltinProvider.unconfigured.rawValue
        public var chatGPTModel:String?
        public init() {}
        public mutating func upsert(_ entry:Entry) {
            entries.removeAll { $0.name==entry.name }; entries.append(entry); selected=entry.name
        }
    }
    private let service:String
    public init(service:String="run.lambda.sting.connections") { self.service=service }
    private var query:[String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:"active"] }
    public func load() throws -> State {
        var query=query; query[kSecReturnData as String]=true
        var result:CFTypeRef?
        let status=SecItemCopyMatching(query as CFDictionary,&result)
        if status==errSecItemNotFound { return State() }
        guard status==errSecSuccess,let data=result as? Data else { throw WorkspaceError.invalid("Could not read saved connections from Keychain (\(status)).") }
        return try JSONDecoder().decode(State.self,from:data)
    }
    public func save(_ state:State) throws {
        let data=try JSONEncoder().encode(state)
        var status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status==errSecItemNotFound {
            var item=query; item[kSecValueData as String]=data
            item[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status=SecItemAdd(item as CFDictionary,nil)
        }
        guard status==errSecSuccess else { throw WorkspaceError.invalid("Could not save the connection in Keychain (\(status)).") }
    }
}
