import Foundation
import Testing
import StingProviders

struct EditorLanguageServerTests {
    @Test func relativeTokensUseUTF16ColumnsAndResetAtNewlines() {
        let source = "🍏 go()\r\n\nint x;"
        let tokens = EditorSemanticToken.decode([0, 3, 2, 0, 0, 2, 0, 3, 1, 0, 0, 4, 1, 2, 0],
            legend: ["function", "type", "variable"], source: source)
        #expect(tokens.map { (source as NSString).substring(with: $0.range) } == ["go", "int", "x"])
        #expect(EditorSemanticToken.decode([0, Int.max, 1, 0, 0], legend: ["type"], source: source).isEmpty)
    }

    @Test @MainActor func clangQueriesReflectUnsavedEditsAndDiagnostics() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("main.cpp")
        let header = root.appendingPathComponent("math.hpp")
        try "-std=c++17\n".write(to: root.appendingPathComponent("compile_flags.txt"), atomically: true, encoding: .utf8)
        try """
            #include <optional>
            namespace math { inline constexpr std::optional<int> answer = 42; }
            """.write(to: header, atomically: true, encoding: .utf8)
        let source = """
            #include "math.hpp"
            int twice = 2;
            int main() { return math::answer.value_or(0) + twice; }
            """
        try source.write(to: file, atomically: true, encoding: .utf8)
        guard let config = LanguageServerConfiguration.resolve(for: file, workspace: root) else { return }
        let server = EditorLanguageServer(file: file, config: config)
        defer { Task { await server.close() } }
        try await server.open(text: source)
        let headerSymbol = (source as NSString).range(of: "answer").location + 2
        let headerDefinition = try await server.query("definition", text: source, offset: headerSymbol) as? [[String: Any]]
        let headerURI = try #require(headerDefinition?.first?["uri"] as? String)
        let headerURL = try #require(URL(string: headerURI))
        #expect(headerURL.resolvingSymlinksInPath() == header.resolvingSymlinksInPath())
        let hover = try await server.query("hover", text: source, offset: headerSymbol) as? [String: Any]
        let contents = hover?["contents"] as? [String: Any]
        #expect((contents?["value"] as? String)?.contains("answer") == true)
        let unfinished = source.replacingOccurrences(of: "value_or(0) + twice", with: "")
        let member = NSMaxRange((unfinished as NSString).range(of: "answer."))
        let members = try await server.query("completion", text: unfinished, offset: member) as? [String: Any]
        let memberItems = members?["items"] as? [[String: Any]] ?? []
        #expect(memberItems.contains { ($0["label"] as? String)?.contains("value_or") == true })

        let offset = (source as NSString).range(of: "twice", options: .backwards).location + 2
        let definition = try await server.query("definition", text: source, offset: offset) as? [[String: Any]]
        let definitionURI = try #require(definition?.first?["uri"] as? String)
        let definitionURL = try #require(URL(string: definitionURI))
        #expect(server.represents(definitionURL))
        #expect(try await server.query("hover", text: source, offset: offset) is [String: Any])
        let completion = try await server.query("completion", text: source, offset: offset) as? [String: Any]
        #expect((completion?["items"] as? [[String: Any]])?.isEmpty == false)
        let tokens = try await server.semanticTokens(for: source)
        #expect(tokens.contains { $0.type == "function" && (source as NSString).substring(with: $0.range) == "main" })
        let renamed = source.replacingOccurrences(of: "twice", with: "eight")
        let after = try await server.query("definition", text: renamed, offset: offset) as? [[String: Any]]
        let afterURI = try #require(after?.first?["uri"] as? String)
        let afterURL = try #require(URL(string: afterURI))
        #expect(server.represents(afterURL))
        let unsaved = renamed.replacingOccurrences(of: "main", with: "compute")
        let updatedTokens = try await server.semanticTokens(for: unsaved)
        #expect(updatedTokens.contains { $0.type == "function" && (unsaved as NSString).substring(with: $0.range) == "compute" })
        var message: String?
        server.diagnostics = { version, items in
            if version == nil || version == server.version { message = items.first?["message"] as? String }
        }
        try await server.synchronize("int main() { return missing; }\n")
        for _ in 0..<200 where message == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(message?.contains("missing") == true)
        await server.close()
    }

    @Test func projectRootUsesTheLanguageBuildConfigAboveANestedWorkspace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("packages/site/src")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = source.deletingLastPathComponent()
        try "{}".write(to: project.appendingPathComponent("jsconfig.json"), atomically: true, encoding: .utf8)
        try "".write(to: source.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
        let resolved = LanguageServerConfiguration.projectRoot(for: source.appendingPathComponent("app.js"),
            workspace: source, server: "typescript-language-server")
        #expect(resolved.path == project.resolvingSymlinksInPath().path)
    }
}
