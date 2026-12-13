import Foundation
import Testing
@testable import TurboAssistant

private final class Fixture: Transport {
    var calls: [String] = []
    var bodies: [Object] = []
    func post(_ request: URLRequest, id: Int?, notification: Bool) async throws -> Reply {
        let body = try jsonObject(#require(request.httpBody))
        let method = try #require(body["method"] as? String)
        calls.append(method); bodies.append(body)
        if method != "initialize" {
            #expect(request.value(forHTTPHeaderField: "Mcp-Session-Id") == "fixture")
            #expect(request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-03-26")
        }
        var result: Object = [:]
        switch method {
        case "initialize": result = ["protocolVersion": "2025-03-26"]
        case "notifications/initialized": #expect(body["id"] == nil); #expect(notification)
        case "tools/list": result = ["tools": [["name": "cortrix_query"]]]
        case "tools/call": result = ["structuredContent": ["data": ["results": [["doc_id": "abc", "evidence": [["text": "温度说明"]]]]]]]
        default: Issue.record("Unexpected method \(method)")
        }
        return Reply(body: ["jsonrpc": "2.0", "id": id ?? -1, "result": result], session: "fixture")
    }
}

private final class ModelFixture: Transport {
    var requests = [Object]()
    var fail = false

    func post(_ request: URLRequest, id: Int?, notification: Bool) async throws -> Reply {
        let body = try jsonObject(#require(request.httpBody))
        requests.append(body)
        if fail { throw AssistantError.timeout }
        var message: Object = ["content": "模型回复"]
        if body["tools"] != nil {
            let function = ["name": "knowledge_query", "arguments": #"{"query":"检查文档"}"#]
            message = ["tool_calls": [["type": "function", "id": "round-1", "function": function]]]
        }
        return Reply(body: ["choices": [["finish_reason": "stop", "message": message]]], session: nil)
    }
}

@Suite struct ParityTests {
    @Test func testCortrixHandshakeAndScopedQuery() async throws {
        let transport = Fixture()
        let kb = Cortrix(endpoint: try ServiceEndpoint(address: "https://example.test/mcp", token: "", modelEndpoint: false), transport: transport)
        let result = try await kb.query("温度如何计算", namespaces: ["设备"])
        #expect(transport.calls == ["initialize", "notifications/initialized", "tools/list", "tools/call"])
        let params = try #require(transport.bodies.last?["params"] as? Object)
        #expect(params["name"] as? String == "cortrix_query")
        let args = try #require(params["arguments"] as? Object)
        #expect(args["namespaces"] as? [String] == ["设备"])
        #expect(args["top_k"] as? Int == 2)
        #expect(result.evidence == [["doc_id": "abc", "text": "温度说明"]])
    }

    @Test func testModelCallsKnowledgeAndReceivesSameTurnEvidence() async throws {
        let network = ModelFixture()
        let ep = try ServiceEndpoint(address: "https://model.test/v1", token: "synthetic", modelEndpoint: true)
        let kb = Cortrix(endpoint: try ServiceEndpoint(address: "https://kb.test/mcp", token: "", modelEndpoint: false), transport: Fixture())
        let assistant = Assistant(endpoint: ep, model: "local", knowledge: kb, transport: network)
        let answer = try await assistant.chat(question: "查项目资料")
        #expect(answer == "模型回复")
        #expect(network.requests.count == 2)
        let messages = try #require(network.requests.last?["messages"] as? [Object])
        #expect(messages.last?["tool_call_id"] as? String == "round-1")
        let content = try #require(messages.last?["content"] as? String)
        #expect(content.contains("温度说明"))
        #expect(content.contains("abc"))
        network.fail = true
        let fallback = try await assistant.proactiveHint(question: "温度", original: "原答")
        #expect(fallback == "【知识库摘录】温度说明")
        let plain = Assistant(endpoint: ep, model: "local", knowledge: nil, transport: network)
        let original = try await plain.proactiveHint(question: "温度", original: "原答")
        #expect(original == "原答")
    }

    @Test func testEndpointNormalization() throws {
        for value in ["http://127.0.0.1:1234/v1", "http://127.0.0.1:1234/v1/", "http://127.0.0.1:1234/v1/chat/completions"] {
            #expect(try ServiceEndpoint(address: value, token: "", modelEndpoint: true).url.absoluteString == "http://127.0.0.1:1234/v1/chat/completions")
        }
        #expect(throws: (any Error).self) { try ServiceEndpoint(address: "http://example.test/mcp", token: "", modelEndpoint: false) }
        #expect(throws: (any Error).self) { try ServiceEndpoint(address: "https://example.test/?x=1", token: "", modelEndpoint: true) }
        #expect(!matches(true, 1))
    }

    @Test func testSensorVectorAndTamperedData() throws {
        let config = try SensorKey(key: Data(0..<16), prefix: Data(16..<24))
        let packet = Data([255,255,1,1,2,3,4,0xd5,0xa1,0x8d,0xf8,0x34,5,0xb5,0x91,0x5a,0xf4,0xd0,0xa3,0x40,0x6b,0xfe,0x43,0x24])
        let result = try config.decode(packet)
        #expect(result.counter == 0x01020304)
        #expect(result.centiCelsius == 2345)
        #expect(result.pascals == 101325)
        for i in packet.indices { var corrupt = packet; corrupt[i] ^= 1; #expect(throws: (any Error).self) { try config.decode(corrupt) } }
        #expect(throws: (any Error).self) { try config.decode(packet.dropLast()) }
    }

    @Test func testProximityHysteresisAndStaleGap() {
        var gate = Proximity()
        #expect((!gate.accept(rssi: -70, at: 0)) == true); #expect((!gate.accept(rssi: -70, at: 1)) == true)
        #expect((gate.accept(rssi: -70, at: 2)) == true); #expect((gate.accept(rssi: -76, at: 3)) == true)
        #expect((!gate.accept(rssi: -77, at: 4)) == true); #expect((!gate.accept(rssi: -60, at: 5)) == true)
        #expect((!gate.accept(rssi: -60, at: 16)) == true); #expect((!gate.accept(rssi: -60, at: 17)) == true)
        #expect((gate.accept(rssi: -60, at: 18)) == true)
    }
}
