import StingAppKit
import AppKit
import MetalKit
import ImageIO
import StingRender

@main enum RichMarkupCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        // Inspect shipped runtime assets, not offline fixture generators or build scripts.
        let assets = root.appendingPathComponent("assets")
        if let files = FileManager.default.enumerator(at: assets, includingPropertiesForKeys: nil) {
            for case let file as URL in files {
                precondition(
                    !["js", "mjs", "cjs"].contains(file.pathExtension.lowercased()),
                    "JavaScript runtime asset found: \(file.path)")
            }
        }
        let output =
            CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") })
            ?? "dist/previews/rich-markup"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device, appearance: Appearance())
        let diagrams: [(String, String)] = [
            (
                "mindmap",
                "mindmap\n  root((Cool idea))\n    Explore\n      Who needs it?\n      What exists already?\n      What makes it different?\n    Build\n      Tiny prototype\n      Test the core idea\n      Improve the design\n    Launch\n      Find early users\n      Gather feedback\n      Measure results"
            ),
            (
                "koala",
                "flowchart TD\nWake[Wake up] --> Hungry{Hungry?}\nHungry -->|Yes| Eat[Eat eucalyptus]\nHungry -->|No| Nap[Take a nap]\nEat --> Nap\nNap --> Wake"
            ),
            (
                "launch",
                "sequenceDiagram\nautonumber\nactor Director\nparticipant Rocket\nDirector->>Rocket: Begin countdown\nRocket-->>Director: All systems ready\nDirector->>Rocket: Launch!"
            ),
            (
                "flowchart",
                "flowchart LR\nA[Question] --> B{23 people?}\nB -->|Yes| C[253 pairs]\nB -->|No| D[Count pairs]"
            ),
            (
                "sequence",
                "sequenceDiagram\nparticipant User\nparticipant Sting\nUser->>Sting: Render Mermaid\nSting-->>User: Diagram preview"
            ),
            ("class", "classDiagram\nAnimal <|-- Duck\nAnimal : +int age\nDuck : +swim()"),
            ("state", "stateDiagram-v2\n[*] --> Loading\nLoading --> Ready\nReady --> [*]"),
            ("pie", "pie title Results\n\"Pass\" : 9\n\"Fail\" : 1"),
            ("unicode", "flowchart TD\nA[\"Café 🐝 中文\"] --> B[\"Done\"]"),
            (
                "literal-html",
                "flowchart LR\nA[\"&lt;script&gt;alert(1)&lt;/script&gt;\"] --> B[Safe]"
            ),
        ]
        var examples = diagrams
        let fixtureDirectory = root.appendingPathComponent("assets/qa/mermaid")
        for file in try FileManager.default.contentsOfDirectory(
            at: fixtureDirectory, includingPropertiesForKeys: nil
        ).filter({ $0.pathExtension == "mmd" }).sorted(by: {
            $0.lastPathComponent < $1.lastPathComponent
        }) {
            examples.append(
                (
                    "advanced-" + file.deletingPathExtension().lastPathComponent,
                    try String(contentsOf: file, encoding: .utf8)
                ))
        }
        var report: [String] = [], failures: [String] = []
        for (name, source) in examples {
            let diagram = MermaidDiagram(source)
            if let error = diagram.error {
                failures.append(name + ": " + error)
                continue
            }
            if !diagram.layoutProblems.isEmpty {
                failures.append(name + ": " + diagram.layoutProblems.joined(separator: "; "))
            }
            for theme in [ColorTheme.sting, .light] {
                var appearance = Appearance()
                appearance.theme = theme
                let renderer = try MetalBackend(device: device, appearance: appearance)
                for size in [320.0, 860, diagram.width + 52] {
                    let full = size == diagram.width + 52, label = full ? "full" : String(Int(size))
                    let filename = "\(name)-\(theme.rawValue)-\(label).png"
                    let image = try exportDiagram(
                        diagram, renderer: renderer, width: size,
                        output: URL(fileURLWithPath: output).appendingPathComponent(filename))
                    if full, name.hasPrefix("advanced-") {
                        if theme == .light {
                            let dark = URL(fileURLWithPath: output).appendingPathComponent(
                                "\(name)-sting-full.png")
                            if (compare(image, baseline: dark) ?? 0) <= 0.005 {
                                failures.append(
                                    filename + ": image comparator failed to reject a changed theme"
                                )
                            }
                        }
                        let baseline = fixtureDirectory.appendingPathComponent("baselines")
                            .appendingPathComponent(filename)
                        if CommandLine.arguments.contains("--approve"),
                            diagram.layoutProblems.isEmpty
                        {
                            try FileManager.default.createDirectory(
                                at: baseline.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
                            try Data(
                                contentsOf: URL(fileURLWithPath: output).appendingPathComponent(
                                    filename)
                            ).write(to: baseline)
                        } else if !CommandLine.arguments.contains("--review"),
                            !CommandLine.arguments.contains("--approve")
                        {
                            if FileManager.default.fileExists(atPath: baseline.path) {
                                if let difference = compare(image, baseline: baseline),
                                    difference > 0.005
                                {
                                    failures.append(
                                        filename + ": visual baseline changed "
                                            + String(format: "%.2f%%", difference * 100))
                                }
                            } else {
                                failures.append(filename + ": missing approved visual baseline")
                            }
                        }
                    }
                    if full {
                        report.append(
                            "<article><h2>\(escape(name)) · \(theme.title)</h2><p>\(diagram.nodeCount) nodes · \(diagram.edgeCount) connections · \(diagram.layoutProblems.count) geometry problems</p><a href='\(filename)'><img src='\(filename)' loading='lazy'></a><details><summary>Source</summary><pre>\(escape(source))</pre></details></article>"
                        )
                    }
                }
            }
            if name == "advanced-return-paths" {
                try export(
                    markdown: "```mermaid\n" + source + "\n```", name: "preview-controls",
                    renderer: renderer, output: output)
            }
            print(
                "CHECK \(name): \(diagram.nodeCount) nodes, \(diagram.edgeCount) connections, \(diagram.layoutProblems.count) geometry problems"
            )
        }
        let html =
            "<!doctype html><meta charset='utf-8'><title>Native Mermaid visual regression gallery</title><style>body{font:15px system-ui;margin:32px;background:#151719;color:#eef1f4}main{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:24px}article{padding:16px;background:#25282c;border-radius:12px}img{width:100%;height:auto;background:#fff}pre{white-space:pre-wrap;font-size:12px}a{color:#7ee4d1}</style><h1>Native Mermaid: syntax and visual regression gallery</h1><p>Images are drawn by Sting’s production renderer. Narrow and wide captures accompany each full diagram. No JavaScript is used.</p><main>"
            + report.joined() + "</main>"
        try html.write(
            to: URL(fileURLWithPath: output).appendingPathComponent("index.html"), atomically: true,
            encoding: .utf8)
        if !failures.isEmpty {
            print(failures.joined(separator: "\n"))
            throw NSError(
                domain: "MermaidQuality", code: 1,
                userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "\n")])
        }
        for source in ["not a diagram", "flowchart LR\nA[unterminated"] {
            precondition(MermaidDiagram(source).error != nil, "Invalid diagram accepted")
        }
        let math = #"""
            # LaTeX rendering regression gallery

            With 23 people, there are
            \[
            \binom{23}{2}=\frac{23\cdot22}{2}=\boxed{253}
            \]
            possible pairs.

            Inline: $E=mc^2$ and \(\sqrt{x^2+1}\).

            \[
            \begin{aligned}a&=b+c\\d&=\frac{1}{2}\end{aligned}
            \]

            \[
            A=\begin{pmatrix}1&2\\3&4\end{pmatrix}
            \]

            \[
            |x|=\begin{cases}x&\text{if }x\geq0\\-x&\text{otherwise}\end{cases}
            \]
            """#
        try export(markdown: math, name: "latex", renderer: renderer, output: output)
        print("PASS invalid input; exported real renderer images to \(output)")
    }
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
            of: "<", with: "&lt;"
        ).replacingOccurrences(of: ">", with: "&gt;")
    }
    @MainActor static func exportDiagram(
        _ diagram: MermaidDiagram, renderer: MetalBackend, width: Double, output: URL
    ) throws -> CGImage {
        let height = diagram.previewHeight(width: width - 52) + 36
        var frame = DisplayList(width: width, height: height)
        frame.fill(Rect(0, 0, width, height), .background)
        diagram.draw(in: Rect(26, 18, width - 52, height - 36), into: &frame)
        renderer.frame = frame
        let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: output)
        return image
    }
    static func compare(_ image: CGImage, baseline: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(baseline as CFURL, nil),
            let old = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return 1 }
        guard image.width == old.width, image.height == old.height else { return 1 }
        func pixels(_ image: CGImage) -> [UInt8] {
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Array(
                UnsafeBufferPointer(
                    start: context.data!.assumingMemoryBound(to: UInt8.self),
                    count: image.width * image.height * 4))
        }
        let a = pixels(image), b = pixels(old)
        var changed = 0
        for i in stride(from: 0, to: a.count, by: 4) {
            if (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > 18 }) {
                changed += 1
            }
        }
        return Double(changed) / Double(image.width * image.height)
    }
    @MainActor static func export(
        markdown: String, name: String, renderer: MetalBackend, output: String
    ) throws {
        for width in [320.0, 860] {
            let height = MarkdownRenderer.height(markdown: markdown, width: width) + 32
            var frame = DisplayList(width: width, height: height)
            frame.fill(Rect(0, 0, width, height), .background)
            MarkdownRenderer().draw(
                markdown: markdown, in: Rect(0, 16, width, height - 16), into: &frame)
            renderer.frame = frame
            let rendered = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
            let data = NSBitmapImageRep(cgImage: rendered).representation(
                using: .png, properties: [:])!
            try data.write(
                to: URL(fileURLWithPath: output).appendingPathComponent("\(name)-\(Int(width)).png")
            )
        }
    }
}
