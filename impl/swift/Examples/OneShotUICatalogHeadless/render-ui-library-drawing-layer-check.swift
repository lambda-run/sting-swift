import Foundation
import CoreGraphics
import Metal
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct LayerGPUFailure: Error, CustomStringConvertible { let description: String }
    private struct LayerGPUCounters: Codable, Equatable {
        let renders, allocations, glyphRasterizations, rejections, cachedTextures, cachedBytes: Int
        @MainActor init(_ renderer: MetalRenderer) {
            renders = renderer.drawingLayerRenderCount
            allocations = renderer.drawingLayerAllocationCount
            glyphRasterizations = renderer.drawingLayerTextRasterizationCount
            rejections = renderer.drawingLayerRejectedCount
            cachedTextures = renderer.drawingLayerCachedTextureCount
            cachedBytes = renderer.drawingLayerCachedTextureBytes
        }
    }
    private struct LayerGPUFrame: Codable { let name: String, counters: LayerGPUCounters }
    private struct LayerGPUSample: Codable {
        let name: String, x, y: Int, expectedRGBA, actualRGBA: [Int], maximumByteError: Int,
            passed: Bool
    }
    private struct LayerGPUProof: Codable {
        let fixture, rendering, normalization: String
        let pixelWidth, pixelHeight, byteTolerance: Int
        let contextRequiredRowFlip, warmCacheReused, revisionInvalidated, paletteInvalidated,
            passed: Bool
        let frames: [LayerGPUFrame], samples: [LayerGPUSample]
    }
    @MainActor private final class LayerGPUPalette {
        var changed = false
        func resolve(_ ink: Ink) -> Ink { changed ? Ink(ink.r * 0.8, ink.g, ink.b, ink.a) : ink }
    }
    private struct LayerRGBAContext {
        static let bitmapInfo =
            CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let needsRowFlip: Bool
        init() throws {
            let known: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255]
            guard let provider = CGDataProvider(data: Data(known) as CFData),
                let image = CGImage(
                    width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo), provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else {
                throw LayerGPUFailure(
                    description: "Drawing-layer RGBA calibration image creation failed")
            }
            let bytes = try Self.draw(image)
            if bytes == known {
                needsRowFlip = false
            } else if bytes == Array(known[8..<16]) + Array(known[0..<8]) {
                needsRowFlip = true
            } else {
                throw LayerGPUFailure(
                    description:
                        "Drawing-layer CGContext calibration has unexpected channels/orientation: \(bytes)"
                )
            }
        }
        func normalize(_ image: CGImage) throws -> [UInt8] {
            let bytes = try Self.draw(image)
            guard needsRowFlip else { return bytes }
            let stride = image.width * 4
            var result = [UInt8](repeating: 0, count: bytes.count)
            for y in 0..<image.height {
                let source = (image.height - 1 - y) * stride, target = y * stride
                result.replaceSubrange(
                    target..<(target + stride), with: bytes[source..<(source + stride)])
            }
            return result
        }
        private static func draw(_ image: CGImage) throws -> [UInt8] {
            guard image.width > 0, image.height > 0, image.width <= Int.max / 4,
                image.height <= Int.max / (image.width * 4),
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: bitmapInfo), let data = context.data
            else {
                throw LayerGPUFailure(
                    description: "Drawing-layer known RGBA CGContext allocation failed")
            }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let stride = context.bytesPerRow, row = image.width * 4
            guard stride >= row, stride <= Int.max / image.height else {
                throw LayerGPUFailure(description: "Drawing-layer invalid CGContext stride")
            }
            let storage = UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: UInt8.self), count: stride * image.height)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(row * image.height)
            for y in 0..<image.height {
                bytes.append(contentsOf: storage[(y * stride)..<(y * stride + row)])
            }
            return bytes
        }
    }
    /// One bounded synthetic private-texture fixture. No PNG, drawable,
    /// application, window, desktop capture, focus or OS input is involved.
    @MainActor static func checkLayoutDrawingLayers(device: MTLDevice, proofURL: URL) throws {
        let converter = try LayerRGBAContext(), palette = LayerGPUPalette(),
            renderer = try MetalRenderer(device: device, resolveInk: { palette.resolve($0) })
        let size = 128, tolerance = 3, blue = Ink(0, 0, 1), red = Ink(1, 0, 0)
        // Opaque overlapping local fills distinguish group alpha from applying
        // .5 to each atom: the latter would incorrectly produce .75 red.
        let local: [DrawCommand] = [
            .fill(Rect(0, 0, 48, 64), red), .fill(Rect(16, 0, 48, 64), red),
            .text(Rect(4, 3, 56, 18), "Layer", 12, .text, false),
        ]
        func layer(
            _ revision: UInt64, _ destination: Rect, _ rotation: Double = 0, _ opacity: Double = 0.5
        ) -> DrawCommand {
            .layer(
                .init(
                    id: "fixture.layout-layer", revision: revision, width: 64, height: 64,
                    in: destination, rotation: rotation, opacity: opacity, commands: local))
        }
        @MainActor func render(_ commands: [DrawCommand]) throws -> [UInt8] {
            _ = try JSONEncoder().encode(commands)
            guard UIDrawingLayer.inspect(commands) != nil else {
                throw LayerGPUFailure(
                    description:
                        "Drawing-layer fixture command planner rejected finite bounded commands")
            }
            renderer.commands = commands
            let image = try renderer.image(size: CGSize(width: size, height: size), scale: 1)
            guard image.width == size, image.height == size, image.bitsPerPixel == 32,
                image.bitsPerComponent == 8
            else {
                throw LayerGPUFailure(
                    description: "Drawing-layer fixture expected128×128 RGBA8 image")
            }
            return try converter.normalize(image)
        }
        var frames: [LayerGPUFrame] = [], samples: [LayerGPUSample] = []
        @MainActor func snapshot(_ name: String) {
            frames.append(.init(name: name, counters: LayerGPUCounters(renderer)))
        }
        func sample(_ bytes: [UInt8], _ name: String, _ x: Int, _ y: Int, _ expected: [Int]) {
            let offset = (y * size + x) * 4, actual = (0..<4).map { Int(bytes[offset + $0]) },
                error = zip(actual, expected).map { abs($0.0 - $0.1) }.max() ?? 0
            samples.append(
                .init(
                    name: name, x: x, y: y, expectedRGBA: expected, actualRGBA: actual,
                    maximumByteError: error, passed: error <= tolerance))
        }
        let first = try render([.fill(Rect(0, 0, 128, 128), blue), layer(1, Rect(16, 16, 64, 64))])
        snapshot("cold-canonical")
        sample(first, "non-overlap group alpha", 24, 56, [128, 0, 127, 255])
        sample(first, "overlap group alpha once", 48, 56, [128, 0, 127, 255])
        sample(first, "opaque blue exterior", 100, 100, [0, 0, 255, 255])
        let cold = LayerGPUCounters(renderer)
        // Same local content, revision and physical density. Only presentation
        // changes: position, scale, rotation and group opacity.
        _ = try render([
            .fill(Rect(0, 0, 128, 128), blue),
            layer(1, Rect(24, 20, 80, 72), 1.5 * Double.pi / 180, 0.73),
        ])
        snapshot("warm-moved-scaled-rotated-opacity")
        let moved = LayerGPUCounters(renderer)
        let clipped = try render([
            .fill(Rect(0, 0, 128, 128), blue), .clipRounded(Rect(32, 24, 64, 64), 16),
            layer(1, Rect(16, 16, 96, 96)), .unclip,
        ])
        snapshot("warm-global-rounded-clip")
        sample(clipped, "global scissor exterior", 28, 56, [0, 0, 255, 255])
        sample(clipped, "global rounded corner exterior", 33, 25, [0, 0, 255, 255])
        sample(clipped, "global rounded clip interior", 56, 70, [128, 0, 127, 255])
        let reused = try render([
            .fill(Rect(0, 0, 128, 128), blue),
            .clip(Rect(0, 0, 16, 16)), layer(1, Rect(16, 16, 64, 64)), .unclip,
            layer(1, Rect(0, 16, 64, 64), 0, 0.25),
            layer(1, Rect(64, 16, 64, 64), 0, 0.75),
        ])
        snapshot("one-warm-texture-two-visible-composites")
        sample(reused, "first visible composite uses quarter opacity", 32, 56, [64, 0, 191, 255])
        sample(reused, "second visible composite uses three-quarter opacity", 96, 56, [191, 0, 64, 255])
        let warm = LayerGPUCounters(renderer)
        _ = try render([.fill(Rect(0, 0, 128, 128), blue), layer(2, Rect(16, 16, 64, 64))])
        snapshot("revision-invalidated")
        let revision = LayerGPUCounters(renderer)
        palette.changed = true
        _ = try render([.fill(Rect(0, 0, 128, 128), blue), layer(2, Rect(16, 16, 64, 64))])
        snapshot("palette-invalidated")
        let changed = LayerGPUCounters(renderer)
        let cacheReused =
            cold.renders == 1 && cold.allocations == 1 && cold.glyphRasterizations > 0
            && moved.renders == cold.renders && moved.allocations == cold.allocations
            && moved.glyphRasterizations == cold.glyphRasterizations && warm.renders == cold.renders
            && warm.allocations == cold.allocations
            && warm.glyphRasterizations == cold.glyphRasterizations
        let revisionChanged =
            revision.renders == warm.renders + 1 && revision.allocations == warm.allocations + 1
            && revision.glyphRasterizations > warm.glyphRasterizations
        let paletteChanged =
            changed.renders == revision.renders + 1
            && changed.allocations == revision.allocations + 1
            && changed.glyphRasterizations > revision.glyphRasterizations
        let passed =
            cacheReused && revisionChanged && paletteChanged && changed.rejections == 0
            && samples.allSatisfy(\.passed)
        let proof = LayerGPUProof(
            fixture:
                "One64×64 canonical layer: overlapping opaque red local fills and canonical text, blue parent, group alpha .5; presentation-only moved/scaled/1.5degree/opacity frame; parent rounded clip; independent revision and palette changes",
            rendering:
                "Actual production MetalRenderer.image; cached layer render targets are private Metal textures; no additional PNG or desktop API",
            normalization:
                "Known asymmetric2×2 CPU image calibrates DeviceRGB RGBA8 premultipliedLast/byteOrder32Big channel and top-to-bottom orientation before GPU samples",
            pixelWidth: size, pixelHeight: size, byteTolerance: tolerance,
            contextRequiredRowFlip: converter.needsRowFlip, warmCacheReused: cacheReused,
            revisionInvalidated: revisionChanged, paletteInvalidated: paletteChanged,
            passed: passed, frames: frames, samples: samples)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(to: proofURL, options: .atomic)
        guard passed else {
            throw LayerGPUFailure(
                description:
                    "Drawing-layer GPU fixture failed: warm-cache=\(cacheReused), revision=\(revisionChanged), palette=\(paletteChanged), rejected=\(changed.rejections), bad samples=\(samples.filter{!$0.passed}.map(\.name)); evidence: \(proofURL.path)"
            )
        }
        print(
            "Passed drawing-layer private-texture warm-cache/group-alpha/rounded-clip fixture; wrote JSON only."
        )
        try checkLayoutLayerCapacity(
            device: device,
            proofURL: proofURL.deletingLastPathComponent().appendingPathComponent(
                "drawing-layer-capacity-gpu-proof.json"))
        try checkLayoutLayerNestedRecovery(
            device: device,
            proofURL: proofURL.deletingLastPathComponent().appendingPathComponent(
                "drawing-layer-nested-recovery-gpu-proof.json"))
    }

    private struct LayerCapacityGPUProof: Codable {
        let fixture, rendering: String
        let visibleLayers, pixelWidth, pixelHeight, byteTolerance: Int
        let cold, warm: LayerGPUCounters
        let warmRenderDelta, warmAllocationDelta, inferredWarmReuseCount: Int
        let sixteenResidentEntriesPreserved, atMostOneTransientReraster, passed: Bool
        let samples: [LayerGPUSample]
    }
    /// The seventeenth layer must not evict a resident needed later in this
    /// same frame and trigger an ordered seventeen-miss cascade every frame.
    @MainActor private static func checkLayoutLayerCapacity(device: MTLDevice, proofURL: URL) throws
    {
        let renderer = try MetalRenderer(device: device, resolveInk: { $0 }),
            converter = try LayerRGBAContext(), size = 128, tolerance = 3, count = 17
        guard UIDrawingLayer.Limits.maximumCacheEntries == 16 else {
            throw LayerGPUFailure(
                description: "Capacity fixture expects the documented16-entry layer cache")
        }
        var commands: [DrawCommand] = [.fill(Rect(0, 0, 128, 128), Ink(0, 0, 1))]
        var points: [(x: Int, y: Int, rgba: [Int])] = []
        for index in 0..<count {
            let x = 4 + (index % 5) * 24, y = 4 + (index / 5) * 24,
                ink = index % 2 == 0 ? Ink(1, 0, 0) : Ink(0, 1, 0)
            commands.append(
                .layer(
                    .init(
                        id: "fixture.capacity.\(index)", revision: 1, width: 16, height: 16,
                        in: Rect(Double(x), Double(y), 16, 16),
                        commands: [.fill(Rect(0, 0, 16, 16), ink)])))
            points.append((x + 8, y + 8, index % 2 == 0 ? [255, 0, 0, 255] : [0, 255, 0, 255]))
        }
        _ = try JSONEncoder().encode(commands)
        guard UIDrawingLayer.inspect(commands) != nil else {
            throw LayerGPUFailure(
                description: "Capacity fixture planner rejected17 bounded16×16 surfaces")
        }
        renderer.commands = commands
        let first = try renderer.image(size: CGSize(width: size, height: size), scale: 1)
        guard first.width == size, first.height == size else {
            throw LayerGPUFailure(description: "Capacity fixture cold image dimensions")
        }
        let coldPixels = try converter.normalize(first), cold = LayerGPUCounters(renderer)
        // Identical IDs, revisions, destination, palette, ordering and density.
        renderer.commands = commands
        let second = try renderer.image(size: CGSize(width: size, height: size), scale: 1)
        guard second.width == size, second.height == size else {
            throw LayerGPUFailure(description: "Capacity fixture warm image dimensions")
        }
        let warmPixels = try converter.normalize(second), warm = LayerGPUCounters(renderer)
        var samples: [LayerGPUSample] = []
        for (frame, pixels) in [("cold", coldPixels), ("warm", warmPixels)] {
            for (index, point) in points.enumerated() {
                let offset = (point.y * size + point.x) * 4,
                    actual = (0..<4).map { Int(pixels[offset + $0]) },
                    error = zip(actual, point.rgba).map { abs($0.0 - $0.1) }.max() ?? 0
                samples.append(
                    .init(
                        name: "\(frame) visible layer\(index)", x: point.x, y: point.y,
                        expectedRGBA: point.rgba, actualRGBA: actual, maximumByteError: error,
                        passed: error <= tolerance))
            }
        }
        let renderDelta = warm.renders - cold.renders,
            allocationDelta = warm.allocations - cold.allocations
        let resident =
            cold.cachedTextures == 16 && warm.cachedTextures == 16
            && cold.cachedBytes == 16 * 16 * 16 * 4 && warm.cachedBytes == cold.cachedBytes
        let bounded =
            renderDelta >= 0 && renderDelta <= 1 && allocationDelta >= 0 && allocationDelta <= 1
        let passed =
            cold.renders == count && cold.allocations == count && resident && bounded
            && warm.rejections == 0 && samples.allSatisfy(\.passed)
        let proof = LayerCapacityGPUProof(
            fixture:
                "17 fixed visible16×16 layers,16 resident cache entries, identical second frame in original order; one nonresident surface may render transiently without evicting16 warm residents",
            rendering:
                "Actual production MetalRenderer.image into private offscreen targets;34 interior RGBA samples; no extra PNG or desktop APIs",
            visibleLayers: count, pixelWidth: size, pixelHeight: size, byteTolerance: tolerance,
            cold: cold, warm: warm, warmRenderDelta: renderDelta,
            warmAllocationDelta: allocationDelta,
            inferredWarmReuseCount: max(0, count - renderDelta),
            sixteenResidentEntriesPreserved: resident, atMostOneTransientReraster: bounded,
            passed: passed, samples: samples)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(to: proofURL, options: .atomic)
        guard passed else {
            throw LayerGPUFailure(
                description:
                    "Drawing-layer capacity GPU regression:17 visible surfaces caused warm renders=\(renderDelta), allocations=\(allocationDelta), residentCount=\(warm.cachedTextures), rejected=\(warm.rejections). Expected at most1 transient reraster/allocation while preserving16 warm hits and all visible pixels. Evidence: \(proofURL.path)"
            )
        }
        print(
            "Passed drawing-layer17-visible/16-resident capacity GPU regression; wrote JSON only.")
    }

    private struct LayerRecoveryGPUProof: Codable {
        let fixture, rendering: String
        let pixelWidth, pixelHeight, byteTolerance, budgetBytes, siblingBytes, outerBytes,
            childBytes: Int
        let first, recovered: LayerGPUCounters
        let firstPixelRGBA: [Int]
        let firstChildRejected, childAbsentUnderPressure, childRecoveredWithoutRevisionChange,
            passed: Bool
        let recoveredSample: LayerGPUSample
    }
    /// A visible nested failure must invalidate the containing surface rather
    /// than cache its partial pixels indefinitely under an unchanged revision.
    @MainActor private static func checkLayoutLayerNestedRecovery(device: MTLDevice, proofURL: URL)
        throws
    {
        let renderer = try MetalRenderer(device: device, resolveInk: { $0 }),
            converter = try LayerRGBAContext(), size = 128, tolerance = 3
        let siblingBytes = 4096 * 2048 * 4, outerBytes = 3072 * 2048 * 4,
            childBytes = 2048 * 2048 * 4, budget = UIDrawingLayer.Limits.maximumCachedBytes
        guard budget == 64 * 1024 * 1024, siblingBytes + outerBytes <= budget,
            siblingBytes + outerBytes + childBytes > budget, outerBytes + childBytes <= budget
        else {
            throw LayerGPUFailure(
                description: "Nested recovery fixture requires the documented64MiB frame budget")
        }
        let child = UIDrawingLayer(
            id: "fixture.recovery.child", revision: 1, width: 2048, height: 2048,
            in: Rect(0, 0, 3072, 2048), commands: [.fill(Rect(0, 0, 2048, 2048), Ink(0, 1, 0))])
        let outer = UIDrawingLayer(
            id: "fixture.recovery.outer", revision: 1, width: 3072, height: 2048,
            in: Rect(32, 0, 96, 64),
            commands: [.fill(Rect(0, 0, 3072, 2048), Ink(1, 0, 0)), .layer(child)])
        let sibling = UIDrawingLayer(
            id: "fixture.recovery.pressure", revision: 1, width: 4096, height: 2048,
            in: Rect(0, 0, 32, 16), commands: [.fill(Rect(0, 0, 4096, 2048), Ink(1, 1, 0))])
        let background = DrawCommand.fill(Rect(0, 0, 128, 128), Ink(0, 0, 1))
        let pressured: [DrawCommand] = [background, .layer(sibling), .layer(outer)],
            recovery: [DrawCommand] = [background, .layer(outer)]
        _ = try JSONEncoder().encode(pressured)
        _ = try JSONEncoder().encode(recovery)
        guard UIDrawingLayer.inspect(pressured) != nil, UIDrawingLayer.inspect(recovery) != nil
        else {
            throw LayerGPUFailure(
                description: "Nested recovery fixture rejected finite bounded layer tree")
        }
        renderer.commands = pressured
        let firstImage = try renderer.image(size: CGSize(width: size, height: size), scale: 1)
        guard firstImage.width == size, firstImage.height == size else {
            throw LayerGPUFailure(description: "Nested recovery first image dimensions")
        }
        let firstPixels = try converter.normalize(firstImage), first = LayerGPUCounters(renderer)
        // Only the earlier pressure sibling is removed. Outer and child values,
        // IDs, revisions, presentation, density and palette remain identical.
        renderer.commands = recovery
        let nextImage = try renderer.image(size: CGSize(width: size, height: size), scale: 1)
        guard nextImage.width == size, nextImage.height == size else {
            throw LayerGPUFailure(description: "Nested recovery second image dimensions")
        }
        let nextPixels = try converter.normalize(nextImage), recovered = LayerGPUCounters(renderer)
        let x = 80, y = 32, offset = (y * size + x) * 4, expected = [0, 255, 0, 255],
            firstRGBA = (0..<4).map { Int(firstPixels[offset + $0]) },
            actual = (0..<4).map { Int(nextPixels[offset + $0]) }
        let firstError = zip(firstRGBA, expected).map { abs($0.0 - $0.1) }.max() ?? 0,
            error = zip(actual, expected).map { abs($0.0 - $0.1) }.max() ?? 0
        let sample = LayerGPUSample(
            name: "unchanged child recovered after removing pressure sibling", x: x, y: y,
            expectedRGBA: expected, actualRGBA: actual, maximumByteError: error,
            passed: error <= tolerance)
        let rejected = first.rejections > 0, absent = firstError > tolerance,
            recoveredChild = sample.passed && recovered.renders >= first.renders + 2
        let passed =
            rejected && absent && recoveredChild && recovered.cachedBytes <= budget
            && recovered.rejections == first.rejections
        let proof = LayerRecoveryGPUProof(
            fixture:
                "Frame1:32MiB earlier sibling +24MiB outer reservation +16MiB visible green child exceeds64MiB. Frame2:remove sibling only; same outer/child IDs and revisions must rerender complete green child",
            rendering:
                "Actual production MetalRenderer.image; private targets, bounded64MiB frame reservations; one calibrated interior child sample before/after pressure removal; no extra PNG or desktop APIs",
            pixelWidth: size, pixelHeight: size, byteTolerance: tolerance, budgetBytes: budget,
            siblingBytes: siblingBytes, outerBytes: outerBytes, childBytes: childBytes,
            first: first, recovered: recovered, firstPixelRGBA: firstRGBA,
            firstChildRejected: rejected, childAbsentUnderPressure: absent,
            childRecoveredWithoutRevisionChange: recoveredChild, passed: passed,
            recoveredSample: sample)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(to: proofURL, options: .atomic)
        guard passed else {
            throw LayerGPUFailure(
                description:
                    "Drawing-layer nested rejection GPU regression: pressure rejected=\(rejected), firstChildAbsent=\(absent), unchanged-child recovery=\(recoveredChild), actualRGBA=\(actual), renderDelta=\(recovered.renders-first.renders). A rejected visible descendant must not leave a warm incomplete ancestor. Evidence: \(proofURL.path)"
            )
        }
        print(
            "Passed drawing-layer nested budget rejection/recovery GPU regression; wrote JSON only."
        )
    }
}
