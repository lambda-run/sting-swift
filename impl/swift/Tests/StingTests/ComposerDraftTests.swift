import Foundation
import Testing
import StingRender

struct ComposerDraftTests {
    private func requireReference(_ value: NSAttributedString?) throws -> NSAttributedString {
        try #require(value)
    }
    private let first = ComposerDraftContext.Reference(id: "first", title: "First chat")
    private let second = ComposerDraftContext.Reference(id: "second", title: "README.md")

    @Test func emptyDraftFollowsSelectionWithoutAccumulatingReferences() throws {
        var context = ComposerDraftContext()
        let initial = try requireReference(context.follow(parentID: first.id, reference: first,
                                                  draft: NSAttributedString(string: ""), hasAttachments: false))
        let moved = try requireReference(context.follow(parentID: second.id, reference: second,
                                                draft: initial, hasAttachments: false))
        #expect(moved.string == "@README.md ")
        #expect(context.parentID == second.id)
        #expect(ComposerDraftContext.promptText(in: moved).isEmpty)
        #expect(moved.attribute(.stingResourceID, at: 0, effectiveRange: nil) as? String == second.id)
        #expect(context.follow(parentID: second.id, reference: second, draft: moved, hasAttachments: false) == nil)
    }

    @Test func authoredDraftAndDestinationSurviveSelectionReopenAndBackgroundChanges() throws {
        var context = ComposerDraftContext()
        let draft = NSMutableAttributedString(attributedString: try requireReference(context.follow(
            parentID: first.id, reference: first, draft: NSAttributedString(string: ""), hasAttachments: false)))
        draft.append(NSAttributedString(string: "Explain this code"))
        for force in [false, true] {
            #expect(context.follow(parentID: second.id, reference: second, draft: draft,
                                   hasAttachments: false, force: force) == nil)
            #expect(context.follow(parentID: nil, reference: nil, draft: draft,
                                   hasAttachments: false, force: force) == nil)
        }
        #expect(context.parentID == first.id)
        #expect(draft.string == "@First chat Explain this code")
        #expect(ComposerDraftContext.promptText(in: draft) == "Explain this code")
    }

    @Test func manualMentionsAndAttachmentsPreventAutomaticInjection() {
        var context = ComposerDraftContext()
        let mention = NSAttributedString(string: "@My file", attributes: [.stingResourceID: "file"])
        #expect(context.follow(parentID: first.id, reference: first, draft: mention, hasAttachments: false) == nil)
        #expect(ComposerDraftContext.promptText(in: mention) == "@My file")
        #expect(context.follow(parentID: first.id, reference: first,
                               draft: NSAttributedString(string: ""), hasAttachments: true) == nil)
    }

    @Test func deletingAutomaticReferenceDoesNotRespawnItOnRoutineRefresh() throws {
        var context = ComposerDraftContext()
        let empty = NSAttributedString(string: "")
        _ = try requireReference(context.follow(parentID: first.id, reference: first, draft: empty, hasAttachments: false))
        #expect(context.follow(parentID: first.id, reference: first, draft: empty, hasAttachments: false) == nil)
        #expect(context.follow(parentID: second.id, reference: second, draft: empty, hasAttachments: false)?.string == "@README.md ")
    }

    @Test func automaticReferenceReflectsRenamesAndResetsAfterSending() throws {
        var context = ComposerDraftContext()
        let initial = try requireReference(context.follow(parentID: first.id, reference: first,
                                                  draft: NSAttributedString(string: ""), hasAttachments: false))
        let renamed = ComposerDraftContext.Reference(id: first.id, title: "Renamed chat")
        let updated = try requireReference(context.follow(parentID: first.id, reference: renamed,
                                                  draft: initial, hasAttachments: false))
        #expect(updated.string == "@Renamed chat ")
        let reset = context.follow(parentID: first.id, reference: renamed,
                                   draft: NSAttributedString(string: ""), hasAttachments: false, force: true)
        #expect(reset?.string == "@Renamed chat ")
    }
}
