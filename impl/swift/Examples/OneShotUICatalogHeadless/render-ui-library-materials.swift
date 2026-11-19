import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    @MainActor static func renderMaterials(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let renderer = try MetalRenderer(device: device)
        try materialRequire(
            renderer.supportsBackdropBlur,
            "Device does not support the offscreen MPS material checks")
        let size = CGSize(width: 384, height: 240), region = Rect(72, 48, 240, 144)
        var pattern: [DrawCommand] = []
        for x in stride(from: 0, to: 384, by: 2) {
            let value = x % 4 == 0 ? 1.0 : 0.0
            pattern.append(.fill(Rect(Double(x), 0, 2, 240), Ink(value, value, value, 0.4)))
        }
        var reports: [[String: Any]] = []
        for scale in [1.0, 2.0] {
            renderer.backdropBlurRadius = 0
            renderer.commands = pattern
            let direct = try renderer.image(size: size, scale: scale),
                base = try MaterialPixels(direct)
            renderer.commands = pattern + [.backdrop(region, 20, 1)]
            let disabled = try MaterialPixels(renderer.image(size: size, scale: scale))
            try materialRequire(
                base.bytes == disabled.bytes && renderer.backdropPassCount == 0,
                "Disabled material changed pixels or encoded a backdrop")
            try materialRequire(
                renderer.backdropCachedTextureBytes == 0, "Disabled material retained GPU textures")
            let allocationsBefore = renderer.backdropTextureAllocationCount
            renderer.backdropBlurRadius = 9
            let image = try renderer.image(size: size, scale: scale),
                blurred = try MaterialPixels(image)
            try materialRequire(
                renderer.backdropPassCount == 1, "Expected exactly one active material")
            let allocations = renderer.backdropTextureAllocationCount
            let repeatImage = try MaterialPixels(renderer.image(size: size, scale: scale))
            try materialRequire(
                repeatImage.bytes == blurred.bytes
                    && renderer.backdropTextureAllocationCount == allocations,
                "Stable material failed deterministic output or texture reuse")
            try materialRequire(
                renderer.backdropCachedTextureBytes > 0,
                "Active material did not retain its reusable working textures")
            renderer.backdropBlurRadius = 0
            try materialRequire(
                renderer.backdropCachedTextureBytes == 0,
                "Disabling an active material failed to release its textures")
            renderer.backdropBlurRadius = 9
            let a = Int(180 * scale), b = Int(182 * scale), y = Int(110 * scale)
            let originalContrast = abs(Int(base.channel(a, y, 0)) - Int(base.channel(b, y, 0)))
            let blurredContrast = abs(Int(blurred.channel(a, y, 0)) - Int(blurred.channel(b, y, 0)))
            try materialRequire(
                originalContrast > 70 && blurredContrast < originalContrast / 3,
                "Material failed to suppress high-frequency scene detail")
            var maxAlphaDelta = 0, outsideChanges = 0
            for py in 0..<base.height {
                for px in 0..<base.width {
                    maxAlphaDelta = max(
                        maxAlphaDelta,
                        abs(Int(base.channel(px, py, 3)) - Int(blurred.channel(px, py, 3))))
                    if !region.inset(-2).contains(
                        (Double(px) + 0.5) / scale, (Double(py) + 0.5) / scale),
                        base.pixel(px, py) != blurred.pixel(px, py)
                    {
                        outsideChanges += 1
                    }
                }
            }
            try materialRequire(
                maxAlphaDelta <= 1 && outsideChanges == 0,
                "Material accumulated alpha or changed pixels outside its bounds")
            renderer.commands = [
                .fill(Rect(0, 0, 384, 240), Ink(1, 1, 1, 0.4)), .backdrop(region, 20, 1),
            ]
            let changed = try MaterialPixels(renderer.image(size: size, scale: scale))
            try materialRequire(
                Int(changed.channel(a, y, 0)) - Int(blurred.channel(a, y, 0)) > 25,
                "Material reused stale scene pixels")
            let clip = Rect(104, 68, 168, 104)
            renderer.commands =
                pattern + [
                    .clip(Rect(108, 60, 180, 130)), .clipRounded(clip, 18),
                    .backdrop(region, 20, 1), .unclip, .unclip,
                ]
            let clipImage = try renderer.image(size: size, scale: scale),
                clipped = try MaterialPixels(clipImage)
            try materialRequire(
                clipped.pixel(Int(109 * scale), Int(69 * scale))
                    == base.pixel(Int(109 * scale), Int(69 * scale)),
                "Rounded parent clip leaked material into its corner")
            try materialRequire(
                clipped.pixel(Int(106 * scale), Int(110 * scale))
                    == base.pixel(Int(106 * scale), Int(110 * scale)),
                "Rectangular parent clip leaked material")
            renderer.commands =
                pattern + [
                    .clipRounded(clip, 18), .backdrop(region, 20, 1),
                    .fill(Rect(120, 90, 16, 16), Ink(1, 0, 0)), .unclip,
                    .fill(Rect(12, 12, 16, 16), Ink(0, 1, 0)),
                ]
            let restored = try MaterialPixels(renderer.image(size: size, scale: scale))
            try materialRequire(
                restored.channel(Int(125 * scale), Int(95 * scale), 2) > 250
                    && restored.channel(Int(16 * scale), Int(16 * scale), 1) > 250,
                "Encoder pipeline/scissor did not resume after a material")
            renderer.commands =
                pattern + [
                    .backdrop(Rect(44, 36, 180, 144), 12, 1),
                    .fill(Rect(150, 96, 52, 40), Ink(1, 1, 1)),
                    .backdrop(Rect(120, 70, 180, 130), 0, 1),
                ]
            let layeredImage = try renderer.image(size: size, scale: scale),
                layered = try MaterialPixels(layeredImage)
            try materialRequire(
                renderer.backdropPassCount == 2
                    && layered.channel(Int(176 * scale), Int(115 * scale), 3) > 160,
                "Later material failed to read the already-composited scene")
            renderer.commands =
                pattern + [
                    .backdrop(Rect(900, 900, 100, 100), 10, 1), .clip(Rect(0, 0, 1, 1)),
                    .backdrop(region, 10, 1), .unclip, .backdrop(region, 10, 0),
                ]
            _ = try renderer.image(size: size, scale: scale)
            try materialRequire(
                renderer.backdropPassCount == 0,
                "Invisible or zero-opacity markers performed material work")
            try materialRequire(
                renderer.backdropCachedTextureBytes == 0,
                "Dismissed materials retained GPU textures")
            renderer.commands = pattern + [.backdrop(region, 20, 1)]
            renderer.backdropBlurRadius = 1e-300
            let negligible = try MaterialPixels(renderer.image(size: size, scale: scale))
            try materialRequire(
                renderer.backdropPassCount == 0 && negligible.bytes == base.bytes,
                "A sub-Float radius reached the Gaussian kernel")
            renderer.backdropBlurRadius = 0
            try materialRequire(
                renderer.backdropCachedTextureBytes == 0,
                "Explicit material disable retained GPU textures")
            for (name, png) in [
                ("direct", direct), ("blurred", image), ("clipped", clipImage),
                ("layered", layeredImage),
            ] {
                try writeMaterialPNG(
                    png, to: output.appendingPathComponent("material-\(name)-\(Int(scale))x.png"))
            }
            reports.append([
                "scale": scale, "originalStripeContrast": originalContrast,
                "blurredStripeContrast": blurredContrast, "maximumAlphaDelta": maxAlphaDelta,
                "changedOutsidePixels": outsideChanges,
                "textureAllocationsBefore": allocationsBefore,
                "textureAllocationsAfterFirstBlur": allocations, "stableTextureReuse": true,
                "sceneUpdates": true, "nestedClips": true, "encoderRestoration": true,
                "orderedLayers": true, "inertMarkersSkipWork": true,
                "inactiveTexturesReleased": true, "tinyRadiusIsInert": true,
            ])
        }
        let json = try JSONSerialization.data(
            withJSONObject: ["headless": true, "desktopAPIsUsed": false, "reports": reports],
            options: [.prettyPrinted, .sortedKeys])
        try json.write(to: output.appendingPathComponent("material-checks.json"))
        print("Passed offscreen material checks at 1x/2x; wrote 8 PNGs. No desktop APIs used.")
    }
    private static func materialRequire(_ value: Bool, _ message: String) throws {
        if !value { throw MaterialCheckFailure(description: message) }
    }
    private static func writeMaterialPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
    }
}
private struct MaterialCheckFailure: Error, CustomStringConvertible { let description: String }
private struct MaterialPixels {
    let bytes: [UInt8], width: Int, height: Int
    init(_ image: CGImage) throws {
        guard image.bitsPerPixel == 32, image.bitsPerComponent == 8,
            image.alphaInfo == .premultipliedFirst, image.bytesPerRow == image.width * 4,
            let data = image.dataProvider?.data
        else { throw MaterialCheckFailure(description: "Unexpected GPU image byte format") }
        bytes = Array(data as Data)
        width = image.width
        height = image.height
    }
    func channel(_ x: Int, _ y: Int, _ channel: Int) -> UInt8 {
        bytes[(y * width + x) * 4 + channel]
    }
    func pixel(_ x: Int, _ y: Int) -> SIMD4<UInt8> {
        let i = (y * width + x) * 4
        return SIMD4(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
    }
}
