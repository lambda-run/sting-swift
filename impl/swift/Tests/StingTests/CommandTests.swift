import Testing
import Foundation
import StingProtocol

struct CommandTests {
    @Test func vimCountsAndSequencesShareTheRegistry() throws {
        let registry=try CommandRegistry(definitions:CommandRegistry.catalog)
        var input=NormalKeyState()
        #expect(input.consume("1",registry:registry)==nil)
        #expect(input.consume("0",registry:registry)==nil)
        let next=input.consume("j",registry:registry)
        #expect(next?.id == .next && next?.count==10)
        #expect(input.consume("g",registry:registry)==nil)
        #expect(input.consume("g",registry:registry)?.id == .firstRow)
        #expect(input.consume("g",registry:registry)==nil)
        #expect(input.consume("t",registry:registry)?.id == .goRow)
    }
    @Test func rowJumpCancelsAndPassesNavigationBackWithoutTrappingKeys() throws {
        #expect(CommandFocusPolicy.allows(.debugCopy,in:.textInput))
        #expect(CommandFocusPolicy.allows(.debugCopy,in:.dialog))
        var prompt=RowJumpInput(),normal=NormalKeyState()
        let registry=try CommandRegistry(definitions:CommandRegistry.catalog)
        prompt.begin(); #expect(prompt.consume("1") == .editing)
        #expect(prompt.consume("2") == .editing); #expect(prompt.consume("return") == .jump(11))
        prompt.begin(); #expect(prompt.consume("escape") == .cancelled && !prompt.isActive)
        prompt.begin(); #expect(prompt.consume("g") == .pass && !prompt.isActive)
        #expect(normal.consume("g",registry:registry)==nil)
        #expect(normal.consume("g",registry:registry)?.id == .firstRow)
        #expect(registry.resolve("shift+v",scope:.normal) == .visualRows)
    }
    @Test func keymapRemapsStableCommandWithoutChangingDefinition() throws {
        let base=try CommandRegistry(definitions:CommandRegistry.catalog)
        let remapped=try base.applying(KeymapDocument(bindings:["focus":"s","split":"cmd+alt+v"]))
        #expect(remapped.resolve("s",scope:.normal) == .focus)
        #expect(remapped.resolve("i",scope:.normal)==nil)
        #expect(remapped.resolve("cmd+alt+v",scope:.normal) == .split)
        #expect(remapped.definitions.count==base.definitions.count)
    }
    @Test func invalidAndConflictingBindingsAreRejected() throws {
        let base=try CommandRegistry(definitions:CommandRegistry.catalog)
        for bindings in [["focus":"j"],["missing":"p"],["focus":"weird+i"],["split":"cmd+q"],["split":"i"]] {
            #expect(throws:(any Error).self) { try base.applying(KeymapDocument(bindings:bindings)) }
        }
    }
    @Test func slotMetadataAndViewIntentsRoundTrip() throws {
        let intent=try #require(ViewIntent.parse("show me cpu, bandwidth, ram and total procs"))
        try intent.validate()
        #expect(intent.columns.contains(.cpu))
        #expect(intent.columns.contains(.bandwidth))
        #expect(MetricColumn.cpu.definition.typeLabel=="percent")
        let data=try JSONEncoder().encode(intent)
        #expect(try JSONDecoder().decode(ViewIntent.self,from:data).columns==intent.columns)
    }
}
