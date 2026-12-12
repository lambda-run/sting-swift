import Foundation
import Testing
import StingProtocol
import StingRender

struct DocumentPreparationTests {
    private func source() -> String {
        "# " + UUID().uuidString
            + "\n\n```swift\n\tlet bee = \"café 👩🏽‍💻\"\n```\n\n[Read the guide](https://example.invalid/guide)\n\n"
            + String(
                repeating: "A readable paragraph with **emphasis**, code and Unicode café.\n\n",
                count: 180)
    }
    private func draw(
        _ text: String, width: Double = 600, prepared: MarkdownRenderer.Prepared? = nil,
        deferred: Bool = true
    ) -> DisplayList {
        var list = DisplayList(width: 900, height: 500)
        UIDocumentPreview.draw(
            text, resourceID: "document", prepared: prepared, defersPreparation: deferred,
            preparationID: "owner", in: Rect(10, 20, width, 400), into: &list)
        return list
    }
    @Test func coldLargeDocumentsEmitPreparationWithoutMeasuringTheirText() {
        let text = source(), list = draw(text)
        #expect(MarkdownRenderer.cached(markdown: text, width: 600) == nil)
        #expect(
            list.textDocuments.isEmpty && !list.hits.contains(where: UIDocumentControls.isNavigable)
        )
        #expect(list.hits.contains { $0.value.hasPrefix("Preparing document…") })
        #expect(list.documentPreparations?.first?.id == "owner")
        #expect(
            list.documentPreparations?.first?.source == text
                && list.documentPreparations?.first?.width == 600)
    }
    @Test func preparedAndSynchronousReadersShareExactDrawingSelectionAndControls() async throws {
        let text = source(), preparer = DocumentPreparer()
        let prepared = try #require(await preparer.prepare(source: text, width: 600))
        let ready = draw(text, prepared: prepared), synchronous = draw(text, deferred: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(ready.commands) == encoder.encode(synchronous.commands))
        #expect(
            ready.textDocuments.first?.text == prepared.text
                && ready.textDocuments.first?.text == synchronous.textDocuments.first?.text)
        #expect(
            ready.hits.first(where: UIDocumentControls.isCopy)?.value == "\tlet bee = \"café 👩🏽‍💻\"\n")
        #expect(
            ready.hits.first(where: UIDocumentControls.isLink)?.accessibility.label
                == "Read the guide")
    }
    @Test func resizingKeepsOnlySameSourceRowsAndRequestsTheLatestWidth() async throws {
        let text = source(),
            prepared = try #require(await DocumentPreparer().prepare(source: text, width: 600))
        let narrow = draw(text, width: 280, prepared: prepared)
        #expect(narrow.textDocuments.first?.text == prepared.text)
        #expect(narrow.hits.contains { $0.value == "Updating layout…" })
        #expect(narrow.documentPreparations?.first?.width == 280)
        #expect(narrow.hits.allSatisfy { Rect(10, 20, 280, 400).contains($0.rect) })
        let changed = draw(text + "\nA changed document.", width: 280, prepared: prepared)
        #expect(
            changed.textDocuments.isEmpty
                && !changed.hits.contains(where: UIDocumentControls.isNavigable))
        #expect(changed.hits.contains { $0.value.hasPrefix("Preparing document…") })
    }
    @Test func ownedPreparedLayoutsSurviveSharedCacheEviction() async throws {
        let text = source(),
            prepared = try #require(await DocumentPreparer().prepare(source: text, width: 600))
        for index in 0..<10 {
            _ = MarkdownRenderer.height(
                markdown: "Eviction \(index) " + UUID().uuidString, width: 300)
        }
        #expect(MarkdownRenderer.cached(markdown: text, width: 600) == nil)
        let ready = draw(text, prepared: prepared)
        #expect(ready.textDocuments.first?.text == prepared.text)
        #expect(
            MarkdownRenderer.cached(markdown: text, width: 600) == nil,
            "Owned layouts must not be synchronously rebuilt after cache eviction")
    }
    @Test func unrelatedDiagramViewChangesKeepOwnedTextVisible() async throws {
        let text = source(),
            prepared = try #require(await DocumentPreparer().prepare(source: text, width: 600))
        let id = "unrelated-" + UUID().uuidString
        defer { SVGPresentation.shared.select("preview|" + id) }
        SVGPresentation.shared.select("code|" + id)
        #expect(draw(text, prepared: prepared).textDocuments.first?.text == prepared.text)
    }
    @Test func smallEmptyAndHiddenBodiesDoNotScheduleBackgroundPreparation() {
        #expect(draw("A short note.").documentPreparations == nil)
        #expect(draw(String(repeating: " ", count: 9000)).documentPreparations == nil)
        var tiny = DisplayList(width: 100, height: 40)
        UIDocumentPreview.draw(
            source(), partial: true, defersPreparation: true, in: Rect(0, 0, 100, 40), into: &tiny)
        #expect(tiny.documentPreparations == nil)
    }
    @Test func cancelledPreparationsCannotPublishPartialLayouts() async {
        let text =
            source()
            + String(
                repeating: "\nAnother paragraph with a [link](https://example.invalid/next).\n",
                count: 2000)
        let task = Task {
            await Task.yield()
            return await DocumentPreparer().prepare(source: text, width: 360)
        }
        task.cancel()
        #expect(await task.value == nil)
        #expect(MarkdownRenderer.cached(markdown: text, width: 360) == nil)
    }
    @Test func cancellationDuringMeasurementDoesNotCachePartialRows() async throws {
        let text =
            source()
            + String(
                repeating:
                    "\n## Another section\nA paragraph with **emphasis** and a [reference](https://example.invalid/next).\n",
                count: 5000)
        let task = Task.detached { MarkdownRenderer.prepare(markdown: text, width: 360) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        #expect(await task.value == nil)
        #expect(MarkdownRenderer.cached(markdown: text, width: 360) == nil)
    }
    @Test func partialWarningsAndReducedLoadingRemainBounded() {
        var list = DisplayList(width: 400, height: 300)
        UIDocumentPreview.draw(
            source(), partial: true, defersPreparation: true, at: 2, reduceMotion: true,
            in: Rect(20, 30, 300, 220), into: &list)
        #expect(list.hits.contains { $0.value.contains("Partial file preview") })
        #expect(list.hits.contains { $0.value.hasPrefix("Preparing document…") })
        #expect(list.hits.allSatisfy { Rect(20, 30, 300, 220).contains($0.rect) })
        #expect(
            list.commands.allSatisfy {
                if case .rotatedIcon(_, .spinner, _, let angle) = $0 { angle == 0 } else { true }
            })
    }
    @Test func workspaceRegistryScopesRequestsToPaneAndResourceOwners() {
        let text = source(),
            node = ResourceNode(id: "same", title: "Notes", content: .note(body: text))
        var list = DisplayList(width: 1000, height: 500)
        for (id, left) in [("left", 0.0), ("right", 500)] {
            RendererRegistry().draw(
                node, snapshot: .init(nodes: [node]), in: Rect(left, 0, 500, 500), scroll: 0,
                owner: PaneControlTarget(id, "same").encoded, defersDocumentPreparation: true,
                into: &list)
        }
        #expect(Set(list.documentPreparations!.map(\.id)).count == 2 && list.textDocuments.isEmpty)
    }
}
