import Foundation
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport
import Testing

struct KanbanGalleryTests {
    @Test func exactLayoutBoardAndNewCardDefaultsAreRetained() throws {
        var board = UILibraryKanbanState()
        #expect(board.model.columns.map(\.id) == ["backlog", "doing", "review", "done"])
        #expect(
            board.model.columns.flatMap { $0.cards.map(\.id) } == [
                "k1", "k2", "k3", "k4", "k5", "k6", "k7", "k8",
            ])
        #expect(
            board.model.columns.map { $0.cards.count } == [3, 2, 2, 1]
                && board.model.columns[1].limit == 3)
        #expect(
            board.model.columns[0].cards.map(\.title) == [
                "Interview five enterprise customers", "Empty states for reports",
                "Write API pagination guide",
            ])
        #expect(board.model.columns[1].cards[0].people == ["Chris Moe", "Dana Ng", "Alex Lee"])
        #expect(board.model.columns[1].cards[0].pr?.checks.map(\.status) == [.ok, .ok, .running])
        #expect(
            board.model.columns[1].cards[1].metric?.trend == [
                260, 248, 251, 230, 222, 210, 205, 196, 190, 182,
            ])
        #expect(board.model.columns[2].cards[0].pr?.checks.last?.status == .bad)
        #expect(
            board.model.columns[3].cards[0].people == [
                "Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng",
            ])
        #expect(board.model.summary == "8 cards · 1 done")
        _ = board.measure(width: 900, viewportWidth: 1000)
        board.prepare(
            in: Rect(20, 30, 900, board.height), viewport: Rect(0, 0, 1200, 1400), at: 0,
            reducedMotion: true)
        let activated = board.activate("layout.kanban.add.doing", at: 1),
            editor = try #require(board.editor)
        board.updateEditor(text: "New source card", generation: editor.generation, at: 1)
        let committed = board.commitEditor(id: "new-card", generation: editor.generation, at: 1),
            card = try #require(board.model.columns[1].cards.last)
        #expect(
            activated && committed && card.title == "New source card"
                && card.tag == .init("Eng", tone: .accent) && card.people == ["Alex Lee"]
                && card.priority == .medium && card.due == "Nov 20")
    }
    @Test func narrowAndWideRowsMeasureAndDrawingIsPureAtEveryBreakpoint() throws {
        for width in [320.0, 390, 768, 900, 1280] {
            var board = UILibraryKanbanState()
            let
                height = board.measure(
                    width: width, viewportWidth: width + 40, coarse: width < 500),
                body = Rect(20, 100, width, height),
                viewport = Rect(0, 90, width + 40, height + 150)
            board.prepare(
                in: body, viewport: viewport, at: 10, reducedMotion: true, coarse: width < 500)
            #expect(
                height.isFinite && height > 400 && board.height == height
                    && board.model.layout?.columns.count == 4)
            let before = board.model.columns, revision = board.model.geometryRevision,
                time = board.lastTime
            var a = DisplayList(width: width + 40, height: height + 150), b = a
            board.draw(in: body, into: &a)
            board.draw(in: body, into: &b)
            #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
            #expect(
                board.model.columns == before && board.model.geometryRevision == revision
                    && board.lastTime == time)
            #expect(
                a.hits.contains {
                    $0.value == "layout.kanban.card.k1"
                        && $0.accessibility.label?.contains("Move Interview five") == true
                })
            #expect(
                a.commands.contains {
                    if case .linearGradient = $0 { return true }
                    return false
                })
            #expect(a.hits.contains { $0.accessibility.label == "E2E: running" })
            if width < 900 { #expect(board.model.layout?.rightEdge == true) }
        }
    }
    @Test func nativeEditorSuppressesOnlyDraftGlyphsAndKeepsSourcePanelMetadata() throws {
        var board = UILibraryKanbanState()
        let height = board.measure(width: 900, viewportWidth: 1000),
            body = Rect(20, 30, 900, height), viewport = Rect(0, 0, 1100, 1600)
        board.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        _ = board.activate("layout.kanban.add.backlog", at: 1)
        let editor = try #require(board.editor)
        board.updateEditor(text: "Unique native draft", generation: editor.generation, at: 1)
        board.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        var fallback = DisplayList(width: 1100, height: 1600), native = fallback
        board.draw(in: body, into: &fallback)
        board.draw(in: body, nativeInputs: [board.editorID], into: &native)
        func hasDraft(_ list: DisplayList) -> Bool {
            list.commands.contains {
                if case .text(_, let text, _, _, _) = $0 {
                    return text.contains("Unique native draft")
                }
                return false
            }
        }
        #expect(hasDraft(fallback) && !hasDraft(native))
        #expect(
            native.hits.contains {
                $0.value == board.editorID && $0.accessibility.label == "New card in Backlog"
            })
        #expect(board.editorBounds != nil && board.editor?.text == "Unique native draft")
    }
    @Test func hostEffectsCarryRealInputAndFocusContractsWhileVisibilityCancelsPointerOnly() throws
    {
        var board = UILibraryKanbanState()
        let height = board.measure(width: 1200, viewportWidth: 1280),
            body = Rect(20, 30, 1200, height), viewport = Rect(0, 0, 1280, 2000)
        board.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        let moved = board.key(.right, focused: "layout.kanban.card.k1", at: 1, alt: true),
            effects = board.takeEffects()
        #expect(
            moved
                && effects.contains {
                    if case .change = $0 { return true }
                    return false
                })
        let control = try #require(
            effects.compactMap {
                if case .focus(let c) = $0 { return c }
                return nil
            }.last)
        #expect(
            board.controlID(control) == "layout.kanban.card.k1"
                && board.control(for: board.controlID(control)) == control)
        let rect = try #require(board.model.layout?.columns[1].cards.first?.rect)
        _ = board.pointerDown("layout.kanban.surface.k1", x: rect.x + 10, y: rect.y + 10, at: 1)
        _ = board.pointerMove(x: rect.x + 20, y: rect.y + 10, at: 1.1)
        board.prepare(in: body, viewport: viewport, at: 1.2, available: false, reducedMotion: true)
        #expect(!board.model.isDragging && !board.isAnimating && board.nextDeadline == nil)
    }
    @Test func ghostSnapshotCacheRetainsLocalCommandsAcrossMovementAndLanding() throws {
        var board = UILibraryKanbanState()
        let h = board.measure(width: 1200, viewportWidth: 1280), body = Rect(20, 30, 1200, h),
            viewport = Rect(0, 0, 1280, 2000)
        board.prepare(in: body, viewport: viewport, at: 0, reducedMotion: false)
        let rect = try #require(board.model.layout?.columns.first?.cards.first?.rect)
        _ = board.pointerDown("layout.kanban.surface.k1", x: rect.x + 10, y: rect.y + 10, at: 0)
        _ = board.pointerMove(x: rect.x + 20, y: rect.y + 10, at: 0.1)
        let first = try #require(board.dragPreview)
        _ = board.pointerMove(x: rect.x + 80, y: rect.y + 40, at: 0.2)
        let second = try #require(board.dragPreview)
        var overlay = DisplayList(width: 1280, height: 2000)
        board.drawOverlays(viewport: viewport, into: &overlay)
        let layer = try #require(
            overlay.commands.compactMap {
                if case .layer(let layer) = $0 { return layer }
                return nil
            }.first)
        #expect(
            layer.id == UILibraryKanbanState.id + ".drag-ghost"
                && layer.revision == second.contentRevision && layer.rotation == second.angle
                && layer.opacity == 0.97)
        #expect(overlay.hits.isEmpty)
        #expect(
            first.sourceBounds.x == 0 && first.sourceBounds.y == 0
                && first.generation == second.generation)
        #expect(
            first.destinationRect != second.destinationRect && first.angle == 1.5 * Double.pi / 180
                && first.opacity == 0.97)
        #expect(try canonicalTestJSON(first.commands) == canonicalTestJSON(second.commands))
        #expect(try canonicalTestJSON(layer.commands) == canonicalTestJSON(first.commands))
        board.pointerUp(at: 0.3)
        let landing = try #require(board.dragPreview)
        #expect(landing.generation == first.generation)
        board.prepare(in: body, viewport: viewport, at: 0.5, reducedMotion: false)
        #expect(board.dragPreview == nil)
    }
}
