import Foundation
import Testing
import StingProtocol
@testable import StingRender

@Suite(.serialized)
struct AdvancedMermaidTests {
    static let names = [
        "koala", "return-paths", "nested-groups", "shapes-and-edges", "composite-state",
        "class-model", "nested-sequence", "parallel-sequence", "concurrent-state", "long-labels",
        "lifecycle-sequence",
    ]
    static func source(_ name: String) throws -> String {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../assets/qa/mermaid").standardizedFileURL
        return try String(
            contentsOf: directory.appendingPathComponent(name + ".mmd"), encoding: .utf8)
    }
    @Test(arguments: names)
    func advancedGrammarAndGeometry(_ name: String) throws {
        let diagram = MermaidDiagram(try Self.source(name))
        #expect(diagram.error == nil, Comment(rawValue: diagram.error ?? ""))
        #expect(diagram.nodeCount > 0)
        #expect(
            diagram.layoutProblems.isEmpty,
            Comment(rawValue: diagram.layoutProblems.joined(separator: "\n")))
        for text in diagram.geometry.text {
            #expect(
                MermaidDiagram.measuredWidth(text.text, size: text.size) <= text.rect.width + 1,
                Comment(rawValue: "Text overflows: " + text.text))
        }
    }
    @Test func nestedGroupsContainChildrenAndRemainSeparate() throws {
        let d = MermaidDiagram(try Self.source("nested-groups"))
        let outer = try #require(d.geometry.groups["Platform"]),
            inner = try #require(d.geometry.groups["Processing"])
        #expect(outer.contains(inner))
        #expect(inner.contains(try #require(d.geometry.nodes["Worker"])))
        #expect(!outer.contains(try #require(d.geometry.nodes["Browser"])))
    }
    @Test func classCardinalitiesAndGenericNamesSurvive() throws {
        let d = MermaidDiagram(try Self.source("class-model"))
        #expect(d.labels.contains("Repository<T>\n+find(String id) T\n+save(T item) void"))
        #expect(d.geometry.text.contains { $0.text == "1..*" })
        #expect(d.geometry.text.contains { $0.text == "contains" })
    }
    @Test func sequenceHasNestedFramesActivationsAndCustomNumbers() throws {
        let d = MermaidDiagram(try Self.source("nested-sequence"))
        #expect(d.error == nil)
        #expect(d.geometry.groups.count == 3)
        #expect(d.geometry.activations.count == 3)
        #expect(d.geometry.text.contains { $0.text.hasPrefix("10. ") })
        #expect(d.geometry.text.contains { $0.text.hasPrefix("20. ") })
    }
    @Test func wideDiagramsStayReadableAndOfferNavigation() throws {
        let source = "```mermaid\n" + (try Self.source("class-model")) + "\n```"
        let d = MermaidDiagram(try Self.source("class-model"))
        #expect(d.previewScale(width: 240) == 1)
        var frame = DisplayList(width: 320, height: 3000)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, 320, 3000), into: &frame)
        #expect(!frame.hits.contains { $0.accessibility.label?.hasPrefix("Pan diagram") == true })
        #expect(frame.hits.contains { $0.action == .previewNavigation && $0.value.hasPrefix("width:") })
        let viewport = try #require(frame.previewViewports?.first)
        #expect(viewport.content.width > viewport.bounds.width)
        #expect(
            !frame.commands.contains {
                if case .imagePreview = $0 { return true }
                return false
            })
        for command in frame.commands {
            if case .centerText(_, _, let size, _, _) = command { #expect(size >= 11) }
        }
    }
    @Test func nativeLinksAndModernShapesDoNotRequireScriptExecution() {
        let d = MermaidDiagram(
            "flowchart LR\nA@{ shape: hex, label: \"Validate\" } --> B>Done]\nclick A href \"https://example.invalid/docs\" \"Read docs\""
        )
        #expect(d.error == nil)
        var frame = DisplayList(width: 1000, height: 500)
        d.draw(in: Rect(0, 0, 1000, 500), into: &frame)
        #expect(
            frame.hits.contains {
                $0.action == .openLink && $0.value == "https://example.invalid/docs"
            })
        #expect(
            MermaidDiagram("flowchart LR\nA --> B\nclick A \"javascript:alert(1)\"").error != nil)
    }
    @Test func commentsAndInlineCompositeBodiesRemainStructural() {
        #expect(
            MermaidDiagram(
                "classDiagram\nnamespace App { class Item { +String id; +save() bool; } }"
            ).error == nil)
        #expect(
            MermaidDiagram("stateDiagram-v2\nstate Active {\n%% comment\n[*] --> Waiting\n}").error
                == nil)
    }
    @Test func multiplicitiesStayNearTheirEndpoints() throws {
        let d = MermaidDiagram("classDiagram\nA \"1\" --> \"many\" B : owns")
        let a = try #require(d.geometry.nodes["A"]), b = try #require(d.geometry.nodes["B"])
        let one = try #require(d.geometry.text.first { $0.text == "1" }),
            many = try #require(d.geometry.text.first { $0.text == "many" })
        func distance(_ r: Rect, _ node: Rect) -> Double {
            hypot(
                r.x + r.width / 2 - node.x - node.width / 2,
                r.y + r.height / 2 - node.y - node.height / 2)
        }
        #expect(distance(one.rect, a) < distance(one.rect, b))
        #expect(distance(many.rect, b) < distance(many.rect, a))
    }
    @Test func frameHeadingsDoNotOverlapActivationBars() throws {
        let d = MermaidDiagram(try Self.source("nested-sequence"))
        for text in d.geometry.text
        where text.text.hasPrefix("loop ·") || text.text.hasPrefix("alt ·")
            || text.text.hasPrefix("opt ·")
        {
            #expect(!d.geometry.activations.contains { MermaidDiagram.intersects(text.rect, $0) })
        }
    }
    @Test func narrowPreviewStartsOnTheFirstNode() throws {
        let d = MermaidDiagram(try Self.source("return-paths"))
        let node = try #require(d.firstNodeID.flatMap { d.geometry.nodes[$0] })
        let center = node.x + node.width / 2 - d.initialHorizontalOffset(width: 268)
        #expect(center >= 0 && center <= 268)
        #expect(d.previewScale(width: 268) == 1)
    }
    @Test func compactPreviewControlsStayInsideTheirCard() throws {
        let source = "```mermaid\n" + (try Self.source("class-model")) + "\n```"
        let layout = MarkdownLayout(source, width: 180),
            block = try #require(layout.svgBlocks.first)
        var frame = DisplayList(width: 180, height: 3000)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, 180, 3000), into: &frame)
        let card = Rect((180 - block.width) / 2, block.y, block.width, block.height)
        let controls = frame.hits.filter {
            $0.action == .svgPresentation || $0.action == .previewNavigation
                || $0.accessibility.label == "Copy Mermaid source"
        }
        #expect(controls.count == 3)
        #expect(controls.allSatisfy { card.contains($0.rect) })
        for i in controls.indices {
            for j in controls.indices where j > i {
                #expect(!MermaidDiagram.intersects(controls[i].rect, controls[j].rect))
            }
        }
    }
    @Test func destroyedLifelineEndsAtItsFinalMessage() throws {
        let d = MermaidDiagram(try Self.source("lifecycle-sequence"))
        let lifeline = try #require(d.geometry.lifelines["Worker"]),
            last = try #require(d.geometry.routes.last { $0.to == "Worker" || $0.from == "Worker" })
        let endpoint = try #require(last.points.last)
        #expect(abs(lifeline.y + lifeline.height - endpoint.y) < 0.1)
    }
    @Test func invalidAdvancedSyntaxIsNotSilentlyReinterpreted() {
        for source in [
            "flowchart LR\nsubgraph A\nsubgraph B\nX-->Y\nend", "stateDiagram-v2\nstate A {\nX-->Y",
            "sequenceDiagram\nA->>B: Hi\ndeactivate B", "flowchart LR\nA:::missing --> B",
        ] {
            #expect(MermaidDiagram(source).error != nil)
        }
    }
}
