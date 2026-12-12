import Testing
import StingRender

struct ComposerContentLayoutTests {
    @Test func attachmentRowsNeverIntersectEditorOrToolbar() {
        for docked in [false, true] {
            for width in [320.0, 500, 900] {
                for widths in [[Double](), [180.0], [180.0, 180, 180, 180, 180]] {
                    let height = ComposerContentLayout.preferredHeight(
                        width: width, docked: docked,
                        attachmentWidths: widths, suggestionCount: 0, hasStatus: false)
                    let layout = ComposerContentLayout(
                        width: width, height: height, docked: docked,
                        attachmentWidths: widths, suggestionCount: 0, hasStatus: false)
                    let toolbar = ComposerToolbar(
                        width: width, height: height, labels: [:], expansion: [:])
                    #expect(layout.editor.height >= 30)
                    #expect(layout.editor.y >= (docked ? ComposerContentLayout.Metrics.dockedTop : ComposerContentLayout.Metrics.floatingTop))
                    #expect(layout.editor.x + layout.editor.width <= layout.close.x)
                    #expect(layout.editor.y + layout.editor.height < toolbar.items[0].rect.y)
                    for chip in layout.attachments {
                        #expect(chip.y + chip.height < layout.editor.y)
                        #expect(chip.x >= layout.editor.x)
                        #expect(
                            chip.x + chip.width <= width
                                - WorkspaceStyle.contentInset(for: width))
                    }
                    #expect(
                        layout.attachments.first?.x == nil
                            || layout.attachments.first?.x == layout.editor.x)
                }
            }
        }
    }

    @Test func dockedAndFloatingAttachmentsStartAtTheirOwnTextGuide() {
        for docked in [false, true] {
            let bare = ComposerContentLayout(
                width: 500, height: 184, docked: docked, attachmentWidths: [], suggestionCount: 0,
                hasStatus: false)
            let attached = ComposerContentLayout(
                width: 500, height: 184 + ComposerContentLayout.Metrics.chipRowHeight, docked: docked, attachmentWidths: [180],
                suggestionCount: 0, hasStatus: false)
            #expect(attached.attachments.first?.y == bare.editor.y)
            #expect(attached.attachments.first?.x == bare.editor.x)
            #expect(attached.editor.height == bare.editor.height)
            #expect(
                attached.editor.y - bare.editor.y == ComposerContentLayout.Metrics.chipRowHeight)
        }
    }

    @Test func suggestionsAndStatusHaveSeparateBandsAboveToolbar() {
        let height = ComposerContentLayout.preferredHeight(
            width: 500, docked: true,
            attachmentWidths: [180, 180, 180], suggestionCount: 3, hasStatus: true)
        let layout = ComposerContentLayout(
            width: 500, height: height, docked: true,
            attachmentWidths: [180, 180, 180], suggestionCount: 3, hasStatus: true)
        let toolbar = ComposerToolbar(width: 500, height: height, labels: [:], expansion: [:])
        #expect(layout.editor.height >= 30)
        #expect(layout.suggestions.count == 3)
        #expect(layout.editor.y + layout.editor.height < layout.suggestions[0].y)
        #expect(layout.suggestions.last!.y + layout.suggestions.last!.height < layout.status.y)
        #expect(layout.status.y + layout.status.height <= toolbar.items[0].rect.y)
        #expect(layout.suggestions.allSatisfy { $0.x == layout.editor.x })
        #expect(layout.status.x == layout.editor.x)
    }
}
