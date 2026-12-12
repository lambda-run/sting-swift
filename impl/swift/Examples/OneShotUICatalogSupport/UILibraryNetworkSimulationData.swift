/// Geometry read back from a completed Metal step. All positions are in world space.
public struct UILibraryNetworkSimulationSnapshot: Sendable {
    public let count: Int
    public let seed: UInt64
    public let neighborhoods: [SIMD4<Float>]
    public let communities: [SIMD4<Float>]
    public let detail: [Int: [SIMD2<Float>]]

    public init(count: Int, seed: UInt64, neighborhoods: [SIMD4<Float>],
                communities: [SIMD4<Float>], detail: [Int: [SIMD2<Float>]]) {
        self.count = count
        self.seed = seed
        self.neighborhoods = neighborhoods
        self.communities = communities
        self.detail = detail
    }
}

/// The same leaf and bridge links used by the renderer, flattened for GPU gathers.
public struct UILibraryNetworkSimulationData: Sendable {
    public struct Link: Sendable {
        public let node: UInt32
        public let restLength: Float
    }

    public let homes: [SIMD2<Float>]
    public let offsets: [UInt32]
    public let links: [Link]
}

public struct UILibraryNetworkDrag: Sendable, Equatable {
    public enum Target: Sendable, Equatable {
        case node(Int)
        case neighborhood(Int)
        case community(Int)

        var capacity: Int {
            switch self {
            case .node: 1
            case .neighborhood: UILibraryNetworkStress.neighborhoodSize
            case .community: UILibraryNetworkStress.communitySize
            }
        }

        var firstNode: Int {
            switch self {
            case .node(let id), .neighborhood(let id), .community(let id): id * capacity
            }
        }
    }

    public let token: UInt64
    public let target: Target
    public var isGroup: Bool { target.capacity > 1 }
    public let origin: SIMD2<Double>
    public let position: SIMD2<Double>
    public let pinned: Bool
}
