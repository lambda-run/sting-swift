import Testing
import StingRender
import OneShotUICatalogSupport

struct OneTimeCodeTests {
    @Test func typingAdvancesAndEmptyBackspaceMovesWithoutDeletingPreviousDigit() {
        var code = UIOneTimeCode()
        let first = code.insert("1", at: 0), invalid = code.insert("x", at: 1),
            second = code.insert("2", at: 1)
        #expect(first == 1 && invalid == 1 && second == 2 && code.value == "12" && !code.complete)
        let previous = code.backspace(at: 2)
        #expect(previous == 1 && code.value == "12")
        let cleared = code.backspace(at: 1)
        #expect(cleared == 1 && code.value == "1")
    }
    @Test func pasteNormalizesNumericKeyboardsAndReplacesTheWholeCode() {
        var code = UIOneTimeCode()
        let focus = code.insert("１２٣٤ 56", at: 4, paste: true)
        #expect(focus == 5 && code.complete && code.value == "123456")
        let partial = code.insert("98", at: 3, paste: true)
        #expect(partial == 2 && !code.complete && code.value == "98" && code.digits[5].isEmpty)
        code.insert("", at: 0)
        #expect(code.value == "8")
    }
    @Test func nativeAndExportedCodeCellsUseTheSameMovingTargets() {
        var code = UIOneTimeCode()
        code.insert("123456", at: 0, paste: true)
        var list = DisplayList(width: 390, height: 260)
        UIOneTimeCodeField.draw(
            code, in: Rect(20, 80, 294, 48), nativeEditor: true, verified: true, offsets: [2: -5],
            editAction: .editCode, into: &list)
        let layout = UIOneTimeCodeLayout(in: Rect(20, 80, 294, 48), offsets: [2: -5])
        #expect(list.hits.count == 6 && list.hits[2].rect == layout.cells[2])
        #expect(list.hits.allSatisfy { $0.accessibility.hidden == true && $0.rect.height >= 32 })
        #expect(Set(list.hits.compactMap(\.keyboardID)).count == 6)
        #expect(
            !list.commands.contains {
                if case .centerText(_, let text, _, _, _) = $0 { return text == "3" }
                return false
            })
    }
    @Test func celebrationIsFiniteStaggeredAndRespectsReducedMotion() {
        let offsets = UIOneTimeCodeField.celebration(at: 1.1, completedAt: 1)
        #expect(offsets[0] != nil && offsets[5] == nil)
        #expect(UIOneTimeCodeField.celebration(at: 1.1, completedAt: 1, reduceMotion: true).isEmpty)
        #expect(UIOneTimeCodeField.celebration(at: 2, completedAt: 1).isEmpty)
        #expect(UIOneTimeCodeField.celebration(at: .nan, completedAt: 1).isEmpty)
    }
    @Test func rejectedCompletionReplaysForNewAttemptsAndClearsWhileEditing() {
        var state = UILibraryState(), code = UIOneTimeCode()
        code.insert("123453", at: 0, paste: true)
        state.updateCode(code, completedAttempt: true, at: 1)
        #expect(state.codeFailureBegan == 1 && state.codeSuccessBegan == nil && !state.codeVerified)
        state.updateCode(code, completedAttempt: false, at: 1.1)
        #expect(
            state.codeFailureBegan == 1,
            "Unchanged focus or ignored text must not start another rejection")
        state.updateCode(code, completedAttempt: true, at: 2)
        #expect(state.codeFailureBegan == 2, "Repeating an invalid paste is a new attempt")
        code.backspace(at: 5)
        state.updateCode(code, completedAttempt: false, at: 2.05)
        #expect(state.codeFailureBegan == nil && state.codeSuccessBegan == nil)
        code.insert("6", at: 5)
        state.updateCode(code, completedAttempt: true, at: 3)
        #expect(state.codeVerified && state.codeSuccessBegan == 3 && state.codeFailureBegan == nil)
    }
    @Test func rejectionAndErrorEntranceAreFiniteBoundedAndRespectReducedMotion() {
        let right = UIOneTimeCodeField.rejectionOffset(at: 1.05, began: 1),
            left = UIOneTimeCodeField.rejectionOffset(at: 1.1, began: 1)
        #expect(right > 0 && left < 0 && abs(right) <= 8 && abs(left) <= 8)
        #expect(UIOneTimeCodeField.rejectionOffset(at: 1.1, began: 1, reduceMotion: true) == 0)
        #expect(UIOneTimeCodeField.rejectionOffset(at: 2, began: 1) == 0)
        #expect(UIOneTimeCodeField.rejectionOffset(at: .nan, began: 1) == 0)
        #expect(UIOneTimeCodeField.rejectionOffset(at: 1, began: .infinity) == 0)
        #expect(UIOneTimeCodeField.errorEntrance(at: 1, began: 1) == 0)
        #expect(UIOneTimeCodeField.errorEntrance(at: 1.2, began: 1) == 1)
        #expect(UIOneTimeCodeField.errorEntrance(at: 1, began: 1, reduceMotion: true) == 1)
    }
    @Test func rejectionMovesAllPaintedTargetsAndNativeLayoutsTogetherWithoutChangingFocusIDs() {
        var code = UIOneTimeCode()
        code.insert("123453", at: 0, paste: true)
        let rect = Rect(20, 80, 294, 48),
            dx = UIOneTimeCodeField.rejectionOffset(at: 1.1, began: 1),
            base = UIOneTimeCodeLayout(in: rect)
        let layout = UIOneTimeCodeLayout(in: rect, horizontalOffset: dx)
        var list = DisplayList(width: 390, height: 260)
        UIOneTimeCodeField.draw(
            code, in: rect, focused: 5, nativeEditor: true, invalid: true, horizontalOffset: dx,
            editAction: .editCode, into: &list)
        for index in 0..<6 {
            #expect(list.hits[index].rect == layout.cells[index])
            #expect(abs(layout.cells[index].x - base.cells[index].x - dx) < 0.000001)
            #expect(layout.cells[index].y == base.cells[index].y)
            #expect(list.hits[index].keyboardID == "otp.\(index)")
        }
    }
}
