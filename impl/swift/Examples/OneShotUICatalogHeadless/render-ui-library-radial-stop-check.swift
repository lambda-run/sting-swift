import Foundation
import CoreGraphics
import Metal
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct RadialStopGPUFailure: Error, CustomStringConvertible {
        let description: String
    }
    private struct RadialStopGPUSample: Codable {
        let pixelX, pixelY: Int
        let sampleX, sampleY, progress: Double
        let expectedRGBA, actualRGBA, absoluteByteErrors: [Int]
        let maximumByteError: Int
        let passed: Bool
    }
    private struct RadialStopGPUProof: Codable {
        let fixture, rendering, normalization: String
        let pixelWidth, pixelHeight, byteTolerance: Int
        let sourceBitmapInfo: UInt32
        let contextBitmapInfo: UInt32
        let contextRequiredRowFlip, calibrationPassed, passed: Bool
        let stopLocations: [Double]
        let samples: [RadialStopGPUSample]
    }
    private struct RadialStopRGBAContext {
        static let bitmapInfo =
            CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let needsRowFlip: Bool
        /// Calibration is CPU image conversion only. Asymmetric, opaque RGBA
        /// pixels distinguish red/blue byte order and top/bottom scanline order.
        init() throws {
            let known: [UInt8] = [
                255, 0, 0, 255, 0, 255, 0, 255,
                0, 0, 255, 255, 255, 255, 0, 255,
            ]
            guard let provider = CGDataProvider(data: Data(known) as CFData),
                let image = CGImage(
                    width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo), provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else {
                throw RadialStopGPUFailure(
                    description: "Radial GPU check cannot create known RGBA calibration image")
            }
            let actual = try Self.drawRGBA(image)
            let reversed = Array(known[8..<16]) + Array(known[0..<8])
            if actual == known {
                needsRowFlip = false
            } else if actual == reversed {
                needsRowFlip = true
            } else {
                throw RadialStopGPUFailure(
                    description:
                        "Radial GPU check CGContext RGBA calibration failed: unexpected byte order or color conversion; actual \(actual)"
                )
            }
        }
        func normalize(_ image: CGImage) throws -> [UInt8] {
            let bytes = try Self.drawRGBA(image)
            guard needsRowFlip else { return bytes }
            let stride = image.width * 4
            var result = [UInt8](repeating: 0, count: bytes.count)
            for row in 0..<image.height {
                let source = (image.height - 1 - row) * stride, target = row * stride
                result.replaceSubrange(
                    target..<(target + stride), with: bytes[source..<(source + stride)])
            }
            return result
        }
        private static func drawRGBA(_ image: CGImage) throws -> [UInt8] {
            guard image.width > 0, image.height > 0, image.width <= Int.max / 4,
                image.height <= Int.max / (image.width * 4),
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: bitmapInfo), let pixels = context.data
            else {
                throw RadialStopGPUFailure(
                    description: "Radial GPU check cannot allocate known RGBA8 CGContext")
            }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let rowBytes = image.width * 4, stride = context.bytesPerRow
            guard stride >= rowBytes, stride <= Int.max / image.height else {
                throw RadialStopGPUFailure(
                    description: "Radial GPU check CGContext returned invalid RGBA row stride")
            }
            let storage = UnsafeBufferPointer(
                start: pixels.assumingMemoryBound(to: UInt8.self), count: stride * image.height)
            var result: [UInt8] = []
            result.reserveCapacity(rowBytes * image.height)
            for row in 0..<image.height {
                result.append(contentsOf: storage[(row * stride)..<(row * stride + rowBytes)])
            }
            return result
        }
    }
    /// One private-texture regression for the identified radial stop defect:
    /// a distant finite stop must not flatten the visible 0...1 red/blue interval.
    /// Parent invokes this before the catalog fixture loop. No PNG is emitted.
    @MainActor static func checkMapRunRadialStops(device: MTLDevice, proofURL: URL) throws {
        let width = 128, height = 128, tolerance = 3, rect = Rect(0, 0, 128, 128),
            center = UIChartVertex(0.5, 0.5)
        let stops: [UIGradientStop] = [
            .init(0, Ink(1, 0, 0)), .init(1, Ink(0, 0, 1)), .init(1e50, Ink(0, 1, 0)),
        ]
        guard
            let geometry = UIRadialGradient.Geometry(
                in: rect, from: center, fromRadius: 0, to: center, toRadius: 0.5),
            let resolved = UIRadialGradient.resolvedStops(stops)
        else {
            throw RadialStopGPUFailure(
                description:
                    "Radial GPU fixture CPU reference rejected finite source geometry/stops")
        }
        let conversion = try RadialStopRGBAContext()
        let renderer = try MetalRenderer(device: device, resolveInk: { $0 })
        let commands: [DrawCommand] = [
            .fill(rect, Ink(0, 0, 0)), .radialGradient(rect, center, 0, center, 0.5, stops),
        ]
        _ = try JSONEncoder().encode(commands)
        renderer.commands = commands
        let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
        guard image.width == width, image.height == height, image.bitsPerComponent == 8,
            image.bitsPerPixel == 32
        else {
            throw RadialStopGPUFailure(
                description:
                    "Radial GPU check expected a 128×128, 32-bit private render image; received \(image.width)×\(image.height), \(image.bitsPerPixel)bpp"
            )
        }
        let rgba = try conversion.normalize(image)
        let points = [(64, 64), (80, 64), (96, 64), (112, 64), (38, 51), (82, 37)]
        var samples: [RadialStopGPUSample] = []
        for (x, y) in points {
            // Metal rasterizes this scale=1 quad at pixel centers.
            let point = UIChartVertex(Double(x) + 0.5, Double(y) + 0.5)
            guard let progress = geometry.progress(at: point), progress >= 0, progress < 1,
                let color = UIRadialGradient.color(at: point, geometry: geometry, stops: resolved)
            else {
                throw RadialStopGPUFailure(
                    description: "Radial GPU fixture has no interior CPU sample at (\(x),\(y))")
            }
            let expected = [color.r, color.g, color.b, color.a].map {
                Int((min(1, max(0, $0)) * 255).rounded())
            }
            let offset = (y * width + x) * 4, actual = (0..<4).map { Int(rgba[offset + $0]) }
            let errors = zip(actual, expected).map { abs($0.0 - $0.1) }, maximum = errors.max() ?? 0
            samples.append(
                .init(
                    pixelX: x, pixelY: y, sampleX: point.x, sampleY: point.y, progress: progress,
                    expectedRGBA: expected, actualRGBA: actual, absoluteByteErrors: errors,
                    maximumByteError: maximum, passed: maximum <= tolerance))
        }
        let passed = samples.allSatisfy(\.passed)
        let proof = RadialStopGPUProof(
            fixture:
                "Concentric Rect(0,0,128,128), center(.5,.5), radius0→.5, literal stops0 red / 1 blue / 1e50 green",
            rendering:
                "Actual production MetalRenderer.image at scale1 into private texture; no window, application, drawable or desktop API",
            normalization:
                "CGContext conversion to DeviceRGB RGBA8, premultipliedLast + byteOrder32Big; asymmetric known2×2 CPU image verified channels and top-to-bottom orientation before GPU sampling",
            pixelWidth: image.width, pixelHeight: image.height, byteTolerance: tolerance,
            sourceBitmapInfo: image.bitmapInfo.rawValue,
            contextBitmapInfo: RadialStopRGBAContext.bitmapInfo,
            contextRequiredRowFlip: conversion.needsRowFlip, calibrationPassed: true,
            passed: passed, stopLocations: stops.map(\.location), samples: samples)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(to: proofURL, options: .atomic)
        if let failed = samples.first(where: { !$0.passed }) {
            throw RadialStopGPUFailure(
                description:
                    "Radial stop GPU regression at pixel(\(failed.pixelX),\(failed.pixelY)): expected RGBA\(failed.expectedRGBA), actual\(failed.actualRGBA), max error\(failed.maximumByteError)>\(tolerance). The distant1e50 stop must preserve the visible0...1 interval. Evidence: \(proofURL.path)"
            )
        }
        print(
            "Passed radial stop GPU interval check at \(samples.count) interior pixels; wrote \(proofURL.lastPathComponent), no additional PNG."
        )
    }
}
