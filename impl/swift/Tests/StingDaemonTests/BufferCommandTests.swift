import Testing
import StingProtocol

struct BufferCommandTests {
    @Test(arguments: ["q", "q!", "qa", "qa!", "w", "wq", "bd", "bd!", "bn", "bp"])
    func acceptsCommandsWithOptionalColon(command: String) {
        #expect(BufferCommand(input: command)?.rawValue == command)
        #expect(BufferCommand(input: "  :" + command + "\n")?.rawValue == command)
    }
    @Test func aliasesKeepDiscardAndScopeExplicit() {
        #expect(BufferCommand(input: ":qall!") == .forceQuitAll)
        #expect(BufferCommand(input: ":bdelete!") == .forceDelete)
        #expect(BufferCommand(input: ":quit") == .quit)
        #expect(BufferCommand(input: ":qs") == .writeQuit)
        #expect(BufferCommand(input: ":x") == .writeQuit)
        #expect(BufferCommand(input: ":bnext") == .next)
        #expect(BufferCommand(input: ":bprevious") == .previous)
        #expect(BufferCommand.quitAll.all && !BufferCommand.quitAll.force)
        #expect(BufferCommand.forceQuitAll.all && BufferCommand.forceQuitAll.force)
        #expect(!BufferCommand.forceDelete.all && BufferCommand.forceDelete.force)
        #expect(BufferCommand.writeQuit.writes && !BufferCommand.writeQuit.force)
        for input in ["", ":", "q!!", "qa !", "q filename", "q | !rm", "w!", "Q"] {
            #expect(BufferCommand(input: input) == nil)
        }
    }
    @Test func commandIsInTheNormalModeCatalog() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(registry.definitions.contains { $0.id == .bufferCommand })
    }
}
