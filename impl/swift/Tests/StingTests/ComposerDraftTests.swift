import Foundation
import Testing
import StingRender

struct ComposerDraftTests {
    @Test func inlinePreviewsStayOutOfPromptAndFollowDeletionAndUndo() {
        let draft = NSMutableAttributedString(string: "Compare \u{FFFC} with \u{FFFC} please")
        let first = (draft.string as NSString).range(of: "\u{FFFC}")
        let second = (draft.string as NSString).range(of: "\u{FFFC}", options: .backwards)
        draft.addAttribute(.stingComposerAttachment, value: "image-one", range: first)
        draft.addAttribute(.stingComposerAttachment, value: "image-two", range: second)
        #expect(ComposerDraftContext.promptText(in: draft) == "Compare  with  please")
        #expect(ComposerDraftContext.attachmentIDs(in: draft) == ["image-one", "image-two"])
        let removed = draft.attributedSubstring(from: second)
        draft.deleteCharacters(in: second)
        #expect(ComposerDraftContext.attachmentIDs(in: draft) == ["image-one"])
        draft.insert(removed, at: second.location)
        #expect(ComposerDraftContext.attachmentIDs(in: draft) == ["image-one", "image-two"])
        #expect(ComposerDraftContext.promptText(in: removed).isEmpty)
    }

    @Test func typingOverOrBesideAnAutomaticReferenceRemainsSendable() throws {
        var context = ComposerDraftContext()
        let chip = try requireReference(context.follow(parentID: first.id, reference: first,
            draft: NSAttributedString(string: ""), hasAttachments: false))
        let inherited = chip.attributes(at: 0, effectiveRange: nil)
        let authored = NSAttributedString(string: "hi how are you", attributes: inherited)
        #expect(ComposerDraftContext.promptText(in: authored) == "hi how are you")
        let adjacent = NSMutableAttributedString(attributedString: chip)
        adjacent.append(authored)
        #expect(ComposerDraftContext.promptText(in: adjacent) == "hi how are you")
    }

    @Test func explicitDestinationStaysPinnedEvenBeforeTyping() {
        var context = ComposerDraftContext()
        let draft = context.retarget(
            parentID: "remote-chat", reference: nil, draft: NSAttributedString(string: ""),
            hasAttachments: false, pin: true)
        #expect(
            context.follow(
                parentID: "local-file", reference: nil, draft: draft, hasAttachments: false,
                force: true) == nil)
        #expect(context.parentID == "remote-chat")
        #expect(context.isPinned)
        _ = context.retarget(
            parentID: "other-chat", reference: nil, draft: draft, hasAttachments: false, pin: true)
        #expect(context.parentID == "other-chat")
    }

    private func requireReference(_ value: NSAttributedString?) throws -> NSAttributedString {
        try #require(value)
    }
    private let first = ComposerDraftContext.Reference(id: "first", title: "First chat")
    private let second = ComposerDraftContext.Reference(id: "second", title: "README.md")

    @Test func emptyDraftFollowsSelectionWithoutAccumulatingReferences() throws {
        var context = ComposerDraftContext()
        let initial = try requireReference(
            context.follow(
                parentID: first.id, reference: first,
                draft: NSAttributedString(string: ""), hasAttachments: false))
        let moved = try requireReference(
            context.follow(
                parentID: second.id, reference: second,
                draft: initial, hasAttachments: false))
        #expect(moved.string == "@README.md ")
        #expect(context.parentID == second.id)
        #expect(ComposerDraftContext.promptText(in: moved).isEmpty)
        #expect(
            moved.attribute(.stingResourceID, at: 0, effectiveRange: nil) as? String == second.id)
        #expect(
            context.follow(
                parentID: second.id, reference: second, draft: moved, hasAttachments: false) == nil)
    }

    @Test func authoredDraftAndDestinationSurviveSelectionReopenAndBackgroundChanges() throws {
        var context = ComposerDraftContext()
        let draft = NSMutableAttributedString(
            attributedString: try requireReference(
                context.follow(
                    parentID: first.id, reference: first, draft: NSAttributedString(string: ""),
                    hasAttachments: false)))
        draft.append(NSAttributedString(string: "Explain this code"))
        for force in [false, true] {
            #expect(
                context.follow(
                    parentID: second.id, reference: second, draft: draft,
                    hasAttachments: false, force: force) == nil)
            #expect(
                context.follow(
                    parentID: nil, reference: nil, draft: draft,
                    hasAttachments: false, force: force) == nil)
        }
        #expect(context.parentID == first.id)
        #expect(draft.string == "@First chat Explain this code")
        #expect(ComposerDraftContext.promptText(in: draft) == "Explain this code")
    }

    @Test func manualMentionsAndAttachmentsPreventAutomaticInjection() {
        var context = ComposerDraftContext()
        let mention = NSAttributedString(string: "@My file", attributes: [.stingResourceID: "file"])
        #expect(
            context.follow(
                parentID: first.id, reference: first, draft: mention, hasAttachments: false) == nil)
        #expect(ComposerDraftContext.promptText(in: mention) == "@My file")
        #expect(
            context.follow(
                parentID: first.id, reference: first,
                draft: NSAttributedString(string: ""), hasAttachments: true) == nil)
    }

    @Test func deletingAutomaticReferenceDoesNotRespawnItOnRoutineRefresh() throws {
        var context = ComposerDraftContext()
        let empty = NSAttributedString(string: "")
        _ = try requireReference(
            context.follow(
                parentID: first.id, reference: first, draft: empty, hasAttachments: false))
        #expect(
            context.follow(
                parentID: first.id, reference: first, draft: empty, hasAttachments: false) == nil)
        #expect(
            context.follow(
                parentID: second.id, reference: second, draft: empty, hasAttachments: false)?.string
                == "@README.md ")
    }

    @Test func automaticReferenceReflectsRenamesAndResetsAfterSending() throws {
        var context = ComposerDraftContext()
        let initial = try requireReference(
            context.follow(
                parentID: first.id, reference: first,
                draft: NSAttributedString(string: ""), hasAttachments: false))
        let renamed = ComposerDraftContext.Reference(id: first.id, title: "Renamed chat")
        let updated = try requireReference(
            context.follow(
                parentID: first.id, reference: renamed,
                draft: initial, hasAttachments: false))
        #expect(updated.string == "@Renamed chat ")
        let reset = context.follow(
            parentID: first.id, reference: renamed,
            draft: NSAttributedString(string: ""), hasAttachments: false, force: true)
        #expect(reset?.string == "@Renamed chat ")
    }
}
