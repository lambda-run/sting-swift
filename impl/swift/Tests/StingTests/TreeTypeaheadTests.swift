import Testing
import StingRender

struct TreeTypeaheadTests {
    @Test func narrowsInDisplayOrderAndStartsAgainAfterAPause() {
        var trie = TreeNameTrie()
        for (row, name) in ["prompt.md", "port.md", "PORT.md", ".gitignore"].enumerated() {
            trie.insert(name, row: row)
        }
        var typing = TreeTypeahead()
        typing.append("P", at: 1)
        #expect(trie.firstRow(withPrefix: typing.prefix) == 0)
        typing.append("o", at: 1.1)
        #expect(trie.firstRow(withPrefix: typing.prefix) == 1)
        typing.backspace(at: 1.2)
        typing.append("r", at: 1.3)
        #expect(trie.firstRow(withPrefix: typing.prefix) == 0)
        typing.append(".g", at: 3)
        #expect(trie.firstRow(withPrefix: typing.prefix) == 3)
        #expect(trie.firstRow(withPrefix: "post") == nil)
        trie.insert("po", row: 4)
        trie.insert("portal", row: 5)
        #expect(trie.firstRow(withPrefix: "po") == 1)
        #expect(trie.firstRow(withPrefix: "porta") == 5)
        #expect(trie.firstRow(withPrefix: "prompt.mdX") == nil)
    }
}
