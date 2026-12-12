import Foundation
import StingRuntime
import StingProtocol
@testable import StingRender
import Testing

struct CSVPreviewTests {
    @Test func togglingCellsCopiesAndSummarizesOnlySelectedValues() throws {
        let body = "A,B,C\n1,2,3\n4,5,6"
        let node = ResourceNode(id: "sparse", title: "data.csv", content: .textFile(path: "/tmp/data.csv", body: body))
        let a = CSVCell(row: 1, column: 0), b = CSVCell(row: 1, column: 1), c = CSVCell(row: 2, column: 2)
        var selection = CSVSelection(anchor: a, focus: b)
        selection = try #require(CSVSelection.clicking(c, current: selection, toggle: true, extend: false))
        selection = try #require(CSVSelection.clicking(a, current: selection, toggle: true, extend: false))
        #expect(CSVPreview.copiedText(body, partial: false, id: node.id, selection: selection) == "2\n6")
        #expect(draw(node, width: 660, selection: selection).hits.contains { $0.value.contains("Sum 8") })
        selection = try #require(CSVSelection.clicking(b, current: selection, toggle: true, extend: false))
        #expect(CSVSelection.clicking(c, current: selection, toggle: true, extend: false) == nil)
    }

    @Test func arrowsRevealCellsAndClampAtTheGridEdge() throws {
        let rows = (1...24).map { "a,b,\($0)" }
        let node = ResourceNode(id: "wide", title: "a.csv",
            content: .textFile(path: "/tmp/a.csv", body: (["A,B,C"] + rows).joined(separator: "\n")))
        let viewport = try #require(draw(node).csvViewports?.first)
        let start = CSVSelection(anchor: CSVCell(row: 23, column: 2))
        let next = viewport.moving(start, dx: 0, dy: 1, extend: true)
        #expect(next.selection.focus == CSVCell(row: 24, column: 2))
        #expect(next.selection.anchor == start.anchor)
        #expect(next.x > 0 && next.y > 0)
        let end = try #require(draw(node, x: next.x, y: next.y).csvViewports?.first)
        #expect(end.cell(atX: 259, y: 179) == next.selection.focus)
        #expect(end.moving(next.selection, dx: 1, dy: 0, extend: false).selection.anchor == next.selection.focus)
    }

    @Test func csvReadReportsBOMAndRendersLatestReadOnceInChat() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        try TextEncoding.utf8BOM.encode("name,ram_gb\nTest,16").write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(await engine.send(.create(parentID: workspace, title: "data.csv", content: .artifact(path: file.path))))
        let call = ActionCall(id: "csv-read", name: BuiltinAction.resourceRead.rawValue, arguments: ["resourceID": .string(id)])
        let result = await (try await engine.actionRegistry()).invoke(call, context: .init(workspaceID: workspace, origin: .model))
        guard case .object(let fields) = result.content else { Issue.record("Expected file read metadata"); return }
        #expect(fields["encoding"] == .string("utf8BOM"))
        #expect(fields["content"] == .string("name,ram_gb\nTest,16"))
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var reply = ResourceNode(id: "reply", parentID: root.id, title: "Reply", content: .message(role: .assistant, body: "Updated."))
        reply.contextIDs = [id]
        var tool = ResourceNode(id: "tool", parentID: reply.id, title: "Read", content: .message(role: .tool, body: ""))
        tool.actionCall = call
        tool.actionResult = result
        let resource = try #require(await engine.snapshot().node(id))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply, resource, tool])
        let notebook = Notebook(root: root, snapshot: snapshot)
        let rect = Rect(0, 0, 600, 600)
        var frame = DisplayList(width: rect.width, height: rect.height)
        notebook.draw(snapshot: snapshot, in: rect, scroll: 0, owner: PaneControlTarget("pane", root.id), into: &frame)
        #expect(frame.csvViewports?.count == 1)
        #expect(text(in: frame).contains("Test"))
        let header = try #require(frame.hits.first { $0.action == .activityGroup && $0.accessibility.label == "data.csv" })
        var state = ActivityViewState()
        state.toggleGroup(header.value, isExpanded: true)
        var collapsed = DisplayList(width: rect.width, height: rect.height)
        Notebook(root: root, snapshot: snapshot, activityState: state).draw(snapshot: snapshot, in: rect, scroll: 0, into: &collapsed)
        #expect(collapsed.csvViewports == nil)
        await engine.shutdown()
    }

    @Test func parsesQuotedCellsUnicodeAndLineEndings() throws {
        let source =
            "\u{FEFF}Name,Note,Code\r\nZoë,\"New York, NY\",001\r\n"
            + "Ada,\"She said \"\"yes\"\"\r\nThen left\",\rshort\n"
        let document = try CSVDocument(source, partial: false)
        #expect(
            document.records == [
                ["Name", "Note", "Code"], ["Zoë", "New York, NY", "001"],
                ["Ada", "She said \"yes\"\r\nThen left", ""], ["short"],
            ])
        #expect(document.columnCount == 3)
        #expect(!document.isPartial)
        #expect(try CSVDocument("\"\",last,", partial: false).records == [["", "last", ""]])
        #expect(try CSVDocument("", partial: false).records.isEmpty)
    }

    @Test func partialPreviewKeepsOnlyCompleteRecords() throws {
        for tail in ["a,cut", "a,\"cut\nsecond line", "a,\"might be cut\""] {
            let document = try CSVDocument("A,B\r\nx,y\r\n" + tail, partial: true)
            #expect(document.records == [["A", "B"], ["x", "y"]])
            #expect(document.isPartial)
        }
        let bounded = try CSVDocument("a,b\nx,y\nx,y\n", partial: false, maximumCells: 5)
        #expect(bounded.records == [["a", "b"], ["x", "y"]])
        #expect(bounded.isPartial)
        let exact = try CSVDocument("a,b\nx,y", partial: false, maximumCells: 4)
        #expect(exact.records == bounded.records)
        #expect(!exact.isPartial)
    }

    @Test func automaticCSVRetainsHeaderWhileScrollingBothAxes() throws {
        let rows = (1...40).map { "first\($0),second\($0),third\($0),last\($0)" }
        let node = ResourceNode(
            id: "wide", title: "Data.CSV",
            content: .textFile(
                path: "/tmp/Data.CSV", body: (["A,B,C,D"] + rows).joined(separator: "\n")))
        #expect(ResourceViewKind.preferred(for: node) == .csv)
        #expect(ResourceViewKind(commandID: .viewCSV) == .csv)
        let first = draw(node)
        let viewport = try #require(first.csvViewports?.first)
        #expect(first.hits.contains { $0.action == .resourceText && $0.value == "csv-owner" })
        #expect(text(in: first).contains("A"))
        #expect(text(in: first).contains("first1"))
        #expect(!text(in: first).contains("last40"))

        let end = viewport.scrolled(x: 0, y: 0, dx: 10_000, dy: 10_000)
        let last = draw(node, x: end.x, y: end.y)
        #expect(text(in: last).contains("D"))
        #expect(text(in: last).contains("last40"))
        #expect(!text(in: last).contains("first1"))
        #expect(!text(in: last).contains("A"))
        #expect(last.csvViewports?.first?.cell(atX: 259, y: 179) == CSVCell(row: 40, column: 3))
        #expect(draw(node, view: .text).csvViewports == nil)
    }

    @Test func malformedCSVOffersTheRawSource() {
        let node = ResourceNode(
            id: "invalid", title: "broken.csv",
            content: .textFile(path: "/tmp/broken.csv", body: "A,B\na,\"unfinished"))
        let list = draw(node)
        #expect(list.csvViewports == nil)
        #expect(list.hits.contains { $0.value.contains("Unclosed quoted field in CSV record 2") })
        #expect(list.hits.contains { $0.action == .resourceText && $0.value == "csv-owner" })
    }

    @Test func sourceViewOffersReturnToTableWithoutCoveringSourceText() throws {
        let contents = "Name,Amount\nAda,12"
        let csv = ResourceNode(
            id: "csv-switch", title: "data.CSV",
            content: .textFile(path: "/tmp/data.CSV", body: contents))
        let viewSource = try #require(draw(csv).hits.first { $0.action == .resourceText })
        let source = draw(csv, view: .text, y: 80)
        let viewTable = try #require(source.hits.first { $0.action == .resourceCSVTable })
        let document = try #require(source.textDocuments.first)
        #expect(viewTable.value == viewSource.value)
        #expect(viewTable.rect == viewSource.rect)
        #expect(document.viewport.y >= viewTable.rect.y + viewTable.rect.height)
        #expect(document.text == contents)

        let textFile = ResourceNode(
            id: "csv-switch-explicit", title: "data.txt",
            content: .textFile(path: "/tmp/data.txt", body: contents))
        #expect(!draw(textFile, view: .text).hits.contains { $0.action == .resourceCSVTable })
        #expect(draw(textFile, view: .text, csvSource: true).hits.contains { $0.action == .resourceCSVTable })
    }

    @Test func wrapsTextAndPreservesQuotedLineBreaks() throws {
        let token = String(repeating: "X", count: 32)
        let title = "A deliberately long column title that wraps inside this narrow table"
        let node = ResourceNode(
            id: "wrapped", title: "wrapped.csv",
            content: .textFile(
                path: "/tmp/wrapped.csv",
                body: "\(title)\n\"\(token)\r\nLine after newline\"\nshort")
        )
        let list = draw(node, height: 240)
        let drawn = text(in: list)
        let tokenLines = drawn.filter { !$0.isEmpty && $0.allSatisfy { $0 == "X" } }
        #expect(tokenLines.count > 1)
        #expect(tokenLines.joined() == token)
        #expect(drawn.contains("Line after newline"))
        #expect(!drawn.contains(title))
        let first = try #require(list.hits.first { $0.value.hasPrefix("Row 1,") })
        let second = try #require(list.hits.first { $0.value.hasPrefix("Row 2,") })
        #expect(first.rect.height >= Double(tokenLines.count + 1) * 18)
        #expect(first.rect.y + first.rect.height == second.rect.y)
    }

    @Test func groupsAndHighlightsNumbersWhileKeepingIdentifiersLiteral() {
        let node = ResourceNode(
            id: "amounts", title: "amounts.csv",
            content: .textFile(
                path: "/tmp/amounts.csv",
                body:
                    "Amount,Item ID,Batch\n1500.00,1200,045\n-2000.125,4600,1234\n+1000000.00100,,")
        )
        let list = draw(node, width: 560)
        let numbers: [String: ColorRole] = Dictionary(
            uniqueKeysWithValues: list.commands.compactMap {
                guard case .rightText(_, let value, _, let ink, _) = $0, let role = ink.role else {
                    return nil
                }
                return (value, role)
            })
        #expect(numbers["1,500.00"] == .syntaxNumber)
        #expect(numbers["-2,000.125"] == .danger)
        #expect(numbers["+1,000,000.00100"] == .syntaxNumber)
        #expect(text(in: list).contains("1200"))
        #expect(text(in: list).contains("045"))
        #expect(text(in: list).contains("1234"))
    }

    @Test func selectsAndHighlightsCellsUsingWrappedRowGeometry() throws {
        let node = ResourceNode(
            id: "selection", title: "selection.csv",
            content: .textFile(
                path: "/tmp/selection.csv",
                body: "A,B,C\n\"First line\nSecond line\",one,three\nlast,two"))
        let viewport = try #require(draw(node, width: 520).csvViewports?.first)
        let anchor = try #require(viewport.cell(atX: 52, y: 100))
        let focus = try #require(viewport.cell(atX: 220, y: 120))
        #expect(anchor == CSVCell(row: 1, column: 0))
        #expect(focus == CSVCell(row: 2, column: 1))
        #expect(viewport.cell(atX: 52, y: 175) == nil)
        #expect(viewport.cell(atX: 900, y: 260, clamping: true) == CSVCell(row: 2, column: 2))
        let selection = CSVSelection(anchor: focus, focus: anchor)
        let highlighted = draw(node, width: 520, selection: selection).commands.filter {
            if case .fill(_, let ink) = $0 { return ink.role == .accent && ink.a == 0.28 }
            return false
        }
        #expect(highlighted.count == 4)
        #expect(viewport.allCells.anchor == CSVCell(row: 0, column: 0))
        #expect(viewport.allCells.focus == CSVCell(row: 2, column: 2))
    }

    @Test func rangeCopiesRawValuesAsTabSeparatedText() {
        let source = "Note,ID,Amount\r\n\"a\t\"\"b\"\"\r\nc\",0042,1500.00\r\nx,0003"
        let first = CSVCell(row: 1, column: 0)
        let range = CSVSelection(anchor: CSVCell(row: 2, column: 2), focus: first)
        #expect(
            CSVPreview.copiedText(source, partial: false, id: "clipboard", selection: range)
                == "\"a\t\"\"b\"\"\r\nc\"\t0042\t1500.00\nx\t0003\t")
        #expect(
            CSVPreview.copiedText(
                source, partial: false, id: "clipboard",
                selection: CSVSelection(anchor: first)) == "a\t\"b\"\r\nc")
        #expect(
            CSVPreview.copiedText(source, partial: true, id: "clipboard", selection: range)
                == "\"a\t\"\"b\"\"\r\nc\"\t0042\t1500.00")
    }

    @Test func sortsNumericColumnsInBothDirectionsWithStableTiesAndBlanksLast() throws {
        let source = "Amount,Name\n10,first\n-2.5,next\n2,third\n2,last\n,empty\n"
        let document = try CSVDocument(source, partial: false)
        var options = CSVTableOptions()
        options.sort = .init(column: 0, direction: .ascending)
        let ascending = options.apply(to: document, numericColumns: [0])
        #expect(ascending.records.map { $0[1] } == ["Name", "next", "third", "last", "first", "empty"])
        options.sort = .init(column: 0, direction: .descending)
        let descending = options.apply(to: document, numericColumns: [0])
        #expect(descending.records.map { $0[1] } == ["Name", "first", "third", "last", "next", "empty"])
        options.sort = nil
        #expect(options.apply(to: document, numericColumns: [0]).records == document.records)
    }

    @Test func filteredTableUsesVisibleOrderForSelectionCopyAndStatistics() throws {
        let source = "Amount,Name,Status\n30,beta,OPEN\n200,alpha,closed\n10,Zulu,open\n5,Beta 2,open\n2\n"
        let node = ResourceNode(
            id: "projected-selection", title: "filtered.csv",
            content: .textFile(path: "/tmp/filtered.csv", body: source))
        let all = try #require(draw(node, width: 550).csvViewports?.first).allCells
        let unfiltered = draw(node, width: 550, selection: all)
        #expect(unfiltered.hits.contains { $0.value.contains("Sum 247") })

        var options = CSVTableOptions()
        options.setFilter("  BetA  ", for: 1)
        options.setFilter("open", for: 2)
        options.sort = .init(column: 0, direction: .ascending)
        let list = draw(node, width: 550, selection: all, options: options)
        let table = try #require(list.csvViewports?.first)
        #expect(table.allCells.focus == CSVCell(row: 2, column: 2))
        #expect(text(in: list).contains("2 of 5 rows · 3 columns"))
        #expect(list.hits.contains { $0.value.contains("Sum 35") })
        #expect(!list.hits.contains { $0.value.contains("Sum 247") })
        #expect(list.hits.contains { $0.accessibility.label == "Sort or filter Amount, sorted ascending" })
        #expect(list.hits.contains { $0.accessibility.label == "Sort or filter Name, filtered" })
        #expect(CSVPreview.copiedText(source, partial: false, id: node.id,
            selection: table.allCells, options: options) == "Amount\tName\tStatus\n5\tBeta 2\topen\n30\tbeta\tOPEN")

        options.setFilter("closed", for: 2)
        let empty = draw(node, width: 550, options: options)
        #expect(text(in: empty).contains("No rows match the filters"))
        #expect(empty.csvViewports?.first?.allCells.focus == CSVCell(row: 0, column: 2))
        options.setFilter("  ", for: 1)
        #expect(options.filters == [2: "closed"])
        options.clearFilters()
        #expect(draw(node, width: 550, options: options).csvViewports?.first?.allCells == all)

        options.sort = .init(column: 1, direction: .ascending)
        let names = CSVSelection(anchor: CSVCell(row: 1, column: 1), focus: CSVCell(row: 5, column: 1))
        #expect(CSVPreview.copiedText(source, partial: false, id: node.id, selection: names,
            options: options) == "alpha\nbeta\nBeta 2\nZulu\n")
    }

    @Test func selectionStatisticsIgnoreHeadersBlanksAndIdentifiers() throws {
        let document = try CSVDocument("100,Item ID,Notes\n-2,121,,\n0,124,text\n4,126\n6", partial: false)
        let identifiers = CSVNumbers.identifierColumns(in: document)
        let selection = CSVSelection(anchor: CSVCell(row: 4, column: 2), focus: CSVCell(row: 0, column: 0))
        let stats = selection.statistics(in: document, excluding: identifiers)
        #expect(stats == CSVSelectionStatistics(sum: 8, average: 2, median: 2))
        let oneCell = CSVSelection(anchor: CSVCell(row: 3, column: 0))
        #expect(oneCell.statistics(in: document, excluding: identifiers)
            == CSVSelectionStatistics(sum: 4, average: 4, median: 4))
        let ids = CSVSelection(anchor: CSVCell(row: 0, column: 1), focus: CSVCell(row: 4, column: 1))
        #expect(ids.statistics(in: document, excluding: identifiers) == nil)
    }

    @Test func doubleClickSelectsAllRowsAndDrawsTemporaryStatistics() throws {
        let source = "Hours,Description\n" + (1...40).map { _ in "2,Plan" }.joined(separator: "\n")
        let node = ResourceNode(
            id: "selection-summary", title: "Hours.csv",
            content: .textFile(path: "/tmp/Hours.csv", body: source))
        let initial = draw(node, width: 460)
        let viewport = try #require(initial.csvViewports?.first)
        let selection = try #require(viewport.columnSelection(atX: 75, y: 44, clickCount: 2))
        #expect(selection.anchor == CSVCell(row: 0, column: 0))
        #expect(selection.focus == CSVCell(row: 40, column: 0))
        #expect(viewport.columnSelection(atX: 75, y: 44, clickCount: 1) == nil)
        #expect(viewport.columnSelection(atX: 75, y: 90, clickCount: 2) == nil)
        let divider = try #require(viewport.columnDividers.first)
        #expect(viewport.columnSelection(atX: divider.x, y: 44, clickCount: 2) == nil)

        let selected = draw(node, width: 460, selection: selection)
        let summary = try #require(selected.hits.first { $0.accessibility.label == "CSV selection statistics" })
        #expect(summary.value.contains("Sum 80"))
        #expect(summary.value.contains("Avg 2"))
        #expect(summary.value.contains("Median 2"))
        #expect(summary.rect.x + summary.rect.width == 450)
        #expect(summary.rect.y + summary.rect.height == 170)
        #expect(selected.hit(x: summary.rect.x + 1, y: summary.rect.y + 1)?.action != .feedbackStatus)
        #expect(!initial.hits.contains { $0.accessibility.label == "CSV selection statistics" })
    }

    @Test func largeDragSummarizesOnRelease() throws {
        let source = "Hours\n" + String(repeating: "1\n", count: 5_000)
        let node = ResourceNode(
            id: "selection-drag", title: "Hours.csv",
            content: .textFile(path: "/tmp/Hours.csv", body: source))
        let viewport = try #require(draw(node).csvViewports?.first)
        var selection = viewport.allCells
        selection.isAdjusting = true
        let dragging = draw(node, selection: selection)
        #expect(!dragging.hits.contains { $0.accessibility.label == "CSV selection statistics" })
        selection.isAdjusting = false
        let released = draw(node, selection: selection)
        #expect(released.hits.contains { $0.accessibility.label == "CSV selection statistics" })
    }

    @Test func declinesOversizedSparseClipboardRectangles() {
        let source = String(repeating: ",", count: 3_000) + String(repeating: "\nx", count: 3_000)
        let selection = CSVSelection(
            anchor: CSVCell(row: 0, column: 0), focus: CSVCell(row: 3_000, column: 3_000))
        #expect(
            CSVPreview.copiedText(source, partial: false, id: "sparse", selection: selection) == nil
        )
    }

    @Test func resizedColumnsUpdateDividerAndSelectionGeometry() throws {
        let node = ResourceNode(
            id: "resize", title: "resize.csv",
            content: .textFile(path: "/tmp/resize.csv", body: "A,B,C\none,two,three"))
        let widths: [Int: Double] = [0: 80, 1: 200, 2: 64]
        let table = try #require(draw(node, width: 360, columnWidths: widths).csvViewports?.first)
        let first = try #require(table.columnDivider(atX: 128, y: 45))
        #expect(first.column == 0)
        #expect(first.width == 80)
        #expect(first.resizedWidth(by: 20) == 100)
        #expect(first.resizedWidth(by: -900) == 64)
        #expect(table.columnDivider(atX: 128, y: 72) == nil)
        #expect(table.cell(atX: 127, y: 72) == CSVCell(row: 1, column: 0))
        #expect(table.cell(atX: 129, y: 72) == CSVCell(row: 1, column: 1))
        let offset = table.scrolled(x: 0, y: 0, dx: 300, dy: 0)
        #expect(offset.x == 32)
        let scrolled = try #require(
            draw(node, x: offset.x, width: 360, columnWidths: widths).csvViewports?.first)
        #expect(scrolled.columnDivider(atX: 96, y: 45)?.column == 0)
        #expect(scrolled.cell(atX: 358, y: 72) == CSVCell(row: 1, column: 2))
    }

    @Test func autoFitUsesLoadedContentAndReflowsRows() throws {
        let line = "A long value that should fit on one line after auto-fitting the column"
        let source = "Description,Tag\n\(line),first\nshort,second"
        let node = ResourceNode(
            id: "auto-fit", title: "auto-fit.csv",
            content: .textFile(path: "/tmp/auto-fit.csv", body: source))
        let fitted = try #require(
            CSVPreview.autoFitWidth(source, partial: false, id: node.id, column: 0))
        let compact = try #require(
            CSVPreview.autoFitWidth(source, partial: false, id: node.id, column: 1))
        #expect(fitted > 200)
        #expect((64...96).contains(compact))
        #expect(CSVPreview.autoFitWidth(source, partial: false, id: node.id, column: 2) == nil)
        #expect(!text(in: draw(node)).contains(line))
        let wide = draw(node, width: 650, columnWidths: [0: fitted])
        #expect(text(in: wide).contains(line))
        let first = try #require(wide.hits.first { $0.value.hasPrefix("Row 1,") })
        #expect(first.rect.height == 26)
    }

    private func draw(
        _ node: ResourceNode, view: ResourceViewKind = .automatic, x: Double = 0, y: Double = 0,
        width: Double = 260, height: Double = 180, selection: CSVSelection? = nil,
        columnWidths: [Int: Double] = [:], options: CSVTableOptions = .init(), csvSource: Bool = false
    ) -> DisplayList {
        var list = DisplayList(width: width, height: height)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(0, 0, list.width, list.height),
            scroll: y, view: view, owner: "csv-owner", horizontalScroll: x,
            csvSelection: selection, csvColumnWidths: columnWidths, csvOptions: options,
            csvSource: csvSource, into: &list)
        return list
    }

    private func text(in list: DisplayList) -> [String] {
        list.commands.compactMap {
            if case .text(_, let value, _, _, _) = $0 { return value }
            return nil
        }
    }
}
