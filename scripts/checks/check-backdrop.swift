import StingAppKit
import AppKit
import Metal
import CoreVideo
import CoreMedia

@main enum BackdropCheck {
    @MainActor static func main() async throws {
        checkOverview()
        checkCaptureRate()
        let display = CGSize(width: 2060, height: 1328)
        let broadBlurSize = BackdropResolution.captureSize(display: display, radius: 40)
        precondition(broadBlurSize == CGSize(width: 1030, height: 664))
        precondition(BackdropResolution.pixelRadius(40, display: display, pixels: broadBlurSize) == 20)
        precondition(BackdropResolution.captureSize(display: display, radius: 5) == display)
        precondition(BackdropResolution.pixelRadius(5, display: display, pixels: display) == 5)
        print("Broad blur uses one quarter of the pixels and preserves its point radius")
        let filter = try BackdropFilter()
        let width = 512, height = 128
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        let source = filter.device.makeTexture(descriptor: descriptor)!
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<(width / 2) {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
            }
        }
        source.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
            withBytes: pixels, bytesPerRow: width * 4)
        var widths: [Int] = []
        for radius in [0.0, 2.0, 10.0, 40.0] {
            let command = filter.queue.makeCommandBuffer()!
            let frame = try filter.encode(source, radius: radius, command: command)
            let readback = filter.device.makeBuffer(
                length: pixels.count, options: .storageModeShared)!
            let blit = command.makeBlitCommandEncoder()!
            blit.copy(
                from: frame.texture, sourceSlice: 0, sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: readback, destinationOffset: 0, destinationBytesPerRow: width * 4,
                destinationBytesPerImage: pixels.count)
            blit.endEncoding()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                command.addCompletedHandler { _ in continuation.resume() }
                command.commit()
            }
            if let error = command.error { throw error }
            let result = readback.contents().bindMemory(to: UInt8.self, capacity: pixels.count)
            let ramp = (0..<width).filter {
                let value = result[(64 * width + $0) * 4]
                return value > 25 && value < 230
            }.count
            precondition(
                stride(from: 3, to: pixels.count, by: 4).allSatisfy { result[$0] == 255 },
                "Blur must not alter opacity, including display edges")
            if radius == 0 {
                precondition(
                    pixels.indices.allSatisfy { pixels[$0] == result[$0] },
                    "Zero radius must be an exact copy")
            }
            widths.append(ramp)
            print("radius \(radius): edge transition \(ramp) px; opacity unchanged")
        }
        precondition(
            widths == widths.sorted() && Set(widths).count == widths.count,
            "Larger radii must produce progressively softer edges")

        // Exercise the capture bridge as well as the compute kernel.
        var pixelBuffer: CVPixelBuffer?
        let attributes =
            [
                kCVPixelBufferMetalCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [:],
            ] as CFDictionary
        precondition(
            CVPixelBufferCreate(
                nil, width, height, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer)
                == kCVReturnSuccess)
        CVPixelBufferLockBaseAddress(pixelBuffer!, [])
        let base = CVPixelBufferGetBaseAddress(pixelBuffer!)!
        for y in 0..<height {
            pixels.withUnsafeBytes { bytes in
                base.advanced(by: y * CVPixelBufferGetBytesPerRow(pixelBuffer!))
                    .copyMemory(
                        from: bytes.baseAddress!.advanced(by: y * width * 4), byteCount: width * 4)
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer!, [])
        let frame = try await filter.render(pixelBuffer!, radius: 10)
        precondition(frame.texture.width == width && frame.texture.height == height)
        print("Capture IOSurface → Metal compute → retained texture passed")
    }

    static func checkOverview() {
        let dock: pid_t = 50, windowManager: pid_t = 51
        func window(_ owner: pid_t, _ layer: Int) -> [String: Any] {
            [
                kCGWindowOwnerPID as String: NSNumber(value: owner),
                kCGWindowLayer as String: NSNumber(value: layer),
            ]
        }
        func isOverview(_ windows: [[String: Any]]) -> Bool {
            BackdropOverview.containsSurface(in: windows, dock: dock, windowManager: windowManager)
        }
        precondition(!isOverview([window(dock, 20), window(windowManager, 17), window(52, 18)]))
        precondition(isOverview([window(dock, 18)]))
        precondition(isOverview([window(windowManager, 19)]))

        let opened = ContinuousClock.now
        var overview = BackdropOverview()
        precondition(!overview.update(false, at: opened) && !overview.isVisible)
        precondition(overview.update(true, at: opened) && overview.isVisible)
        precondition(!overview.update(false, at: opened + .milliseconds(100)))
        precondition(!overview.update(true, at: opened + .milliseconds(200)))
        precondition(!overview.update(false, at: opened + .milliseconds(300)))
        precondition(!overview.update(nil, at: opened + .milliseconds(500)) && overview.isVisible)
        precondition(overview.update(false, at: opened + .milliseconds(500)) && !overview.isVisible)
        print("Mission Control surface detection and transition checks passed")

        // A resized thumbnail on a display to the left of the main one.
        // Applying the compositor's transform to the crop must put the
        // display texture back at the display origin in both drag positions.
        let display = CGRect(x: -1440, y: -200, width: 1440, height: 900)
        let appWindow = CGRect(x: 100, y: 120, width: 800, height: 600)
        let view = CGRect(x: 110, y: 140, width: 780, height: 560)
        let thumbnail = CGRect(x: -900, y: 200, width: 400, height: 240)
        for dragDelta in [CGPoint.zero, CGPoint(x: 200, y: -80)] {
            let moved = thumbnail.offsetBy(dx: dragDelta.x, dy: dragDelta.y)
            let placement = BackdropOverview.texturePlacement(
                display: display, view: view, window: appWindow, thumbnail: moved)!
            let scaleX = moved.width / appWindow.width
            let scaleY = moved.height / appWindow.height
            let displayed = CGRect(
                x: moved.minX + (placement.minX + view.minX - appWindow.minX) * scaleX,
                y: moved.minY + (placement.minY + view.minY - appWindow.minY) * scaleY,
                width: placement.width * scaleX, height: placement.height * scaleY)
            precondition(displayed == display, "The blur must stay anchored to the display")
        }
        precondition(
            BackdropOverview.texturePlacement(
                display: display, view: view, window: appWindow, thumbnail: .zero) == nil)
        print("Mission Control blur crop stays aligned through scaling and dragging")
    }

    static func checkCaptureRate() {
        let economical = BackdropCaptureRate(.economical, displayMaximum: 120)
        let smooth = BackdropCaptureRate(.smooth, displayMaximum: 120)
        let adaptive = BackdropCaptureRate(.adaptive, displayMaximum: 120)
        let capped = BackdropCaptureRate(.adaptive, displayMaximum: 144)
        precondition(economical.minimumFrameInterval == CMTime(value: 1, timescale: 30))
        precondition(smooth.minimumFrameInterval == CMTime(value: 1, timescale: 60))
        precondition(adaptive.limit == 120 && adaptive.minimumFrameInterval == .zero)
        precondition(capped.minimumFrameInterval == CMTime(value: 1, timescale: 120))
        precondition(BackdropCaptureRate(.adaptive, displayMaximum: 60).limit == 60)
        let counter = BackdropCaptureCounter()
        counter.record(at: 10)
        for frame in 1...30 { counter.record(at: 10 + Double(frame) / 30) }
        precondition(counter.label(at: 11, limit: 60) == "Capture · 30/60 FPS")
        precondition(counter.label(at: 12, limit: 60) == "Capture · 0/60 FPS")
        counter.recordFilter(at: 11, gpuDuration: 0.002)
        counter.recordFilter(at: 11.5, gpuDuration: nil)
        precondition(counter.filterLabel(at: 11.5) == "Filter · 2 FPS · GPU 2.0 ms")
        precondition(counter.filterLabel(at: 12.5) == "Filter · 0 FPS · GPU –")
        print("Capture and filter intervals, GPU duration and idle reporting passed")
    }
}
