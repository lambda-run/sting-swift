import Foundation
import Testing
import StingRender

struct DocumentLinkTests {
    private let destination = "https://example.invalid/shared"
    @Test func wrappedStyledLinksHaveOneLogicalTargetAndRepeatedDestinationsRemainDistinct() throws
    {
        let label = "Read the **complete** document with café 👩🏽‍💻 and all of the details"
        let source = "[\(label)](\(destination))\n\n[Second reference](\(destination))"
        var identifiers: [[String?]] = []
        for width in [180.0, 820] {
            var frame = DisplayList(width: width, height: 2000)
            MarkdownRenderer().draw(
                markdown: source, in: Rect(0, 0, width, 2000), namespace: "note", into: &frame)
            let parts = frame.hits.filter(UIDocumentControls.isLink),
                links = UIDocumentControls.navigation(parts)
            #expect(links.count == 2 && links[0].value == links[1].value)
            #expect(links[0].keyboardID != links[1].keyboardID)
            #expect(links[0].accessibility.label == label.replacingOccurrences(of: "**", with: ""))
            #expect(links[1].accessibility.label == "Second reference")
            if width == 180 {
                #expect(
                    parts.count > 2
                        && parts.filter { $0.keyboardID == links[0].keyboardID }.count > 1)
            }
            #expect(
                parts.allSatisfy {
                    Rect(0, 0, width, 2000).contains($0.rect) && $0.rect.height >= 12
                })
            var focus = frame
            for part in parts where part.keyboardID == links[0].keyboardID {
                UIDocumentControls.focus(part, among: parts, into: &focus)
            }
            let outlines = focus.commands.filter {
                if case .roundedStroke(_, 4, 2, let ink) = $0 { ink.role == .accent } else { false }
            }
            #expect(outlines.count == 1)
            identifiers.append(links.map(\.keyboardID))
        }
        #expect(identifiers[0] == identifiers[1])
    }
    @Test func documentNavigationFollowsReadingOrderAcrossLinksAndCode() {
        let source =
            "[Before](\(destination))\n\n```swift\nlet value = 42\n```\n\n[After](https://example.invalid/after)"
        var frame = DisplayList(width: 400, height: 600)
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, 400, 600), namespace: "note", into: &frame)
        let actions = UIDocumentControls.navigation(
            frame.hits.filter(UIDocumentControls.isNavigable))
        #expect(actions.map(\.action) == [.openLink, .copyText, .openLink])
        #expect(
            actions.first?.accessibility.label == "Before"
                && actions.last?.accessibility.label == "After")
        var focused = frame
        for part in frame.hits where part.keyboardID == actions[0].keyboardID {
            UIDocumentControls.focus(part, into: &focused)
        }
        #expect(
            focused.commands.contains {
                if case .roundedStroke(_, 4, 2, let ink) = $0 { ink.role == .accent } else { false }
            })
    }
    @Test func scrolledLinksRetainIdentityAndChangedDestinationsCannotReuseFocus() throws {
        let source =
            "[Beginning](\(destination))\n\n"
            + String(repeating: "Some text to read.\n\n", count: 50)
            + "[End](https://example.invalid/end)"
        func render(_ text: String, height: Double, scroll: Double) -> DisplayList {
            var frame = DisplayList(width: 300, height: height)
            MarkdownRenderer().draw(
                markdown: text, in: Rect(0, 0, 300, height), scroll: scroll, namespace: "note",
                into: &frame)
            return frame
        }
        let all = UIDocumentControls.navigation(
            render(source, height: 6000, scroll: 0).hits.filter(UIDocumentControls.isLink))
        let bottom = UIDocumentControls.navigation(
            render(source, height: 180, scroll: 1_000_000).hits.filter(UIDocumentControls.isLink))
        #expect(all.count == 2 && bottom.count == 1 && bottom[0].keyboardID == all[1].keyboardID)
        let changed = UIDocumentControls.navigation(
            render(
                source.replacingOccurrences(
                    of: "https://example.invalid/end", with: "https://example.invalid/replaced"),
                height: 180, scroll: 1_000_000
            ).hits.filter(UIDocumentControls.isLink))
        #expect(changed[0].keyboardID != bottom[0].keyboardID)
        let sourceChangedNamespace: DisplayList = {
            var frame = DisplayList(width: 300, height: 6000)
            MarkdownRenderer().draw(
                markdown: source, in: Rect(0, 0, 300, 6000), namespace: "other", into: &frame)
            return frame
        }()
        #expect(
            sourceChangedNamespace.hits.first(where: UIDocumentControls.isLink)?.keyboardID
                != all[0].keyboardID)
    }
}
