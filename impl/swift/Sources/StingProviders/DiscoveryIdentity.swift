import Foundation
#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// Persisted discovery namespaces and hashing live here; titles are never identities.
public enum DiscoveryIdentity {
    private static let namespaceSeparator = ":"
    private static let componentSeparator = "\0"
    private static let digestBytes = 12
    private static let hexFormat = "%02x"

    private enum Namespace: String {
        case file, filesystem, ssh
        case remoteFile = "remote-file"
        var prefix: String { rawValue + DiscoveryIdentity.namespaceSeparator }
    }

    public static func file(_ path: String) -> String { Namespace.file.prefix + digest(path) }
    public static func filesystemRoot(_ path: String) -> String {
        Namespace.filesystem.prefix + file(path)
    }
    /// Each explicit folder reference has independent child identities.
    public static func folderReference() -> String {
        Namespace.filesystem.prefix + UUID().uuidString
    }
    public static func localChild(parentID: String, path: String) -> String {
        guard isFilesystem(parentID) else { return file(path) }
        return Namespace.filesystem.prefix + file(parentID + componentSeparator + path)
    }
    public static func ssh(_ alias: String) -> String { Namespace.ssh.prefix + alias }
    public static func remoteFile(machineID: String, parentID: String, path: String) -> String {
        Namespace.remoteFile.prefix
            + digest(machineID + componentSeparator + parentID + componentSeparator + path)
    }
    public static func isFilesystem(_ id: String) -> Bool {
        id.hasPrefix(Namespace.filesystem.prefix)
    }
    public static func isFile(_ id: String) -> Bool { id.hasPrefix(Namespace.file.prefix) }
    public static func isSSH(_ id: String) -> Bool { id.hasPrefix(Namespace.ssh.prefix) }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).prefix(digestBytes).map {
            String(format: hexFormat, $0)
        }.joined()
    }
}
