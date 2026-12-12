import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@MainActor private final class BatchSixWheel: NSEvent {
    let owner: NSWindow, number: Int, point: NSPoint, delta: Double
    init(_ window: NSWindow, point: NSPoint, delta: Double) {
        owner = window
        number = window.windowNumber
        self.point = point
        self.delta = delta
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var windowNumber: Int { number }
    override var locationInWindow: NSPoint { point }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { 0 }
    override var scrollingDeltaY: CGFloat { -delta }
    override var phase: NSEvent.Phase { [] }
    override var momentumPhase: NSEvent.Phase { [] }
}

@MainActor enum ComponentBatchSixGalleryChecks {
    static func run(_ c: UILibraryWindow) async throws {
        try await size(1280, 900, c)
        try await ghost(c)
        try await suggested(c)
        try await tags(c)
        print(
            "Native batch-six checks passed: real ghost editor/IME/Tab/hint/focus/visibility, suggested rewrite/review/accept/reject/Undo/reset cancellation, all tag views/width/lanes/selection/journal/delete/Undo and scoped reflow."
        )
    }
    private static func hit(_ id: String, _ c: UILibraryWindow, line: Int = #line) -> HitRegion {
        guard let h = GalleryCheckSupport.frame(c).hits.first(where: { $0.value == id || $0.keyboardID == id }) else {
            preconditionFailure("Missing batch-six target \(id), line \(line)")
        }
        return h
    }
    private static func wait(seconds: Double = 3, line: Int = #line, _ condition: () -> Bool)
        async throws
    {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Batch-six condition timed out at line \(line)")
    }
    private static func size(_ width: Double, _ height: Double, _ c: UILibraryWindow) async throws {
        c.window?.setContentSize(NSSize(width: width, height: height))
        try await wait {
            abs(c.surface.bounds.width - width) < 0.5 && abs(c.surface.bounds.height - height) < 0.5
        }
    }
    private static func jump(_ index: Int, _ c: UILibraryWindow) {
        _ = GalleryCheckSupport.frame(c)
        let target = c.withGalleryLayout {
            UILibrary.navigationScrollTarget(
                index, width: c.surface.bounds.width, height: c.surface.bounds.height)
        }
        c.scroll(-100_000)
        c.scroll(target)
        _ = GalleryCheckSupport.frame(c)
    }
    private static func key(_ code: UInt16, _ c: UILibraryWindow, flags: NSEvent.ModifierFlags = [])
        -> NSEvent
    {
        NativeCheckSupport.key(code, windowNumber: c.window!.windowNumber,
            characters: code == 48 ? "\t" : "",
            ignoringModifiers: code == 48 ? "\t" : "", modifiers: flags,
            timestamp: ProcessInfo.processInfo.systemUptime)
    }
    private static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ c: UILibraryWindow)
        -> NSEvent
    {
        NSEvent.mouseEvent(
            with: type, location: c.surface.convert(p, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: c.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)!
    }
    private static func click(_ id: String, _ c: UILibraryWindow) {
        let r = hit(id, c).rect, p = CGPoint(x: r.x + r.width / 2, y: r.y + r.height / 2)
        c.surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        c.surface.mouseUp(with: mouse(.leftMouseUp, p, c))
        _ = GalleryCheckSupport.frame(c)
    }
    private static func ghost(_ c: UILibraryWindow) async throws {
        jump(110, c)
        click("ghost.text.input", c)
        let field = c.ghostTextField
        guard let editor = field.currentEditor() as? NSTextView else {
            preconditionFailure("Ghost requires a real focused native text editor")
        }
        func replace(_ text: String) {
            editor.insertText(
                text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            _ = GalleryCheckSupport.frame(c)
        }
        replace("Thanks")
        precondition(c.ghostTextPlayback.completion == "Thanks for the quick turnaround!")
        editor.breakUndoCoalescing()
        editor.keyDown(with: key(48, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.ghostTextPlayback.value == "Thanks for the quick turnaround!"
                && field.stringValue == c.ghostTextPlayback.value)
        precondition(
            field.currentEditor() === editor
                && editor.selectedRange().location == editor.string.utf16.count,
            "Accepting Tab must preserve native focus and place the caret at the end")
        try await wait {
            _ = GalleryCheckSupport.frame(c)
            return !c.ghostTextPlayback.isAnimating
        }
        precondition(editor.undoManager?.canUndo == true)
        editor.undoManager?.undo()
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.ghostTextPlayback.value == "Thanks",
            "Completion acceptance must remain one native undoable edit")
        replace("Thanks")
        click("ghost.text.accept", c)
        precondition(
            field.currentEditor() != nil && field.stringValue == "Thanks for the quick turnaround!",
            "The hint must accept without blurring the editor")
        replace("Thanks")
        editor.setMarkedText(
            "Than", selectedRange: NSRange(location: 4, length: 0),
            replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            editor.hasMarkedText() && c.ghostTextPlayback.isComposing
                && !c.ghostTextPlayback.suggestionAvailable)
        precondition(
            !GalleryCheckSupport.frame(c).hits.contains { $0.value == "ghost.text.accept" },
            "An input method draft must not offer completion")
        editor.insertText("Thanks", replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = GalleryCheckSupport.frame(c)
        precondition(!editor.hasMarkedText() && c.ghostTextPlayback.suggestionAvailable)
        jump(0, c)
        precondition(field.isHidden && field.currentEditor() == nil)
        precondition(
            c.ghostTextPlayback.announcementDeadline == nil,
            "Hidden completion must not leave an expired scheduler wake")
        jump(110, c)
        click("ghost.text.input", c)
        guard let resumed = field.currentEditor() as? NSTextView else {
            preconditionFailure("Ghost editor did not reopen")
        }
        resumed.insertText(
            "No match", replacementRange: NSRange(location: 0, length: resumed.string.utf16.count))
        _ = GalleryCheckSupport.frame(c)
        precondition(!c.ghostTextPlayback.suggestionAvailable)
        resumed.keyDown(with: key(48, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            field.currentEditor() == nil,
            "Tab without a suggestion must continue native focus navigation")
    }
    private static func suggested(_ c: UILibraryWindow) async throws {
        jump(111, c)
        let original = c.withGalleryLayout {
            UILibrary.card(111, width: c.surface.bounds.width).height
        }
        click("suggested.edit.request", c)
        precondition(c.suggestedEditPlayback.phase == .rewriting)
        jump(0, c)
        try await wait {
            _ = GalleryCheckSupport.frame(c)
            return c.suggestedEditPlayback.phase == .review
        }
        precondition(
            !c.suggestedEditPlayback.isAnimating,
            "A hidden rewrite may resolve without rendering hidden effects")
        jump(111, c)
        precondition(c.suggestedEditPlayback.after == UILibrary.suggestedEditAfter)
        precondition(
            c.withGalleryLayout { UILibrary.card(111, width: c.surface.bounds.width).height }
                == original,
            "Resolving a rewrite must retain its reserved document extent")
        precondition(
            c.suggestedEditPlayback.addedCount > 0 && c.suggestedEditPlayback.removedCount > 0)
        click("suggested.edit.accept", c)
        precondition(c.suggestedEditPlayback.phase == .applied)
        try await wait {
            _ = GalleryCheckSupport.frame(c)
            return !c.suggestedEditPlayback.isAnimating
        }
        click("suggested.edit.undo", c)
        precondition(c.suggestedEditPlayback.phase == .review)
        click("suggested.edit.reject", c)
        precondition(c.suggestedEditPlayback.phase == .idle)
        click("suggested.edit.request", c)
        click("reset", c)
        try await Task.sleep(for: .milliseconds(950))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.suggestedEditPlayback.phase == .idle && c.suggestedEditPlayback.after == nil,
            "A late rewrite completion must not overwrite Reset")
    }
    private static func tags(_ c: UILibraryWindow) async throws {
        jump(109, c)
        let width = c.surface.bounds.width
        func settled() async throws {
            try await wait {
                _ = GalleryCheckSupport.frame(c)
                return !c.tagsOverTimePlayback.isAnimating
            }
        }
        try await settled()
        precondition(c.tagsOverTimePlayback.view == .auto && c.tagsOverTimePlayback.lanes)
        click("charts.tags.day.busy", c)
        precondition(c.tagsOverTimePlayback.busy && c.tagsOverTimePlayback.day.points.count == 511)
        try await settled()
        let slider = hit("slider:charts.tags.width", c)
        precondition(
            slider.slider?.minimum == 35 && slider.slider?.maximum == 100
                && slider.slider?.step == 1)
        c.handle(slider)
        c.surface.keyDown(with: key(115, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.widthPercent == 35)
        c.surface.keyDown(with: key(119, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.widthPercent == 100)
        let before = c.withGalleryLayout { UILibrary.card(111, width: width).y }
        click("charts.tags.lanes", c)
        try await settled()
        let after = c.withGalleryLayout { UILibrary.card(111, width: width).y }
        precondition(
            !c.tagsOverTimePlayback.lanes && after < before,
            "Removing lanes must move downstream cards and their scroll targets together")
        for view in UITagsOverTime.View.allCases {
            click("charts.tags.view." + view.rawValue, c)
            try await settled()
            precondition(c.tagsOverTimePlayback.view == view)
            precondition(hit("charts.tags.view." + view.rawValue, c).accessibility.checked == true)
        }
        // Journal is the final tab. Its linked selection and local Undo affect
        // only journal rows; the source day remains immutable.
        c.handle(hit("charts.tags.series", c))
        c.surface.keyDown(with: key(124, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.tagsOverTimePlayback.crosshair == 0,
            "The first series arrow must inspect the first sample")
        c.surface.keyDown(with: key(119, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.crosshair == 510)
        c.handle(hit("charts.tags.journal", c))
        c.surface.keyDown(with: key(119, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.active == c.tagsOverTimePlayback.journalTags.last?.id)
        click("charts.tags.day.light", c)
        try await settled()
        let rows = c.tagsOverTimePlayback.journalRows(),
            maximum = max(0, (rows.last.map { $0.y + $0.height } ?? 0) - 250)
        precondition(
            c.tagsOverTimePlayback.journalScroll <= maximum,
            "Switching from a long journal must clamp its offset so the shorter day is never blank")
        c.handle(hit("charts.tags.journal", c))
        c.surface.keyDown(with: key(115, c))
        _ = GalleryCheckSupport.frame(c)
        let id = c.tagsOverTimePlayback.journalTags.first!.id
        let journal = hit("charts.tags.journal", c).rect
        let wheelPoint = c.surface.convert(
            CGPoint(x: journal.x + journal.width / 2, y: journal.y + journal.height / 2), to: nil)
        func wheel(_ delta: Double = 40) {
            c.surface.scrollWheel(with: BatchSixWheel(c.window!, point: wheelPoint, delta: delta))
            _ = GalleryCheckSupport.frame(c)
        }
        wheel()
        precondition(
            c.tagsOverTimePlayback.journalScroll > 0
                && abs(hit("charts.tags.journal", c).rect.y - journal.y) < 0.5,
            "Wheel input inside a scrollable journal must move its rows without double-scrolling the page"
        )
        wheel(max(0, maximum - 10 - c.tagsOverTimePlayback.journalScroll))
        let beforeCrossing = hit("charts.tags.journal", c).rect.y
        wheel(70)
        precondition(
            abs(c.tagsOverTimePlayback.journalScroll - maximum) < 0.5
                && abs(hit("charts.tags.journal", c).rect.y - (beforeCrossing - 60)) < 0.5,
            "A wheel event crossing the journal boundary must transfer its unused60px to the page")
        c.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "charts.tags.tag." + id))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.picked == id)
        c.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "charts.tags.delete." + id))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.tagsOverTimePlayback.removed.contains(id)
                && !c.tagsOverTimePlayback.journalTags.contains { $0.id == id })
        c.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "charts.tags.undo"))
        _ = GalleryCheckSupport.frame(c)
        precondition(!c.tagsOverTimePlayback.removed.contains(id))
        c.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "charts.tags.view.auto"))
        try await settled()
        click("charts.tags.view.auto", c)
        c.surface.keyDown(with: key(124, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.tagsOverTimePlayback.view == .pins)
        // Jump while the preceding card is still changing height. The target
        // must follow its current document position instead of a stale offset.
        c.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "library.nav.item.c111"))
        try await wait {
            let list = GalleryCheckSupport.frame(c)
            guard let actual = list.hits.first(where: { $0.value == "suggested.edit.request" })
            else { return false }
            return c.withGalleryLayout {
                let card = UILibrary.card(111, width: width),
                    body = Rect(card.x + 20, card.y + 80, card.width - 40, card.height - 100)
                let expected = c.suggestedEditPlayback.layout(in: body).buttons.first {
                    $0.action == .request
                }!.bounds
                let scroll = UILibrary.navigationScrollTarget(
                    111, width: width, height: c.surface.bounds.height)
                return abs(actual.rect.y - (expected.y - scroll)) < 0.5
            }
        }
        let anchored = hit("suggested.edit.request", c).rect.y
        c.scroll(20)
        _ = GalleryCheckSupport.frame(c)
        precondition(
            abs(hit("suggested.edit.request", c).rect.y - (anchored - 20)) < 0.5,
            "Manual scrolling must release the animated navigation target")
        try await size(420, 740, c)
        jump(109, c)
        try await settled()
        let card = c.withGalleryLayout { UILibrary.card(109, width: c.surface.bounds.width) }
        precondition(card.width > 0 && card.height.isFinite)
        jump(0, c)
        _ = GalleryCheckSupport.frame(c)
        precondition(
            !c.tagsOverTimePlayback.isAnimating && c.tagsOverTimePlayback.nextDeadline == nil)
    }
}
