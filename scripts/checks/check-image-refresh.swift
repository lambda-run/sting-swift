import StingAppKit
import AppKit
import ImageIO
import UniformTypeIdentifiers
import StingRender

@MainActor private final class InvalidationProbe: NSView {
    private var requested = false
    override var needsDisplay: Bool {
        get { requested }
        set {
            requested = newValue
            super.needsDisplay = newValue
        }
    }
}

@main enum ImageRefreshCheck {
    @MainActor static func main() async {
        do {
            try await check()
            print(
                "PASS: continuously visible image refreshes, unchanged files stay quiet, hidden images stop checking"
            )
        } catch {
            print("FAIL: \(error.localizedDescription)")
            exit(1)
        }
    }
    @MainActor static func check() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-image-refresh-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("image.png")
        try write(file, width: 80, height: 40)
        let controller = ImagePreviewController(),
            parent = InvalidationProbe(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        defer { controller.close() }
        var prepared: [String: ImagePreviewPixels] = [:]
        func draw(_ visible: Bool = true) -> DisplayList {
            var list = DisplayList(width: 400, height: 300)
            if visible { list.commands = [.imagePreview(Rect(10, 10, 300, 200), file.path, true)] }
            controller.update(
                &list, in: parent, at: ProcessInfo.processInfo.systemUptime, reduceMotion: true
            ) { prepared[$1] = $0 }
            return list
        }
        try await wait("initial image did not load") {
            draw().hits.contains { $0.accessibility.label?.contains("80 by 40") == true }
        }
        let originalKeys = Set(prepared.keys)
        parent.needsDisplay = false
        try write(file, width: 120, height: 60)
        // No draw, selection, scrolling, or visibility transition occurs during this wait.
        try await wait("visible image did not notice the file replacement") { parent.needsDisplay }
        let refreshed = draw()
        guard
            refreshed.hits.contains(where: { $0.accessibility.label?.contains("120 by 60") == true }
            ),
            !Set(prepared.keys).subtracting(originalKeys).isEmpty,
            prepared.values.contains(where: { $0.width == 120 && $0.height == 60 })
        else {
            throw NSError(
                domain: "ImageRefresh", code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey: "replacement did not produce new pixels and metadata"
                ])
        }
        parent.needsDisplay = false
        try await Task.sleep(for: .milliseconds(1300))
        guard !parent.needsDisplay else {
            throw NSError(
                domain: "ImageRefresh", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "unchanged image triggered redraw"])
        }
        _ = draw(false)
        parent.needsDisplay = false
        try write(file, width: 160, height: 80)
        try await Task.sleep(for: .milliseconds(1300))
        guard !parent.needsDisplay else {
            throw NSError(
                domain: "ImageRefresh", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "hidden image triggered refresh"])
        }
        try await wait("returning image did not refresh") {
            draw().hits.contains { $0.accessibility.label?.contains("160 by 80") == true }
        }
        controller.close()
        parent.needsDisplay = false
        try write(file, width: 200, height: 100)
        try await Task.sleep(for: .milliseconds(1300))
        guard !parent.needsDisplay else {
            throw NSError(
                domain: "ImageRefresh", code: 6,
                userInfo: [NSLocalizedDescriptionKey: "closed controller triggered refresh"])
        }
    }
    @MainActor static func wait(_ message: String, _ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(
            domain: "ImageRefresh", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func write(_ url: URL, width: Int, height: Int) throws {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "ImageRefresh", code: 5)
        }
        try (data as Data).write(to: url, options: .atomic)
    }
}
