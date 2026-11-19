import Foundation
import Testing
import StingProtocol
import StingRender

struct LineNumberCaptureTests {
    @Test func multiDigitEntryWaitsUntilTheLastDigitSettles() {
        var capture = LineNumberCapture()
        capture.arm("2", at: 0)
        let beforeSecondDigit = capture.take(at: 0.2)
        #expect(beforeSecondDigit == nil)
        capture.arm("28", at: 0.3)
        let oldDeadline = capture.take(at: 0.46)
        #expect(oldDeadline == nil && capture.digits == "28")
        let jump = capture.take(at: 0.76)
        #expect(jump == 27 && !capture.isActive)
        let second = capture.take(at: 1)
        #expect(second == nil)
    }
    @Test func immediateCommitCancellationAndZeroAreExplicit() {
        var capture = LineNumberCapture()
        capture.arm("5", at: 10)
        let jump = capture.take(at: 10.1, immediately: true)
        #expect(jump == 4)
        capture.arm("28", at: 20)
        capture.cancel()
        let cancelled = capture.take(at: 30)
        #expect(cancelled == nil)
        capture.arm("0", at: 40)
        let zero = capture.take(at: 41)
        #expect(zero == nil && !capture.isActive)
        capture.arm("1234567", at: 50)
        #expect(!capture.isActive)
    }
    @Test func followingCommandsKeepCountsAndBackspaceEditsThePrefix() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        var keys = NormalKeyState(), capture = LineNumberCapture()
        _ = keys.consume("5", registry: registry)
        capture.arm(keys.digits, at: 0)
        capture.cancel() // A command arrived before expiry.
        let command = keys.consume("j", registry: registry)
        #expect(command?.id == .next && command?.count == 5)
        let abandoned = capture.take(at: 1)
        #expect(abandoned == nil)
        _ = keys.consume("2", registry: registry)
        _ = keys.consume("8", registry: registry)
        let removed = keys.removeCountDigit()
        #expect(removed && keys.digits == "2")
        capture.arm(keys.digits, at: 2)
        let revised = capture.take(at: 3)
        #expect(revised == 1)
        keys.reset()
        _ = keys.consume("3", registry: registry)
        let repeated = keys.consume(".", registry: registry)
        #expect(repeated?.id == .repeatLast && repeated?.count == 3)
        _ = keys.consume("5", registry: registry)
        let absolute = keys.consume("shift+g", registry: registry)
        #expect(absolute?.id == .lastRow && absolute?.count == 5)
    }
    @Test func experimentalSettingIsOptInSearchableAndPersists() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let definition = try #require(registry[GeneralSettings.experimentalLineNumberMovement.id])
        var settings = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        #expect(!settings.experimentalLineNumberMovement)
        #expect(definition.matches("experimental") && definition.matches("debounce"))
        try definition.apply(.toggle, in: &settings)
        let restored = try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.experimentalLineNumberMovement)
        try definition.apply(.reset, in: &settings)
        #expect(!settings.experimentalLineNumberMovement)
    }
    @Test func sourceJumpsUseLogicalLinesDespiteWrappingAndUnicode() {
        let text = "😀 first\r\nsecond\nthird\n"
        #expect(LineNumberCapture.utf16Offset(in: text, line: 1) == 10)
        #expect(LineNumberCapture.utf16Offset(in: text, line: 2) == 17)
        #expect(LineNumberCapture.utf16Offset(in: text, line: 999) == text.utf16.count)
        let layout = SourcePreviewLayout(String(repeating: "long ", count: 40) + "\nsecond\nthird", path: "a.txt", width: 160)
        let row = layout.rows.firstIndex { $0.line == 2 }!
        #expect(row > 1)
        #expect(layout.scrollOffset(forLine: 1, height: 20) == Double(row) * 20 + 12)
    }
}
