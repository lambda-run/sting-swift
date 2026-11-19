#if os(macOS)
    import Foundation
    import Security
    import Darwin
    import StingProtocol

    /// One cached credential document per process. Neither snapshots nor exports contain this data.
    public final class CredentialStore: @unchecked Sendable {
        public enum Mode: String, Codable, Sendable, CaseIterable {
            case keychain, localJSON
            public var title: String { self == .keychain ? "Keychain" : "Local JSON" }
        }
        public static let shared = CredentialStore(
            directory: FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
                    "Sting"))

        private struct Document: Codable { var records: [String: Data] = [:] }
        private struct Preference: Codable { var mode: Mode }
        private let lock = NSLock()
        private var directory: URL
        private var cached: Document?
        private var selectedMode: Mode?
        private var checkedLegacy: Set<String> = []
        private static let service = "run.lambda.sting.credentials"

        public init(directory: URL) { self.directory = directory }
        public func configure(directory: URL) {
            lock.withLock {
                self.directory = directory
                cached = nil
                selectedMode = nil
                checkedLegacy = []
            }
        }
        public var mode: Mode { lock.withLock { preference() ?? .keychain } }
        public var hasChosenMode: Bool { lock.withLock { preference() != nil } }
        public var fileURL: URL {
            lock.withLock { directory.appendingPathComponent("credentials.json") }
        }

        private func preference() -> Mode? {
            if let selectedMode { return selectedMode }
            let file = directory.appendingPathComponent("credential-storage.json")
            guard let data = try? PrivateStorage.readIfPresent(file),
                let saved = try? JSONDecoder().decode(Preference.self, from: data)
            else { return nil }
            selectedMode = saved.mode
            return saved.mode
        }
        private static func key(_ service: String, _ account: String) -> String {
            service + ":" + account
        }
        private static func query(service: String, account: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
        }
        private static func readKeychain(service: String, account: String) throws -> Data? {
            var query = query(service: service, account: account)
            query[kSecReturnData as String] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &value)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = value as? Data else {
                throw WorkspaceError.invalid(
                    "Could not unlock credential storage (Keychain status \(status)).")
            }
            return data
        }
        private func read(_ mode: Mode) throws -> Document {
            let data =
                try mode == .localJSON
                ? PrivateStorage.readIfPresent(directory.appendingPathComponent("credentials.json"))
                : Self.readKeychain(service: Self.service, account: "active")
            return try data.map { try JSONDecoder().decode(Document.self, from: $0) } ?? Document()
        }
        private func document() throws -> Document {
            if (preference() ?? .keychain) == .keychain, let cached { return cached }
            let document = try read(preference() ?? .keychain)
            cached = document
            return document
        }
        private func write(_ document: Document, mode: Mode) throws {
            let data = try JSONEncoder().encode(document)
            if mode == .localJSON {
                try PrivateStorage.write(
                    data, to: directory.appendingPathComponent("credentials.json"))
                return
            }
            let query = Self.query(service: Self.service, account: "active")
            var status = SecItemUpdate(
                query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                item[kSecAttrAccessible as String] =
                    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else {
                throw WorkspaceError.invalid(
                    "Could not save credential storage (Keychain status \(status)).")
            }
        }
        public func load(service: String, account: String) throws -> Data? {
            try lock.withLock {
                var document = try document()
                let key = Self.key(service, account)
                if let value = document.records[key] { return value.isEmpty ? nil : value }
                if checkedLegacy.contains(key) { return nil }
                // Legacy migration is never attempted in local-file mode: startup must not prompt.
                guard (preference() ?? .keychain) == .keychain else { return nil }
                let legacy = try Self.readKeychain(service: service, account: account)
                checkedLegacy.insert(key)
                guard let legacy else { return nil }
                document.records[key] = legacy
                try write(document, mode: .keychain)
                cached = document
                return legacy
            }
        }
        public func save(_ data: Data?, service: String, account: String) throws {
            try lock.withLock {
                let fileLock = try acquireFileLock()
                defer {
                    if let fileLock {
                        flock(fileLock, LOCK_UN)
                        close(fileLock)
                    }
                }
                var document = try document()
                let key = Self.key(service, account)
                if document.records[key] == (data ?? Data()) { return }
                if let data { document.records[key] = data } else { document.records[key] = Data() }  // Tombstone prevents legacy credentials reappearing.
                try write(document, mode: preference() ?? .keychain)
                cached = document
            }
        }
        private func acquireFileLock() throws -> Int32? {
            guard (preference() ?? .keychain) == .localJSON else { return nil }
            try PrivateStorage.prepareDirectory(directory)
            let path = directory.appendingPathComponent("credentials.lock").path
            let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw POSIXError(.EACCES) }
            guard flock(fd, LOCK_EX) == 0 else {
                close(fd)
                throw POSIXError(.EIO)
            }
            return fd
        }

        /// Explicit storage choice. The first local-file choice never accesses Keychain.
        /// Subsequent changes copy the active store and retain the old store as recovery.
        public func select(_ mode: Mode) throws {
            try lock.withLock {
                let previous = preference()
                if previous == mode { return }
                var destination = try read(mode)
                if previous != nil {
                    for (key, value) in try document().records { destination.records[key] = value }
                }
                try write(destination, mode: mode)
                try PrivateStorage.write(
                    JSONEncoder().encode(Preference(mode: mode)),
                    to: directory.appendingPathComponent("credential-storage.json"))
                selectedMode = mode
                cached = destination
            }
        }
        /// User-triggered only. Import all known legacy records in one pass per service.
        public func importKeychain() throws {
            try lock.withLock {
                let fileLock = try acquireFileLock()
                defer {
                    if let fileLock {
                        flock(fileLock, LOCK_UN)
                        close(fileLock)
                    }
                }
                var destination = try document()
                let aggregate = try read(.keychain)
                for (key, value) in aggregate.records where destination.records[key] == nil {
                    destination.records[key] = value
                }
                for service in [
                    "run.lambda.sting.connections", "run.lambda.sting.chatgpt",
                    "run.lambda.sting.host-pairing", "run.lambda.sting.mobile-pairing",
                ] {
                    var query: [String: Any] = [
                        kSecClass as String: kSecClassGenericPassword,
                        kSecAttrService as String: service,
                        kSecMatchLimit as String: kSecMatchLimitAll,
                        kSecReturnAttributes as String: true, kSecReturnData as String: true,
                    ]
                    query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIAllow
                    var value: CFTypeRef?
                    let status = SecItemCopyMatching(query as CFDictionary, &value)
                    if status == errSecItemNotFound { continue }
                    guard status == errSecSuccess, let rows = value as? [[String: Any]] else {
                        throw WorkspaceError.invalid(
                            "Could not import old Keychain credentials (status \(status)).")
                    }
                    for row in rows {
                        guard let account = row[kSecAttrAccount as String] as? String,
                            let data = row[kSecValueData as String] as? Data
                        else { continue }
                        let key = Self.key(service, account)
                        if destination.records[key] == nil { destination.records[key] = data }
                    }
                }
                try write(destination, mode: preference() ?? .keychain)
                cached = destination
            }
        }
    }
#endif
