import Foundation
import Testing
import StingAppKit
import StingLSP
import StingProviders
import StingRender

struct LanguageExtensionTests {
    @Test func jsonTokensAndDiagnosticsTrackUTF16() throws {
        let source = "{\r\n  \"🍏\": [true, false, null, -2.4e+1, \"\\u0031\"]\r\n}"
        let doc = JSONDocument(source, allowsComments: false)
        #expect(doc.diagnostics.isEmpty)
        let tokens = EditorSemanticToken.decode(doc.tokens, legend: JSONDocument.legend, source: source)
        #expect(tokens.map { (source as NSString).substring(with: $0.range) } ==
            ["\"🍏\"", "true", "false", "null", "-2.4e+1", "\"\\u0031\""])
        #expect(doc.hover(line: 1, column: 3) == "JSON property")
        let partial = JSONDocument("{\"🍏\": tr", allowsComments: false)
        #expect(partial.completions(line: 0, column: 9) == ["true"])
        let range = try #require(partial.diagnostics.first?["range"] as? [String: [String: Int]])
        #expect(range["start"]?["character"] == 9)
    }

    @Test(arguments: ["", "{", "[01]", "1e+", "[1,]", "{\"k\":}", "\"\\q\"", "true false",
        String(repeating: "[", count: 600)])
    func rejectsMalformedJSON(_ text: String) {
        #expect(!JSONDocument(text, allowsComments: false).diagnostics.isEmpty)
    }

    @Test func commentsAndTrailingCommasRequireJSONC() {
        let text = "/* one\n two */ [1, // comment\n  2,]"
        #expect(!JSONDocument(text, allowsComments: false).diagnostics.isEmpty)
        let doc = JSONDocument(text, allowsComments: true)
        #expect(doc.diagnostics.isEmpty)
        let tokens = EditorSemanticToken.decode(doc.tokens, legend: JSONDocument.legend, source: text)
        #expect(tokens.map(\.type) == ["comment", "comment", "number", "comment", "number"])
        #expect(!JSONDocument("/* unclosed", allowsComments: true).diagnostics.isEmpty)
    }

    @MainActor @Test func userEditsReloadAndInvalidChangesKeepTheLastValidRegistration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = DesktopSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await settings.connect(directory: root)
        let file = try #require(settings.file)
        let valid = #"{"languageServers":{"zen":{"language":"zen","executable":"/local/zen-lsp"}}}"#
        try Data(valid.utf8).write(to: file, options: .atomic)
        for _ in 0..<80 where settings.languageServers["zen"] == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(settings.languageServers["zen"]?.executable == "/local/zen-lsp")
        try Data("{".utf8).write(to: file, options: .atomic)
        for _ in 0..<80 where settings.error == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(settings.error != nil)
        #expect(settings.languageServers["zen"]?.executable == "/local/zen-lsp")
    }

    @Test func overridesAndBundledDiscovery() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in ["zen-lsp", "sting-json-lsp", "vscode-json-language-server", "custom"] {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let settings = """
            {"languageServers":{
              "zen":{"language":"zen-next","executable":"\(root.path)/custom","arguments":["--stdio"]},
              "json":{"enabled":false}}}
            """
        let parsed = try JSONDecoder().decode(UserSettings.self, from: Data(settings.utf8))
        let roundTrip = try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(parsed))
        #expect(parsed.languageServers == roundTrip.languageServers)
        func config(_ ext: String, custom: Bool = false, paths: [String] = []) -> LanguageServerConfiguration? {
            LanguageServerConfiguration.resolve(for: root.appendingPathComponent("test." + ext), workspace: root,
                override: custom ? parsed.languageServers[ext] : nil, paths: paths, bundledDirectory: root)
        }
        #expect(config("zen")?.executable.lastPathComponent == "zen-lsp")
        let preview = LanguageServerConfiguration.resolve(for: root.appendingPathComponent("test.z"),
            workspace: root, preview: true, paths: [], bundledDirectory: root)
        #expect(preview?.arguments == ["--syntax-only"])
        #expect(config("zen", custom: true)?.executable.lastPathComponent == "custom")
        #expect(config("zen", custom: true)?.language == "zen-next")
        #expect(config("zen", custom: true)?.arguments == ["--stdio"])
        #expect(config("json", custom: true) == nil)
        #expect(config("JSON")?.executable.lastPathComponent == "sting-json-lsp")
        #expect(config("jsonc")?.language == "jsonc")
        #expect(config("json", paths: [root.path])?.executable.lastPathComponent == "vscode-json-language-server")
    }

    @Test(arguments: [
        #"{"json":{"executable":"./project/server","language":"json"}}"#,
        #"{"json":{"enabled":false,"typo":true}}"#,
        #"{".json":{"enabled":false}}"#
    ])
    func invalidRegistrationsFailSettingsValidation(_ value: String) {
        let data = Data("{\"languageServers\":\(value)}".utf8)
        #expect(throws: Error.self) { try JSONDecoder().decode(UserSettings.self, from: data) }
    }
}
