#if canImport(Metal)
import Foundation
import Metal

@MainActor
public final class UILibraryNetworkMetal {
    public struct Frame: Sendable {
        public let geometry: UILibraryNetworkSimulationSnapshot
        public let gpuSeconds: Double
    }

    public enum Failure: Error {
        case unavailable, allocation, encoding, commandFailed
    }

    public final class Kernels: @unchecked Sendable {
        fileprivate let device: any MTLDevice
        fileprivate let queue: any MTLCommandQueue
        fileprivate let initialize, edit, step, bounds, gather: any MTLComputePipelineState

        public init() throws {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
            else { throw Failure.unavailable }
            self.device = device
            self.queue = queue
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            func pipeline(_ name: String) throws -> any MTLComputePipelineState {
                guard let function = library.makeFunction(name: name) else { throw Failure.unavailable }
                return try device.makeComputePipelineState(function: function)
            }
            initialize = try pipeline("graphInitialize")
            edit = try pipeline("graphEdit")
            step = try pipeline("graphStep")
            bounds = try pipeline("graphBounds")
            gather = try pipeline("graphGather")
        }

        private static let shader = """
        #include <metal_stdlib>
        using namespace metal;

        struct Link { uint node; float restLength; };
        struct Edit { float2 change; uint first; uint count; uint translate; };

        kernel void graphInitialize(device float4 *states [[buffer(0)]],
                                    device const float2 *homes [[buffer(1)]],
                                    uint id [[thread_position_in_grid]]) {
            states[id] = float4(homes[id], 0, 0);
        }

        kernel void graphEdit(device float4 *states [[buffer(0)]],
                              device float2 *shifts [[buffer(1)]],
                              constant Edit &edit [[buffer(2)]],
                              uint lane [[thread_position_in_grid]]) {
            if (lane >= edit.count) return;
            uint id = edit.first + lane;
            if (edit.translate) {
                states[id] = float4(states[id].xy + edit.change, 0, 0);
                if ((id & 31u) == 0) shifts[id / 32] += edit.change;
            } else {
                states[id] = float4(edit.change, 0, 0);
            }
        }

        kernel void graphStep(device const float4 *front [[buffer(0)]],
                              device float4 *back [[buffer(1)]],
                              device const float2 *homes [[buffer(2)]],
                              device const float2 *shifts [[buffer(3)]],
                              device const uint *offsets [[buffer(4)]],
                              device const Link *links [[buffer(5)]],
                              constant uint3 &params [[buffer(6)]],
                              uint id [[thread_position_in_grid]],
                              uint lane [[thread_index_in_threadgroup]]) {
            threadgroup float2 localPositions[128];
            uint count = params.x;
            float4 body = id < count ? front[id] : float4(0);
            localPositions[lane] = body.xy;
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (id >= count) return;
            if (id >= params.y && id - params.y < params.z) {
                back[id] = body;
                return;
            }

            float2 force = float2(0);
            for (uint i = offsets[id]; i < offsets[id + 1]; ++i) {
                Link link = links[i];
                float2 delta = front[link.node].xy - body.xy;
                float distance = max(length(delta), 0.001f);
                force += delta * (clamp(distance - link.restLength, -48.0f, 48.0f) * 0.15f / distance);
            }
            uint start = lane & ~31u;
            uint limit = start + min(32u, count - (id & ~31u));
            for (uint i = start; i < limit; ++i) {
                if (i == lane) continue;
                float2 delta = body.xy - localPositions[i];
                float square = dot(delta, delta);
                if (square >= 43.0f * 43.0f) continue;
                if (square < 0.000001f) delta = float2(lane < i ? -0.001f : 0.001f, 0);
                float distance = max(sqrt(square), 0.001f);
                float overlap = (43.0f - distance) / 24.0f;
                force += delta * (3.84f * overlap * overlap / distance);
            }
            float2 displacement = body.xy - homes[id] - shifts[id / 32];
            float2 velocity = body.zw * 0.82f + (force - displacement * 0.025f) * 0.22f;
            velocity *= min(1.0f, 6.72f / max(length(velocity), 0.001f));
            back[id] = float4(body.xy + velocity, velocity);
        }

        kernel void graphBounds(device const float4 *input [[buffer(0)]],
                                device float4 *boxes [[buffer(1)]],
                                constant uint2 &params [[buffer(2)]],
                                uint group [[thread_position_in_grid]]) {
            uint first = group * 32;
            float4 sample = input[first];
            float2 low = sample.xy;
            float2 high = params.y ? sample.zw : sample.xy;
            for (uint i = first + 1; i < min(first + 32, params.x); ++i) {
                sample = input[i];
                low = min(low, sample.xy);
                high = max(high, params.y ? sample.zw : sample.xy);
            }
            boxes[group] = float4(low, high);
        }

        kernel void graphGather(device const float4 *states [[buffer(0)]],
                                device float2 *samples [[buffer(1)]],
                                constant uint *groups [[buffer(2)]],
                                constant uint &count [[buffer(3)]],
                                uint index [[thread_position_in_grid]]) {
            uint id = groups[index / 32] * 32 + index % 32;
            samples[index] = id < count ? states[id].xy : float2(0);
        }
        """
    }

    private struct Edit {
        var change: SIMD2<Float>
        var first, count, translate: UInt32
    }

    public nonisolated static let maximumDetailGroups = 96
    public nonisolated let count: Int
    public nonisolated let seed: UInt64
    public nonisolated let kernels: Kernels
    // Buffers move from the allocator to one submission owner. Shared output is
    // read by the completion handler only after Metal has finished writing it.
    private struct Buffers: @unchecked Sendable {
        let homes, offsets, links, shifts: any MTLBuffer
        let states: [any MTLBuffer]
        let neighborhoodBoxes, communityBoxes, samples: any MTLBuffer
    }
    private nonisolated let buffers: Buffers
    private let neighborhoodCount, communityCount: Int
    private var initialized = false
    private var front = 0
    private var appliedDrag: UILibraryNetworkDrag?

    public nonisolated init(graph: UILibraryNetworkStress, kernels: Kernels) throws {
        precondition(MemoryLayout<UILibraryNetworkSimulationData.Link>.stride == 8)
        try Task.checkCancellation()
        let topology = try graph.metalTopology()
        try Task.checkCancellation()
        count = graph.count
        seed = graph.seed
        self.kernels = kernels
        let neighborhoodCount = (graph.count + 31) / 32
        let communityCount = (neighborhoodCount + 31) / 32
        self.neighborhoodCount = neighborhoodCount
        self.communityCount = communityCount
        func upload<T>(_ values: [T]) throws -> any MTLBuffer {
            if values.isEmpty { return try reserve(MemoryLayout<T>.stride, .storageModeShared) }
            guard let buffer = values.withUnsafeBytes({ bytes in
                kernels.device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            }) else { throw Failure.allocation }
            return buffer
        }
        func reserve(_ bytes: Int, _ mode: MTLResourceOptions) throws -> any MTLBuffer {
            guard let buffer = kernels.device.makeBuffer(length: bytes, options: mode)
            else { throw Failure.allocation }
            return buffer
        }

        buffers = try Buffers(
            homes: upload(topology.homes), offsets: upload(topology.offsets), links: upload(topology.links),
            shifts: reserve(neighborhoodCount * 8, .storageModePrivate),
            states: [reserve(count * 16, .storageModePrivate), reserve(count * 16, .storageModePrivate)],
            neighborhoodBoxes: reserve(neighborhoodCount * 16, .storageModeShared),
            communityBoxes: reserve(communityCount * 16, .storageModeShared),
            samples: reserve(Self.maximumDetailGroups * 32 * 8, .storageModeShared))

    }

    /// The caller submits at most one step at a time. The completion reads only
    /// the representative bounds and requested neighborhoods from shared memory.
    public func submit(detailGroups: [Int], drag: UILibraryNetworkDrag? = nil,
                       releasedDrags: [UILibraryNetworkDrag] = [],
                       preserving previous: UILibraryNetworkMetal? = nil,
                       completion: @escaping @Sendable (Result<Frame, Failure>) -> Void) throws {
        let groups = Array(detailGroups.lazy.filter { (0..<self.neighborhoodCount).contains($0) }
            .prefix(Self.maximumDetailGroups)).map(UInt32.init)
        guard let commands = kernels.queue.makeCommandBuffer() else { throw Failure.encoding }
        commands.label = "Network physics (\(count) nodes)"
        var lastDrag = appliedDrag
        if !initialized {
            try encode(commands, kernels.initialize, count: count) { encoder in
                encoder.setBuffer(buffers.states[front], offset: 0, index: 0)
                encoder.setBuffer(buffers.homes, offset: 0, index: 1)
            }
            guard let blit = commands.makeBlitCommandEncoder() else { throw Failure.encoding }
            blit.fill(buffer: buffers.shifts, range: 0..<buffers.shifts.length, value: 0)
            if let previous, previous !== self, previous.seed == seed, previous.initialized {
                let nodes = min(count, previous.count)
                blit.copy(from: previous.buffers.states[previous.front], sourceOffset: 0, to: buffers.states[front], destinationOffset: 0,
                    size: nodes * 16)
                blit.copy(from: previous.buffers.shifts, sourceOffset: 0, to: buffers.shifts, destinationOffset: 0,
                    size: min(neighborhoodCount, previous.neighborhoodCount) * 8)
                lastDrag = previous.appliedDrag
            }
            blit.endEncoding()
        }

        let validDrag = drag.flatMap { (0..<count).contains($0.target.firstNode) ? $0 : nil }
        let first = validDrag?.target.firstNode ?? 0
        let affected = validDrag.map { min($0.target.capacity, count - first) } ?? 0
        let pending = releasedDrags + (validDrag.map { [$0] } ?? [])
        for drag in pending where drag != lastDrag && (0..<count).contains(drag.target.firstNode) {
            let change: SIMD2<Double>
            if drag.isGroup {
                let reference = lastDrag.flatMap { $0.token == drag.token ? $0.position : nil } ?? drag.origin
                change = drag.position - reference
            } else {
                change = drag.position
            }
            let editFirst = drag.target.firstNode
            let editCount = min(drag.target.capacity, count - editFirst)
            var edit = Edit(change: SIMD2<Float>(change), first: UInt32(editFirst), count: UInt32(editCount),
                translate: drag.isGroup ? 1 : 0)
            try encode(commands, kernels.edit, count: editCount) { encoder in
                encoder.setBuffer(buffers.states[front], offset: 0, index: 0)
                encoder.setBuffer(buffers.shifts, offset: 0, index: 1)
                encoder.setBytes(&edit, length: MemoryLayout<Edit>.stride, index: 2)
            }
            lastDrag = drag
        }
        let next = 1 - front
        try encode(commands, kernels.step, count: count, fullGroups: true) { encoder in
            let inputs = [buffers.states[front], buffers.states[next], buffers.homes, buffers.shifts, buffers.offsets, buffers.links]
            for (index, buffer) in inputs.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            var params = SIMD3(UInt32(count), UInt32(first), validDrag?.pinned == true ? UInt32(affected) : 0)
            encoder.setBytes(&params, length: MemoryLayout.size(ofValue: params), index: 6)
        }
        try encodeBounds(commands, input: buffers.states[next], output: buffers.neighborhoodBoxes, count: count,
            groups: neighborhoodCount, combineBoxes: false)
        try encodeBounds(commands, input: buffers.neighborhoodBoxes, output: buffers.communityBoxes, count: neighborhoodCount,
            groups: communityCount, combineBoxes: true)
        if !groups.isEmpty {
            try encode(commands, kernels.gather, count: groups.count * 32) { encoder in
                encoder.setBuffer(buffers.states[next], offset: 0, index: 0)
                encoder.setBuffer(buffers.samples, offset: 0, index: 1)
                groups.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
                var bodyCount = UInt32(count)
                encoder.setBytes(&bodyCount, length: MemoryLayout.size(ofValue: bodyCount), index: 3)
            }
        }
        commands.addCompletedHandler { [count, seed, neighborhoodCount, communityCount, buffers] buffer in
            guard buffer.status == .completed else { completion(.failure(.commandFailed)); return }
            let neighborhoods = Array(UnsafeBufferPointer(start: buffers.neighborhoodBoxes.contents()
                .assumingMemoryBound(to: SIMD4<Float>.self), count: neighborhoodCount))
            let communities = Array(UnsafeBufferPointer(start: buffers.communityBoxes.contents()
                .assumingMemoryBound(to: SIMD4<Float>.self), count: communityCount))
            let points = buffers.samples.contents().assumingMemoryBound(to: SIMD2<Float>.self)
            var detail: [Int: [SIMD2<Float>]] = [:]
            for (i, group) in groups.enumerated() {
                let id = Int(group)
                detail[id] = Array(UnsafeBufferPointer(start: points + i * 32, count: min(32, count - id * 32)))
            }
            let geometry = UILibraryNetworkSimulationSnapshot(count: count, seed: seed,
                neighborhoods: neighborhoods, communities: communities, detail: detail)
            completion(.success(Frame(geometry: geometry, gpuSeconds: max(0, buffer.gpuEndTime - buffer.gpuStartTime))))
        }
        appliedDrag = lastDrag
        initialized = true
        front = next
        commands.commit()
    }

    private func encodeBounds(_ commands: any MTLCommandBuffer, input: any MTLBuffer, output: any MTLBuffer,
                              count: Int, groups: Int, combineBoxes: Bool) throws {
        try encode(commands, kernels.bounds, count: groups) { encoder in
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            var params = SIMD2(UInt32(count), combineBoxes ? UInt32(1) : 0)
            encoder.setBytes(&params, length: MemoryLayout.size(ofValue: params), index: 2)
        }
    }

    private func encode(_ commands: any MTLCommandBuffer, _ pipeline: any MTLComputePipelineState, count: Int,
                        fullGroups: Bool = false, bindings: (any MTLComputeCommandEncoder) -> Void) throws {
        guard let encoder = commands.makeComputeCommandEncoder() else { throw Failure.encoding }
        let threads = MTLSize(width: fullGroups ? 128 : min(128, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1)
        encoder.setComputePipelineState(pipeline)
        bindings(encoder)
        if fullGroups {
            encoder.dispatchThreadgroups(MTLSize(width: (count + threads.width - 1) / threads.width, height: 1, depth: 1),
                threadsPerThreadgroup: threads)
        } else {
            encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: threads)
        }
        encoder.endEncoding()
    }
}
#endif
