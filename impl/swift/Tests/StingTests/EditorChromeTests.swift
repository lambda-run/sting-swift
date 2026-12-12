import Testing
import StingRender

struct EditorChromeTests {
    @Test(arguments: [52.5, 88, 96, 180, 420])
    func actionsAreBoundedAndNeverMaskStatus(width: Double) {
        for status in [
            UIEditorStatus.clean, .modified, .saving, .saved,
            .failure("Permission denied. Try again."),
        ] {
            let rect = Rect(17.5, 31.25, width, UIEditorLayout.height(for: status))
            var list = DisplayList(width: 500, height: 200)
            UIEditorChrome.draw(
                status: status, dirty: status != .clean && status != .saved, in: rect,
                value: "fixture",
                saveAction: .editorSave, doneAction: .editorDone, into: &list)
            for hit in list.hits { #expect(rect.contains(hit.rect)) }
            let actions = list.hits.filter { $0.action == .editorSave || $0.action == .editorDone }
            #expect(
                actions.count
                    == (width < 88
                        ? 0 : (status == .saving || status == .clean || status == .saved ? 1 : 2)))
            for hit in actions {
                #expect(
                    list.hit(
                        x: hit.rect.x + hit.rect.width / 2, y: hit.rect.y + hit.rect.height / 2)?
                        .value == hit.value)
                #expect(hit.value.hasPrefix("fixture."))
            }
        }
    }

    @Test func buttonMotionKeepsFullHitTargets() {
        func frame(_ progress: Double) -> DisplayList {
            var list = DisplayList(width: 420, height: 44)
            UIEditorChrome.draw(
                status: .modified, dirty: true, in: Rect(0, 0, 420, 44),
                presses: [.editorSave: progress, .editorDone: progress],
                hovers: [.editorDone: progress],
                saveAction: .editorSave, doneAction: .editorDone, into: &list)
            return list
        }
        #expect(frame(0).hits.map(\.rect) == frame(0.7).hits.map(\.rect))
        #expect(frame(0).commands.count < frame(0.7).commands.count)
    }

    @Test func closeIntentAndFailureKeepTheirMeaning() {
        var list = DisplayList(width: 420, height: 88)
        UIEditorChrome.draw(
            status: .saving, dirty: true, closing: true, in: Rect(0, 0, 420, 88),
            saveAction: .editorSave, doneAction: .editorDone, into: &list)
        #expect(
            list.hits.contains {
                $0.action == .feedbackStatus && $0.value == "Saving before closing…"
            })
        #expect(
            list.hits.contains {
                $0.action == .editorDone && $0.accessibility.label == "Keep editing without closing"
                    && $0.rect.width >= 96
            })
        #expect(!list.hits.contains { $0.action == .editorSave })
        list = DisplayList(width: 420, height: 88)
        UIEditorChrome.draw(
            status: .failure("File changed outside the editor."), dirty: true,
            in: Rect(0, 0, 420, 88),
            saveAction: .editorSave, doneAction: .editorDone, into: &list)
        #expect(
            list.hits.contains {
                $0.action == .editorSave && $0.accessibility.label == "Retry saving document"
            })
        #expect(
            list.hits.contains {
                $0.value.contains("Your edits are still here. File changed outside the editor.")
            })
    }

    @Test func busyMotionDoesNotMoveActionsAndHonorsReducedMotion() {
        func frame(_ time: Double, _ reduced: Bool = false) -> DisplayList {
            var list = DisplayList(width: 420, height: 44)
            UIEditorChrome.draw(
                status: .saving, dirty: true, in: Rect(0, 0, 420, 44), at: time,
                reduceMotion: reduced,
                saveAction: .editorSave, doneAction: .editorDone, into: &list)
            return list
        }
        func angle(_ list: DisplayList) -> Double? {
            list.commands.compactMap {
                if case .rotatedIcon(_, .spinner, _, let angle) = $0 { return angle }
                return nil
            }.first
        }
        #expect(angle(frame(0)) == 0)
        #expect(angle(frame(0.5)) == Double.pi * 1.5)
        #expect(angle(frame(0.5, true)) == 0 && angle(frame(.infinity)) == 0)
        #expect(frame(0).hits.map(\.rect) == frame(0.5).hits.map(\.rect))
    }
}
