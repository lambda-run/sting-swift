import Foundation
import Testing
import StingProtocol
import StingRender

struct ContentStateComponentTests {
    @Test(arguments: [
        Rect(17.5, 31.25, 300.5, 240), Rect(17.5, 31.25, 180, 100), Rect(17.5, 31.25, 120, 68),
        Rect(17.5, 31.25, 40, 35),
    ])
    func recoveryAndStatusStayInsideShortAndNarrowPanes(rect: Rect) throws {
        var list = DisplayList(width: 400, height: 400)
        let detail =
            "The file could not be read. Check its location and permissions, then try again. Your workspace is still available."
        UIContentState.draw(
            "Couldn’t open bytes", detail: detail, kind: .failure, in: rect,
            action: .init("Try again", .resourceRetry, value: "owner"), into: &list)
        #expect(list.hits.first?.value.contains(detail) == true)
        for hit in list.hits { #expect(rect.contains(hit.rect)) }
        if rect.height >= 68 && rect.width >= 120 {
            let retry = try #require(list.hits.first { $0.action == .resourceRetry })
            #expect(retry.rect.height == 32)
            #expect(
                list.hit(
                    x: retry.rect.x + retry.rect.width / 2, y: retry.rect.y + retry.rect.height / 2)?
                    .action == .resourceRetry)
            let status = try #require(list.hits.first { $0.action == .feedbackStatus })
            #expect(status.rect.y + status.rect.height <= retry.rect.y)
        }
    }
    @Test func loadingMovesOnlyItsIconAndHonorsReducedMotion() throws {
        func draw(_ time: Double, _ reduced: Bool = false) -> DisplayList {
            var list = DisplayList(width: 400, height: 300)
            UIContentState.draw(
                "Loading bytes…", detail: "Reading the file.", kind: .loading,
                in: Rect(0, 0, 400, 300), at: time, reduceMotion: reduced, into: &list)
            return list
        }
        func angle(_ list: DisplayList) -> Double? {
            list.commands.compactMap {
                if case .rotatedIcon(_, .spinner, _, let angle) = $0 { return angle }
                return nil
            }.first
        }
        #expect(angle(draw(0)) == 0 && angle(draw(0.25)) == UILoadingIndicator.angle(at: 0.25))
        #expect(angle(draw(0.25, true)) == 0 && angle(draw(.infinity)) == 0)
        #expect(draw(0).hits.map(\.rect) == draw(0.25).hits.map(\.rect))
    }
    @Test func failedChartHasBoundedSourceRecoveryAndFullError() throws {
        let node = ResourceNode(
            id: "chart", title: "Broken chart", content: .note(body: "{ invalid JSON"))
        let owner = PaneControlTarget("pane", "chart").encoded
        var list = DisplayList(width: 400, height: 300)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(10, 20, 300, 200), scroll: 0,
            view: .chart, owner: owner, into: &list)
        #expect(
            list.hits.contains {
                $0.action == .feedbackStatus && $0.value.hasPrefix("Couldn’t display chart.")
            })
        #expect(list.hits.first { $0.action == .resourceText }?.value == owner)
        #expect(list.textDocuments.isEmpty)
    }
    @Test func binaryFailureDoesNotMasqueradeAsLoadingAndEmptyFileIsExplained() throws {
        var node = ResourceNode(
            id: "bytes", title: "Data", content: .artifact(path: "/tmp/data.bin"))
        node.binaryPreviewConfirmed = true
        let snapshot = WorkspaceSnapshot(nodes: [node]), rect = Rect(0, 0, 300, 220)
        var list = DisplayList(width: 300, height: 220)
        RendererRegistry().draw(
            node, snapshot: snapshot, in: rect, scroll: 0, binaryError: "Permission denied",
            owner: "owner", into: &list)
        #expect(list.hits.contains { $0.action == .resourceRetry })
        #expect(
            !list.commands.contains {
                if case .rotatedIcon = $0 { return true }
                return false
            })
        list = DisplayList(width: 300, height: 220)
        HexRenderer().draw(Data(), totalBytes: 0, in: rect, scroll: 0, into: &list)
        #expect(list.hits.contains { $0.value == "Empty file. This file contains no bytes." })
        #expect(!list.hits.contains { $0.action == .hexSelect })
    }
    @Test func scrolledHexByteTargetsStayInsideViewport() {
        let rect = Rect(17.5, 31.25, 140, 73)
        var list = DisplayList(width: 300, height: 150)
        HexRenderer().draw(
            Data(repeating: 42, count: 200), totalBytes: 200, in: rect, scroll: 23.5, into: &list)
        #expect(!list.hits.isEmpty)
        for hit in list.hits {
            #expect(rect.contains(hit.rect) && hit.rect.width >= 18 && hit.rect.height >= 16)
        }
    }
    @Test func previewDiscoveryUsesTheSharedFailureAndWorkingStates() {
        let node = ResourceNode(
            id: "file", title: "Source", content: .artifact(path: "/tmp/source.txt"))
        let snapshot = WorkspaceSnapshot(nodes: [node]), rect = Rect(0, 0, 300, 220)
        var list = DisplayList(width: 300, height: 220)
        RendererRegistry().draw(
            node, snapshot: snapshot, in: rect, scroll: 0, view: .text,
            previewError: "File unavailable", owner: "owner", contentFocused: true, into: &list)
        #expect(list.hits.contains { $0.action == .resourceRetry && $0.value == "owner" })
        #expect(
            list.commands.contains {
                if case .roundedStroke(_, _, 2, let ink) = $0 { return ink.role == .accent }
                return false
            })
        list = DisplayList(width: 300, height: 220)
        RendererRegistry().draw(
            node, snapshot: snapshot, in: rect, scroll: 0, view: .text,
            previewError: "File unavailable", previewLoading: true, owner: "owner", into: &list)
        #expect(list.hits.contains { $0.value.hasPrefix("Opening resource…") })
        #expect(!list.hits.contains { $0.action == .resourceRetry })
    }

}

extension ContentStateComponentTests {
    @Test func automaticPreviewWaitsForFileClassificationBeforeShowingHex() {
        var node = ResourceNode(id: "file", title: "README", content: .artifact(path: "/tmp/README"))
        func draw(_ view: ResourceViewKind) -> DisplayList {
            var list = DisplayList(width: 400, height: 240)
            RendererRegistry().draw(node, snapshot: .init(nodes: [node]), in: Rect(0, 0, 400, 240),
                scroll: 0, view: view, into: &list)
            return list
        }
        #expect(draw(.automatic).hits.contains { $0.value.hasPrefix("Opening resource…") })
        #expect(draw(.hex).hits.contains { $0.value.hasPrefix("Loading bytes…") })
        node.binaryPreviewConfirmed = true
        #expect(draw(.automatic).hits.contains { $0.value.hasPrefix("Loading bytes…") })
        node.content = .textFile(path: "/tmp/README", body: "Hello")
        #expect(ResourceViewKind.preferred(for: node) == .text)
    }
}
