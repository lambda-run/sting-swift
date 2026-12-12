import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

struct RenderAuditRefactorTests {
    @Test func clippingPreservesEarlierHitsAndMetadataWhileApplyingPerControlMinimums() {
        var list = DisplayList(width: 100, height: 100)
        list.hits.append(HitRegion(Rect(-10, -10, 5, 5), .choose, "earlier"))
        var button = HitRegion(
            Rect(80, 10, 40, 30), .editorSave, "save", accessibility: .init(label: "Save edits"))
        button.keyboardID = "save-key"
        list.hits.append(button)
        list.hits.append(HitRegion(Rect(90, 50, 30, 30), .feedbackStatus, "status"))
        list.hits.append(HitRegion(Rect(100, 0, 30, 30), .choose, "outside"))
        list.clipHits(from: 1, to: Rect(0, 0, 120, 120)) { hit in
            hit.action == .editorSave ? (20, 24) : (1, 1)
        }
        #expect(list.hits.map(\.value) == ["earlier", "save", "status"])
        #expect(list.hits[0].rect == Rect(-10, -10, 5, 5))
        #expect(list.hits[1].rect == Rect(80, 10, 20, 30))
        #expect(list.hits[1].keyboardID == "save-key")
        #expect(list.hits[1].accessibility.label == "Save edits")
        list.clipHits(from: 1, to: Rect(0, 0, 99, 100)) { hit in
            hit.action == .editorSave ? (20, 24) : (1, 1)
        }
        #expect(list.hits.map(\.value) == ["earlier", "status"])
    }

    @Test func controlTargetsPreserveWireShapeAndRejectMalformedValues() {
        let owner = PaneControlTarget("pane", "item")
        #expect(owner.encoded == #"{"itemID":"item","paneID":"pane"}"#)
        #expect(PaneControlTarget.decode(owner.encoded) == owner)
        let byte = HexByteTarget(owner: owner, offset: 7)
        #expect(byte.encoded == #"{"offset":7,"owner":{"itemID":"item","paneID":"pane"}}"#)
        #expect(HexByteTarget.decode(byte.encoded) == byte)
        let media = MediaControlTarget("file with 🐝.wav", .audio)
        #expect(MediaControlTarget.decode(media.encoded) == media)
        #expect(PaneControlTarget.decode("{}") == nil)
        #expect(HexByteTarget.decode(#"{"owner":{},"offset":"seven"}"#) == nil)
        #expect(MediaControlTarget.decode("invalid") == nil)
    }

    @Test func galleryCyclesVisitEveryNamedScenarioAndRetryStartsLoading() {
        var state = UILibraryState()
        for expected in UILibraryState.ContentScenario.allCases {
            #expect(state.contentState == expected)
            let activated = state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "content.next"))
            #expect(activated)
        }
        #expect(state.contentState == .failure)
        _ = state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "content.retry"))
        #expect(state.contentState == .loading)
        for expected in UILibraryState.ResponseScenario.allCases {
            #expect(state.responseState == expected)
            _ = state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "response.next"))
        }
        #expect(state.responseState == .thinking)
        for expected in UILibraryState.DocumentScenario.allCases {
            #expect(state.documentState == expected)
            _ = state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "document.next"))
        }
        #expect(state.documentState == .formatted)
        for expected in UILibraryState.ChartScenario.allCases {
            #expect(state.chartState == expected)
            _ = state.activate(HitRegion(Rect(0, 0, 1, 1), .choose, "chart.next"))
        }
        #expect(state.chartState == .activity)
    }
}
