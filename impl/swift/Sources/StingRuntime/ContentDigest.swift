import Foundation
#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

enum ContentDigest {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
