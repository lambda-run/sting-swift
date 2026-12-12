import Foundation
import Testing
import StingProtocol
@testable import StingRender

@Suite(.serialized)
struct MermaidRenderingTests {
    private let diagram = "flowchart LR\n A[Start] --> B{Ready?}\n B -->|Yes| C[Done]\n"
    @Test func sourceMarkersRoundTripWithoutInterpretingMarkup() throws {
        let source = diagram + "%% </script><script>alert('x')</script> 🐝\n"
        let marker = try #require(MermaidPreviewSource.encode(source))
        #expect(MermaidPreviewSource.decode(marker) == source)
        #expect(MermaidPreviewSource.decode("not a marker") == nil)
        #expect(MermaidPreviewSource.decode(MermaidPreviewSource.prefix + "invalid") == nil)
        #expect(MermaidPreviewSource.encode("") == nil)
        #expect(MermaidPreviewSource.encode(String(repeating: "x", count: 32_769)) == nil)
    }
    @Test(arguments: [180.0, 800])
    func fencedMermaidBecomesADiagramAndKeepsCopyableSource(_ width: Double) throws {
        let source = "Before\n```mermaid\n" + diagram + "```\nAfter"
        let layout = MarkdownLayout(source, width: width)
        #expect(layout.codeBlocks.isEmpty)
        let block = try #require(layout.svgBlocks.first)
        #expect(block.language == "Mermaid")
        #expect(MermaidPreviewSource.decode(block.source) == diagram)
        #expect(layout.text == "Before\n" + diagram + "After\n")
        var frame = DisplayList(width: width, height: 900)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, width, 900), into: &frame)
        #expect(block.diagram?.error == nil)
        #expect(block.diagram?.nodeCount == 3)
        #expect(
            !frame.commands.contains {
                if case .imagePreview = $0 { return true }
                return false
            })
        #expect(
            frame.commands.contains {
                if case .line = $0 { return true }
                return false
            })
        #expect(
            frame.hits.contains {
                $0.accessibility.label == "Copy Mermaid source" && $0.value == diagram
            })
        #expect(frame.hits.contains { $0.accessibility.label?.hasPrefix("Mermaid view:") == true })
        #expect(frame.hits.allSatisfy { Rect(0, 0, width, 900).contains($0.rect) })
    }
    @Test func codeViewKeepsSourceAndSelectionOffsets() throws {
        let source = "Before\n~~~mermaid\n" + diagram + "~~~\nAfter"
        let original = try #require(MarkdownLayout(source, width: 600).svgBlocks.first)
        defer { SVGPresentation.shared.select("preview|" + original.id) }
        SVGPresentation.shared.select("code|" + original.id)
        let layout = MarkdownLayout(source, width: 600)
        let block = try #require(layout.svgBlocks.first)
        #expect(block.mode == .code)
        #expect(block.codeLayout != nil)
        var frame = DisplayList(width: 600, height: 900)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, 600, 900), into: &frame)
        let lines = frame.textDocuments.flatMap(\.lines)
        #expect(
            lines.contains {
                $0.text.contains("flowchart LR") && $0.start == "Before\n".utf16.count
            })
    }
    @Test func literalAndIncompleteFencesStayCode() {
        for source in [
            "```text\n" + diagram + "```", "```mermaid\n" + diagram,
            "````text\n```mermaid\n" + diagram + "```\n````",
        ] {
            let layout = MarkdownLayout(source, width: 400)
            #expect(layout.svgBlocks.isEmpty)
            #expect(!layout.codeBlocks.isEmpty)
        }
    }
}

struct NativeMermaidTests {
    @Test(arguments: [
        "flowchart TD\nA[Wake up] --> B{Hungry?}\nB -->|Yes| C[Eat eucalyptus]\nC --> A\nB -->|No| D[Sleep]",
        "graph LR; A --> B --> C; A --> C",
        "flowchart TD\nsubgraph Day[Daily routine]\nA[Eat] --> B[Sleep]\nend",
        "flowchart TD\nA & B --> C & D",
        "flowchart BT\nA((Start)) --> B(Run)\nB -.-> C{Ready?}",
        "sequenceDiagram\nautonumber\nactor Human as Flight director\nparticipant Rocket\nHuman->>Rocket: Launch\nNote over Human,Rocket: Countdown complete\nalt Fuel ready\nRocket-->>Human: Liftoff\nelse Wait\nRocket-->>Human: Hold\nend",
        "classDiagram\nAnimal <|-- Duck\nAnimal : +int age\nDuck : +swim()",
        "classDiagram\nclass Animal {\n+int age\n+eat()\n}\nAnimal --> Food",
        "stateDiagram-v2\n[*] --> Loading\nLoading --> Ready: done\nReady --> [*]",
        "pie title Results\n\"Pass\" : 9\n\"Fail\" : 1",
        "flowchart LR\nA[\"Café 🐝 中文 <script>literal</script>\"] --> B[Done]",
    ])
    func diagramsProduceNativePrimitives(_ source: String) {
        let diagram = MermaidDiagram(source)
        #expect(diagram.error == nil)
        #expect(diagram.nodeCount > 0)
        #expect(diagram.width.isFinite && diagram.height.isFinite)
        for width in [180.0, 800] {
            var list = DisplayList(width: width, height: 2000)
            diagram.draw(in: Rect(0, 0, width, diagram.previewHeight(width: width)), into: &list)
            #expect(!list.commands.isEmpty)
            #expect(
                !list.commands.contains {
                    if case .imagePreview = $0 { return true }
                    return false
                })
            #expect(
                list.commands.contains {
                    if case .centerText = $0 { return true }
                    return false
                })
        }
    }
    @Test(arguments: [
        "", "not a diagram", "flowchart LR\nA[unterminated", "flowchart XX\nA --> B",
        "flowchart TD\nsubgraph Test\nA --> B", "sequenceDiagram\nA->>B:hi\nloop Never closed",
        "pie\n\"Invalid\" : -1", "flowchart TD\nclick A callCallback()",
    ])
    func invalidOrUnsupportedSyntaxShowsAnExplanation(_ source: String) {
        let diagram = MermaidDiagram(source)
        #expect(diagram.error != nil)
        var list = DisplayList(width: 400, height: 200)
        diagram.draw(in: Rect(0, 0, 400, 200), into: &list)
        #expect(!list.commands.isEmpty)
    }
    @Test func mindmapPreservesHierarchyAndLabels() {
        let source =
            "mindmap\n  root((Cool idea))\n    Explore\n      Who needs it?\n      What exists already?\n    Build\n      Tiny prototype\n      Test the core idea\n    Launch\n      Find early users"
        let diagram = MermaidDiagram(source)
        #expect(diagram.error == nil)
        #expect(diagram.nodeCount == 9)
        #expect(diagram.edgeCount == 8)
        #expect(diagram.labels.contains("Cool idea"))
        #expect(diagram.labels.contains("Who needs it?"))
        #expect(MermaidDiagram("mindmap\nA\nB").error != nil)
    }
    @Test func mindmapParentsCenterOnTheirOwnChildren() throws {
        let diagram = MermaidDiagram(
            "mindmap\n  Idea\n    Explore\n      Question one\n      Question two\n    Build\n      Prototype\n      Test"
        )
        var list = DisplayList(width: diagram.width, height: diagram.height)
        diagram.draw(in: Rect(0, 0, diagram.width, diagram.height), into: &list)
        func y(_ label: String) throws -> Double {
            try #require(
                list.commands.compactMap {
                    if case .centerText(let rect, let text, _, _, _) = $0, text == label {
                        return rect.y
                    }
                    return nil
                }.first)
        }
        #expect(try y("Question one") < y("Explore"))
        #expect(try y("Explore") < y("Question two"))
        #expect(try y("Question two") < y("Prototype"))
        #expect(try y("Prototype") < y("Build"))
        #expect(try y("Build") < y("Test"))
    }
    @Test func dashedSequenceMessagesDoNotCreatePhantomParticipants() {
        let diagram = MermaidDiagram(
            "sequenceDiagram\nparticipant User\nparticipant Sting\nUser->>Sting: Request\nSting-->>User: Reply"
        )
        #expect(diagram.error == nil)
        #expect(diagram.nodeCount == 2)
        #expect(diagram.edgeCount == 2)
        #expect(!diagram.labels.contains("Sting-"))
    }
    @Test func branchLabelsDoNotOverlap() throws {
        let diagram = MermaidDiagram("flowchart LR\nA{Ready?} -->|Yes| B[Go]\nA -->|No| C[Wait]")
        var list = DisplayList(width: 900, height: 500)
        diagram.draw(in: Rect(0, 0, 900, 500), into: &list)
        let labels = list.commands.compactMap { command -> (String, Rect)? in
            if case .centerText(let rect, let text, _, _, _) = command,
                ["Yes", "No"].contains(text)
            {
                return (text, rect)
            }
            return nil
        }
        let yes = try #require(labels.first { $0.0 == "Yes" }?.1),
            no = try #require(labels.first { $0.0 == "No" }?.1)
        let intersection = yes.clipped(to: no)
        #expect(intersection.width == 0 || intersection.height == 0)
    }
    @Test func boundedSourceAndGraphSize() {
        #expect(MermaidDiagram(String(repeating: "A", count: 32_769)).error != nil)
        let large = "flowchart TD\n" + (0..<81).map { "N\($0)[Node \($0)]" }.joined(separator: "\n")
        #expect(MermaidDiagram(large).error != nil)
    }
}
