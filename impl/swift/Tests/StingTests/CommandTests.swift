import Testing
import Foundation
import StingProtocol

struct CommandTests {
    @Test func uiPlaygroundIsNotAProductionAppCommand() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(
            !registry.definitions.contains {
                $0.id.rawValue == "ui.library" || $0.title == "UI Library…"
            })
        #expect(!CommandFocusPolicy.allows(CommandID(rawValue: "ui.library"), in: .textInput))
    }
    @Test func newBufferAndWindowWorkFromEveryAppFocus() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(registry.resolve("ctrl+n", scope: .global) == .newBuffer)
        #expect(registry.resolve("ctrl+shift+n", scope: .global) == .newWindow)
        #expect(registry.resolve("cmd+n", scope: .global) == .conversation)
        for focus in [CommandFocus.workspace, .textInput, .document, .dialog] {
            #expect(CommandFocusPolicy.allows(.newBuffer, in: focus))
            #expect(CommandFocusPolicy.allows(.newWindow, in: focus))
        }
    }

    @Test func textSizeShortcutsWorkInEveryEditingContext() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        let shortcuts: [(String, CommandID)] = [
            ("cmd+=", .textSizeIncrease), ("cmd+plus", .textSizeIncreasePlus),
            ("cmd+-", .textSizeDecrease), ("cmd+0", .textSizeReset),
        ]
        for (shortcut, command) in shortcuts {
            #expect(registry.resolve(shortcut, scope: .global) == command)
            for context in [CommandFocus.workspace, .textInput, .document, .dialog] {
                #expect(CommandFocusPolicy.allows(command, in: context))
            }
        }
        let custom = try registry.applying(
            .init(bindings: [CommandID.textSizeIncrease.rawValue: "cmd+shift+]"]))
        #expect(custom.resolve("cmd+shift+]", scope: .global) == .textSizeIncrease)
        #expect(custom.resolve("cmd+=", scope: .global) == nil)
    }

    @Test func vimCountsAndSequencesShareTheRegistry() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(registry.resolve("r", scope: .normal) == .refresh)
        #expect(registry.resolve("cmd+r", scope: .normal) == .discover)
        #expect(registry.resolve("r", scope: .notifications) == .noticeRead)
        var input = NormalKeyState()
        #expect(input.consume("1", registry: registry) == nil)
        #expect(input.consume("0", registry: registry) == nil)
        let next = input.consume("j", registry: registry)
        #expect(next?.id == .next && next?.count == 10)
        #expect(input.consume("g", registry: registry) == nil)
        #expect(input.consume("g", registry: registry)?.id == .firstRow)
        #expect(input.consume("g", registry: registry) == nil)
        #expect(input.consume("t", registry: registry)?.id == .goRow)
    }
    @Test func rowJumpCancelsAndPassesNavigationBackWithoutTrappingKeys() throws {
        #expect(CommandFocusPolicy.allows(.debugCopy, in: .textInput))
        #expect(CommandFocusPolicy.allows(.debugCopy, in: .dialog))
        var prompt = RowJumpInput(), normal = NormalKeyState()
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        prompt.begin()
        #expect(prompt.consume("1") == .editing)
        #expect(prompt.consume("2") == .editing)
        #expect(prompt.consume("return") == .jump(11))
        prompt.begin()
        #expect(prompt.consume("escape") == .cancelled && !prompt.isActive)
        prompt.begin()
        #expect(prompt.consume("g") == .pass && !prompt.isActive)
        #expect(normal.consume("g", registry: registry) == nil)
        #expect(normal.consume("g", registry: registry)?.id == .firstRow)
        #expect(registry.resolve("shift+v", scope: .normal) == .visualRows)
    }
    @Test func keymapRemapsStableCommandWithoutChangingDefinition() throws {
        let base = try CommandRegistry(definitions: CommandRegistry.catalog)
        let remapped = try base.applying(
            KeymapDocument(bindings: ["focus": "s", "split": "cmd+alt+v"]))
        #expect(remapped.resolve("s", scope: .normal) == .focus)
        #expect(remapped.resolve("i", scope: .normal) == nil)
        #expect(remapped.resolve("cmd+alt+v", scope: .normal) == .split)
        #expect(remapped.definitions.count == base.definitions.count)
    }
    @Test func invalidAndConflictingBindingsAreRejected() throws {
        let base = try CommandRegistry(definitions: CommandRegistry.catalog)
        for bindings in [
            ["focus": "j"], ["missing": "p"], ["focus": "weird+i"], ["split": "cmd+q"],
            ["split": "i"],
        ] {
            #expect(throws: (any Error).self) {
                try base.applying(KeymapDocument(bindings: bindings))
            }
        }
    }
    @Test func savedKeymapDropsOnlyTheRetiredShowTabsBinding() throws {
        let data = Data(#"{"bindings":{"tab.toggle":"ctrl+n","focus":"s"}}"#.utf8)
        let keymap = try JSONDecoder().decode(KeymapDocument.self, from: data)
        #expect(keymap.bindings == ["focus": "s"])
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog, keymap: keymap)
        #expect(registry.resolve("s", scope: .normal) == .focus)
        #expect(registry.resolve("ctrl+n", scope: .global) == .newBuffer)
        #expect(!registry.definitions.contains { $0.id.rawValue == "tab.toggle" })
    }
    @Test func automaticNormalBindingsAvoidCountsAndSequencePrefixes() throws {
        let action = CommandID(rawValue: "automatic")
        let prefix = CommandID(rawValue: "prefix")
        let registry = try CommandRegistry(definitions: [
            .init(prefix, "Existing sequence", .normal, "a b"),
            .init(action, "Automatic action", .normal),
        ])
        let key = try #require(registry.binding(for: action))
        #expect(key != "a" && key.first?.isNumber == false)
        var input = NormalKeyState()
        #expect(input.consume(key, registry: registry)?.id == action)
        #expect(input.consume("1", registry: registry) == nil)
        #expect(input.consume("0", registry: registry) == nil)
        #expect(input.consume(key, registry: registry)?.count == 10)
        #expect(input.consume("a", registry: registry) == nil)
        #expect(input.consume("b", registry: registry)?.id == prefix)
    }

    @Test func remappingDoesNotRenumberOtherAutomaticBindings() throws {
        let first = CommandID(rawValue: "auto.first")
        let second = CommandID(rawValue: "auto.second")
        let registry = try CommandRegistry(definitions: [
            .init(first, "First", .normal), .init(second, "Second", .normal),
        ])
        let key = try #require(registry.binding(for: second))
        let remapped = try registry.applying(.init(bindings: [first.rawValue: "z"]))
        #expect(remapped.binding(for: second) == key)
        #expect(remapped.resolve("z", scope: .normal) == first)
    }

    @Test func sequencesNormalizeAliasesAndRejectAmbiguousBindings() throws {
        let action = CommandID(rawValue: "sequence")
        let registry = try CommandRegistry(definitions: [
            .init(action, "Sequence", .normal, "control+g t")
        ])
        var input = NormalKeyState()
        #expect(input.consume("CONTROL+g", registry: registry) == nil)
        #expect(input.pending == "ctrl+g")
        #expect(input.consume("T", registry: registry)?.id == action)
        #expect(input.consume("g", registry: registry) == nil)
        #expect(input.consume("ESC", registry: registry) == nil && input.pending.isEmpty)
        let other = CommandID(rawValue: "other")
        for key in ["1", "1 j", "ctrl++x", "unknown+x"] {
            #expect(throws: (any Error).self) {
                try CommandRegistry(definitions: [.init(action, "Invalid", .normal, key)])
            }
        }
        #expect(throws: (any Error).self) {
            try CommandRegistry(definitions: [
                .init(action, "Short", .normal, "g"), .init(other, "Long", .normal, "g g"),
            ])
        }
        #expect(throws: (any Error).self) {
            try CommandRegistry(definitions: [
                .init(action, "Global", .global, "ctrl+y"),
                .init(other, "Notification", .notifications, "control+y"),
            ])
        }
    }

    @Test func slotMetadataAndViewIntentsRoundTrip() throws {
        #expect(ViewIntent.parse("show me total tps here and add a gpu sparkline") == nil)
        let intent = try #require(ViewIntent.parse("columns cpu, bandwidth, ram and procs"))
        try intent.validate()
        #expect(intent.columns.contains(.cpu))
        #expect(intent.columns.contains(.bandwidth))
        #expect(MetricColumn.cpu.definition.typeLabel == "percent")
        let data = try JSONEncoder().encode(intent)
        #expect(try JSONDecoder().decode(ViewIntent.self, from: data).columns == intent.columns)
    }
}
