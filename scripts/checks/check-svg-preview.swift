import StingAppKit
import AppKit
import MetalKit
import StingRender

@main enum SVGPreviewCheck {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device)
        let source = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 160">
              <defs>
                <linearGradient id="sky" x2="1" y2="1">
                  <stop stop-color="#8176ff"/>
                  <stop offset="1" stop-color="#e578e6"/>
                </linearGradient>
              </defs>
              <rect width="240" height="160" rx="24" fill="#101329"/>
              <circle cx="120" cy="80" r="48" fill="url(#sky)"/>
              <path d="M50 120 Q120 30 190 120" fill="none" stroke="#7ef6d4"/>
            </svg>
            """
        let markdown = "```svg\n" + source + "\n```"
        let encoded = SVGPreviewSource.encode(source + "\n")!, id = String(encoded.hashValue)
        let output = CommandLine.arguments.dropFirst().first ?? "dist/previews/svg-switcher"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        guard case .ready(let decoded) = ImagePreviewLoader.load(encoded) else {
            fatalError("SVG decode failed")
        }
        renderer.prepareImage(decoded.pixels, key: "svg-check")
        for mode in SVGPresentation.Mode.allCases {
            SVGPresentation.shared.select(mode.rawValue + "|" + id)
            let width = 800.0,
                height = MarkdownRenderer.height(markdown: markdown, width: width) + 32
            var frame = DisplayList(width: width, height: height)
            frame.fill(Rect(0, 0, width, height), .background)
            MarkdownRenderer().draw(
                markdown: markdown, in: Rect(0, 16, width, height - 16), into: &frame)
            frame.commands = frame.commands.flatMap { command -> [DrawCommand] in
                guard case .imagePreview(let rect, let source, _) = command else {
                    return [command]
                }
                var image = DisplayList(width: width, height: height)
                UIImagePreview.draw(
                    .ready(key: "svg-check", width: decoded.width, height: decoded.height),
                    source: source, in: rect, controls: false, into: &image)
                return image.commands
            }
            renderer.frame = frame
            let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
            let data = NSBitmapImageRep(cgImage: image).representation(
                using: .png, properties: [:])!
            try data.write(
                to: URL(fileURLWithPath: output).appendingPathComponent(mode.rawValue + ".png"))
        }
        print("Exported all four SVG presentations to \(output)")
    }
}
