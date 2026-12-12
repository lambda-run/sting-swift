import Foundation
import OSLog
import OneShotUICatalogSupport
import StingRender

/// The two Catalog surfaces share a single simulation and command stream.
@MainActor
final class UILibraryNetworkPhysics {
    private struct Request: Equatable {
        let count: Int
        let seed: UInt64
    }

    private let log = Logger(subsystem: "dev.lantos.oneshotui.catalogqa", category: "network-physics")
    private var kernels: UILibraryNetworkMetal.Kernels?
    private var engine: UILibraryNetworkMetal?
    private var prepared: UILibraryNetworkMetal?
    private var preparation: Task<UILibraryNetworkMetal, any Error>?
    private var requested: Request?
    private var frame: UILibraryNetworkMetal.Frame?
    private var inFlight = false
    private var disabled = false
    private var revision: UInt64 = 0
    private var lastStep = -Double.infinity
    private var lastDetail: [Int] = []
    private var lastDrag: UILibraryNetworkDrag?

    func reset() {
        revision &+= 1
        preparation?.cancel()
        preparation = nil
        requested = nil
        engine = nil
        prepared = nil
        frame = nil
        disabled = false
        lastDetail = []
        lastDrag = nil
        lastStep = -.infinity
    }

    func advance(_ graph: inout UILibraryNetworkStress, in body: Rect, secondary: Rect?, at time: Double,
                 reducedMotion: Bool, invalidate: @escaping @MainActor () -> Void) -> Bool {
        if disabled {
            graph.useCPUPhysics()
            return graph.advance(in: body, at: time, reducedMotion: reducedMotion)
        }
        if let frame {
            graph.applyMetalSnapshot(frame.geometry)
            self.frame = nil
        }

        let key = Request(count: graph.count, seed: graph.seed)
        let replacement: UILibraryNetworkMetal?
        if matches(engine, key) {
            replacement = nil
            if requested != key {
                preparation?.cancel()
                requested = key
                prepared = nil
            }
        } else {
            graph.prepareMetalPresentation()
            if requested != key { prepare(graph, key: key, invalidate: invalidate) }
            guard let ready = prepared, matches(ready, key) else { return false }
            replacement = ready
        }
        guard !inFlight, let next = replacement ?? engine else { return !reducedMotion }

        var details = graph.metalDetailGroups(in: body)
        if let secondary {
            var seen = Set(details)
            details += graph.metalDetailGroups(in: secondary).filter { seen.insert($0).inserted }
        }
        let activeDrag = graph.metalDrag.flatMap { $0.pinned ? $0 : nil }
        if reducedMotion, replacement == nil, lastDetail == details, lastDrag == activeDrag,
            graph.releasedMetalDrags.isEmpty { return false }
        if !reducedMotion, replacement == nil, time - lastStep < 1.0 / 60 - 0.001 { return true }

        let ticket = revision
        do {
            try next.submit(detailGroups: details, drag: activeDrag, releasedDrags: graph.releasedMetalDrags,
                preserving: replacement == nil ? nil : engine) { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.inFlight = false
                    if self.revision == ticket {
                        switch result {
                        case .success(let frame): self.frame = frame
                        case .failure(let error): self.disable(error)
                        }
                    }
                    invalidate()
                }
            }
            graph.acknowledgeMetalDrags()
            lastStep = time
            lastDrag = activeDrag
            lastDetail = details
            inFlight = true
            engine = next
            prepared = nil
        } catch {
            disable(error)
            graph.useCPUPhysics()
        }
        return !reducedMotion && !disabled
    }

    private func matches(_ engine: UILibraryNetworkMetal?, _ key: Request) -> Bool {
        engine?.count == key.count && engine?.seed == key.seed
    }

    private func prepare(_ graph: UILibraryNetworkStress, key: Request, invalidate: @escaping @MainActor () -> Void) {
        preparation?.cancel()
        requested = key
        prepared = nil
        let ticket = revision
        let cached = kernels ?? engine?.kernels
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let kernels = try cached ?? UILibraryNetworkMetal.Kernels()
            return try UILibraryNetworkMetal(graph: graph, kernels: kernels)
        }
        preparation = work
        Task { [weak self] in
            let result = await work.result
            guard let self, self.revision == ticket, self.requested == key else { return }
            self.preparation = nil
            switch result {
            case .success(let engine):
                self.kernels = engine.kernels
                self.prepared = engine
            case .failure(let error):
                if !(error is CancellationError) { self.disable(error) }
            }
            invalidate()
        }
    }

    private func disable(_ error: any Error) {
        log.error("Network Metal simulation failed: \(error.localizedDescription, privacy: .public)")
        disabled = true
        preparation?.cancel()
        preparation = nil
        engine = nil
        prepared = nil
        frame = nil
    }
}
