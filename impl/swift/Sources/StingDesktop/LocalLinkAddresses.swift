import Foundation
import Darwin
import StingLink

/// Authenticated pairing carries direct addresses as a fallback when a VPN or
/// router filters Bonjour. All routes keep the same TLS authentication key.
enum LocalLinkAddresses {
    static func endpoints(port: UInt16) -> [LinkEndpoint] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var current = head, hosts = Set<String>()
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                let address = entry.pointee.ifa_addr,
                [UInt8(AF_INET), UInt8(AF_INET6)].contains(address.pointee.sa_family)
            else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(
                    address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                    nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let host = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            guard !host.hasPrefix("fe80:"), !host.contains("%"), host != "::1" else { continue }
            hosts.insert(host)
        }
        return hosts.sorted().prefix(8).compactMap { try? LinkEndpoint(host: $0, port: port) }
    }
}
