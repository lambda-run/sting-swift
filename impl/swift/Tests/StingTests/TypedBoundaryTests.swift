import Foundation
import Testing
import StingProtocol
import StingProviders

struct TypedBoundaryTests {
    @Test func existingWireStringsStillDecodeAndEncode() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let message = try decoder.decode(
            NodeContent.self,
            from: Data(#"{"message":{"role":"assistant","body":"Saved reply"}}"#.utf8))
        #expect(message == .message(role: .assistant, body: "Saved reply"))
        let machine = try decoder.decode(
            NodeContent.self, from: Data(#"{"machine":{"host":"localhost"}}"#.utf8))
        #expect(machine.isLocalMachine)
        #expect(
            try decoder.decode(CommandID.self, from: Data(#""notice.approve""#.utf8))
                == .noticeApprove)
        #expect(
            try decoder.decode(ProviderFormat.self, from: Data(#""responses""#.utf8)) == .responses)
        #expect(
            try decoder.decode(WireErrorCode.self, from: Data(#""fileAccessDenied""#.utf8))
                == .fileAccessDenied)
        let encoded = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(message))
                as? [String: [String: String]])
        #expect(encoded["message"]?["role"] == "assistant")
        #expect(
            String(decoding: try encoder.encode(CommandID.noticeApprove), as: UTF8.self)
                == #""notice.approve""#)
        #expect(
            String(decoding: try encoder.encode(MachineAddress.local), as: UTF8.self)
                == #""localhost""#)
    }

    @Test func customCommandsAndOpaqueProviderFieldsStayExtensible() throws {
        let id = CommandID(rawValue: "plugin.refresh")
        let registry = try CommandRegistry(definitions: [CommandDefinition(id, "Refresh plugin")])
        let shortcut = try #require(registry.binding(for: id))
        #expect(registry.resolve(shortcut, scope: .normal) == id)
        let json = Data(
            #"{"role":"assistant","content":"","toolCalls":[],"toolResults":[],"providerFormat":"responses","providerItems":[{"type":"future_item","provider_extension":{"key":"value"}}]}"#
                .utf8)
        let saved = try JSONDecoder().decode(ModelTurn.self, from: json)
        let restored = try JSONDecoder().decode(ModelTurn.self, from: JSONEncoder().encode(saved))
        #expect(restored == saved)
        let request = try ModelRequestBody.encode(
            ModelRequest(messages: [restored]), model: "custom-model", style: .responses)
        let payload = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
        let items = try #require(payload["input"] as? [[String: Any]])
        #expect(items.first?["type"] as? String == "future_item")
        #expect((items.first?["provider_extension"] as? [String: String])?["key"] == "value")
    }
}
