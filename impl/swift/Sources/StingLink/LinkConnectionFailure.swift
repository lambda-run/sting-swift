import Foundation
import Network

/// Keep actionable transport errors instead of collapsing every failure into a timeout.
public struct LinkConnectionFailure: Error, LocalizedError, Sendable {
    public enum Kind: Int, Sendable {
        case unavailable = 0
        case timeout = 1
        case authentication = 2
        case permission = 3
    }
    public let kind: Kind
    public let detail: String
    public var errorDescription: String? { detail }
    public static func network(_ error: NWError, path: NWPath? = nil) -> Self {
        if path?.unsatisfiedReason == .localNetworkDenied {
            return .init(
                kind: .permission,
                detail:
                    "Local Network access is disabled for Sting. Enable it in Settings, then try again."
            )
        }
        switch error {
        case .dns(let code) where code == -65570:
            return .init(
                kind: .permission,
                detail:
                    "Local discovery was blocked by network policy. Check Sting’s Local Network access in Settings. If it is already on, check whether your VPN allows local connections."
            )
        case .tls:
            return .init(
                kind: .authentication,
                detail:
                    "The encrypted connection was rejected. Pair with the code currently shown on your Mac."
            )
        default:
            return .init(
                kind: .unavailable,
                detail:
                    "The paired Mac is not reachable on this network. Check Wi-Fi and whether your VPN allows local connections. (\(error))"
            )
        }
    }
    static let timedOut = Self(
        kind: .timeout,
        detail:
            "Sting could not reach the paired Mac through local discovery or its saved addresses. Keep the Mac awake with Sting sharing on, allow Local Network access, and check that both devices have a route to each other. Internet-only access requires a remote connection service."
    )
}
