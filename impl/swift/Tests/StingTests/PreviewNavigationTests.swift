import Foundation
import Testing
@testable import StingRender

struct PreviewNavigationTests {
    @Test func panningClampsToTheImageAndZoomKeepsItsAnchor() {
        let id = UUID().uuidString
        let viewport = Rect(0, 0, 300, 200)
        let region = PreviewViewport(
            id: id, bounds: viewport, visible: viewport, content: Rect(0, 0, 600, 400))
        let navigation = PreviewNavigation.shared
        #expect(navigation.pan(region, dx: -150, dy: -100))
        #expect(navigation.zoom(region, by: 2, atX: 150, y: 100))
        #expect(navigation.frame(in: region) == Rect(-450, -300, 1200, 800))
        #expect(navigation.pan(region, dx: -10_000, dy: -10_000))
        #expect(navigation.frame(in: region) == Rect(-900, -600, 1200, 800))

        var frame = DisplayList(width: 300, height: 200)
        frame.addPreviewViewport(region)
        #expect(navigation.select("fit|" + id, in: frame))
        #expect(navigation.frame(in: region) == viewport)
        #expect(!navigation.pan(region, dx: 50, dy: 50))
    }

    @Test func widthsResizeImagesAndReflowMermaidBlocksInTheDocument() throws {
        let code = "flowchart LR\nA --> B\n"
        let source = try #require(MermaidPreviewSource.encode(code))
        let id = "block:" + String(source.hashValue)
        let markdown = "```mermaid\n" + code + "```\n\nAfter"
        let bounds = Rect(0, 0, 900, 1200)
        let imagePath = "/tmp/" + UUID().uuidString + ".png"
        func drawDiagram() -> DisplayList {
            var list = DisplayList(width: bounds.width, height: bounds.height)
            MarkdownRenderer().draw(markdown: markdown, in: bounds, into: &list)
            return list
        }
        func drawImage() -> DisplayList {
            var list = DisplayList(width: bounds.width, height: bounds.height)
            UIImagePreview.draw(.ready(key: "image", width: 600, height: 400),
                source: imagePath, in: bounds, into: &list)
            return list
        }
        var diagrams: [Double] = [], images: [Double] = []
        for width in [.small, .medium, .full] as [PreviewNavigation.Width] {
            #expect(PreviewNavigation.shared.select("width:" + width.rawValue + "|" + id, in: drawDiagram()))
            #expect(PreviewNavigation.shared.select(
                "width:" + width.rawValue + "|image:" + imagePath, in: drawImage()))
            let diagram = drawDiagram(), image = drawImage()
            diagrams.append(try #require(diagram.previewViewports?.first).bounds.width)
            images.append(try #require(image.previewViewports?.first).bounds.width)
            #expect(diagram.textDocuments.contains { $0.text.contains("After") })
        }
        #expect(diagrams == [418, 635, 852])
        #expect(images == [450, 675, 900])
    }
}
