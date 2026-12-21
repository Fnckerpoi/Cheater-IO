import Foundation
import Testing
@testable import TurboAssistant

private final class KBFixture: Transport {
    var methods = [String]()
    var requests = [URLRequest]()
    var models = [Object]()
    var scopes = [[String]]()
    var sessions = 0
    var failure: Error?
    var stale: Error?
    var slow = false
    var content: Object = ["structuredContent": ["results": [["doc_id": "doc", "evidence": [["text": "参考文字"]]]]]]
    var arguments: Object?
    var answer = "模型回答"
    var finish = "stop"
    var modelError: Error?

    func client(withModel: Bool = true, useTool: Bool = false) throws -> Assistant {
        let kb = try Cortrix(endpoint: ServiceEndpoint(address: "https://kb.test/mcp", token: "fixture-kb", modelEndpoint: false), transport: self)
        if !withModel { return Assistant(knowledge: kb) }
        if useTool { arguments = ["query": "查询文档"] }
        let model = try ServiceEndpoint(address: "https://model.test/v1", token: "fixture-model", modelEndpoint: true)
        return Assistant(endpoint: model, model: "test", knowledge: kb, transport: self)
    }

    func post(_ request: URLRequest, id: Int?, notification: Bool) async throws -> Reply {
        let data = try #require(request.httpBody)
        let body = try jsonObject(data)
        guard let method = body["method"] as? String else {
            models.append(body)
            if let modelError { throw modelError }
            var message: Object = ["content": answer]
            if body["tools"] != nil, let arguments {
                let function = ["name": "knowledge_query", "arguments": try kbJSON(arguments)]
                message = ["tool_calls": [["type": "function", "id": "fixture-id", "function": function]]]
            }
            return Reply(body: ["choices": [["message": message, "finish_reason": finish]]], session: nil)
        }
        methods.append(method)
        requests.append(request)
        if slow { try await Task.sleep(nanoseconds: 3_000_000_000) }
        var result = Object()
        switch method {
        case "initialize":
            sessions += 1
            #expect(request.value(forHTTPHeaderField: "Mcp-Session-Id") == nil)
            result = ["protocolVersion": "2024-11-05"]
        case "notifications/initialized":
            #expect(notification && id == nil && body["id"] == nil)
        case "tools/list": result = ["tools": [["name": "cortrix_query"], ["name": "cortrix_list_namespaces"]]]
        case "tools/call":
            if let stale { self.stale = nil; throw stale }
            if let failure { throw failure }
            let params = try #require(body["params"] as? Object)
            let args = try #require(params["arguments"] as? Object)
            scopes.append(args["namespaces"] as? [String] ?? [])
            result = content
        default: throw AssistantError.invalidResponse
        }
        return Reply(body: ["jsonrpc": "2.0", "id": id ?? 0, "result": result], session: method == "initialize" ? "s\(sessions)" : nil)
    }

    func payload() throws -> Object {
        let messages = try #require(models.last?["messages"] as? [Object])
        let raw = try #require(messages.last?["content"] as? String)
        #expect(raw.utf16.count <= 20_000)
        return try jsonObject(Data(raw.utf8))
    }
}

@Suite struct KBTests {
    @Test func explicitVoiceModelCanQueryCortrix() async throws {
        var gate = VoiceCommands()
        let phrase = "问模型，项目排期如何"
        for other in ["项目排期如何", "问模型", "问模型，  ", "问模型是什么", "不要问模型，排期"] {
            #expect(gate.accept(other, session: "s", aliases: []) == nil)
        }
        #expect(gate.accept(phrase, session: "", aliases: []) == nil)
        let request = gate.accept(phrase, session: "s", aliases: [])
        #expect(gate.accept(phrase, session: "s", aliases: []) == nil)
        #expect(gate.accept("问模型，DSH，检查项目", session: "s", aliases: []) == .model("DSH，检查项目"))
        guard case .model(let question) = request else { Issue.record("未路由到模型"); return }
        #expect(question == "项目排期如何")
        let fixture = KBFixture()
        let assistant = try fixture.client(useTool: true)
        let answer = try await assistant.chat(question: question, namespaces: ["项目"])
        #expect(answer == "模型回答")
        #expect(fixture.models.count == 2)
        #expect(fixture.scopes == [["项目"]])
        #expect(fixture.methods.filter { $0 == "tools/call" }.count == 1)
    }

    @Test func sessionReuseAndRecovery() async throws {
        let fixture = KBFixture()
        let client = try fixture.client()
        let kb = try #require(client.knowledge)
        try await kb.probe()
        try await kb.probe()
        _ = try await kb.query("内容")
        #expect(fixture.methods == ["initialize", "notifications/initialized", "tools/list", "tools/list", "tools/call"])
        #expect(fixture.requests.last?.value(forHTTPHeaderField: "Mcp-Session-Id") == "s1")
        #expect(fixture.requests.last?.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2024-11-05")
        for error: Error in [AssistantError.http(404), URLError(.networkConnectionLost)] {
            fixture.stale = error
            _ = try await kb.query("再次")
            #expect(Array(fixture.methods.suffix(5)) == ["tools/call", "initialize", "notifications/initialized", "tools/list", "tools/call"])
        }
        #expect(fixture.sessions == 3)
        fixture.failure = AssistantError.http(403)
        await #expect(throws: AssistantError.http(403)) { try await kb.query("再试") }
        #expect(fixture.sessions == 3)
        let other = try fixture.client()
        try await other.knowledge?.probe()
        #expect(fixture.sessions == 4)
    }

    @Test func deadlineAndCancellation() async throws {
        let fixture = KBFixture()
        let client = try fixture.client()
        let kb = try #require(client.knowledge)
        await #expect(throws: AssistantError.timeout) { try await kb.query("超时", timeout: 0) }
        #expect(fixture.requests.isEmpty)
        fixture.slow = true
        let start = Date()
        await #expect(throws: AssistantError.timeout) { try await kb.query("超时", timeout: 0.02) }
        #expect(Date().timeIntervalSince(start) < 2)
        let task = Task { try await client.proactiveHint(text: "问题") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(fixture.models.isEmpty)
    }

    @Test func parsesEvidenceAndBoundsToolJSON() async throws {
        let fixture = KBFixture()
        let client = try fixture.client(useTool: true)
        let text = String(repeating: "🙂", count: 10_001)
        let row: Object = ["doc_id": "d1", "source_path": "notes", "metadata": #"{"updated_at":"yesterday"}"#,
                           "score": 0.9, "evidence": [["text": text, "kind": "quote"]]]
        let status: Object = ["coverage_ratio": 0.5, "namespaces_failed": [["namespace": "B", "error_code": "E2"]]]
        fixture.content = ["structured_data": status, "content": [["type": "text", "text": try kbJSON(["data": ["results": [row]]])]]]
        let reply = try await client.chat(question: "查资料", namespaces: ["A"])
        #expect(reply == "模型回答")
        let payload = try fixture.payload()
        #expect(payload["truncated"] as? Bool == true)
        #expect(payload["status"] as? String == "HIT")
        #expect(payload["coverage_ratio"] as? Double == 0.5)
        #expect(payload["namespaces_failed"] as? [String] == ["B:E2"])
        let items = try #require(payload["evidences"] as? [Object])
        #expect(items.first?["source_time"] as? String == "yesterday")
        #expect(items.first?["source"] as? String == "notes")
        #expect(items.first?["score"] as? Double == 0.9)
        let excerpt = try #require(items.first?["text"] as? String)
        #expect(excerpt.hasPrefix("🙂") && !excerpt.contains("�"))
    }

    @Test func toolScopeAndInputValidation() async throws {
        let fixture = KBFixture()
        let client = try fixture.client(useTool: true)
        #expect(Cortrix.parseNamespaces(" A ， B, ,A") == ["A", "B"])
        fixture.arguments = ["query": "  搜索文档 ", "namespaces": [" B ", "B"]]
        _ = try await client.chat(question: "文档", namespaces: ["A", "B"])
        #expect(fixture.scopes == [["B"]])
        let invalid: [Object] = [["query": "文档", "namespaces": ["C"]], ["query": "foo\nbar"],
                                 ["query": "fixture-model"], ["query": "fixture-kb"], ["query": "文档", "extra": 1]]
        for args in invalid {
            fixture.arguments = args
            await #expect(throws: AssistantError.invalidResponse) {
                try await client.chat(question: "查资料", namespaces: ["A", "B"])
            }
        }
        #expect(fixture.scopes.count == 1)
    }

    @Test func chatStatusAndHistory() async throws {
        let fixture = KBFixture()
        let client = try fixture.client(useTool: true)
        let cases: [(Error?, String)] = [(nil, "EMPTY"), (AssistantError.timeout, "TIMEOUT"),
            (AssistantError.http(401), "AUTH_FAILED"), (AssistantError.http(503), "OFFLINE"), (AssistantError.invalidResponse, "ERROR")]
        fixture.content = ["structuredContent": ["results": []]]
        for (error, expected) in cases {
            fixture.failure = error
            _ = try await client.chat(question: "项目内容")
            let payload = try fixture.payload()
            #expect(payload["status"] as? String == expected)
            #expect(payload["count"] as? Int == 0)
        }
        fixture.arguments = nil
        _ = try await client.chat(question: "接着说")
        let messages = try #require(fixture.models.last?["messages"] as? [Object])
        #expect(messages.count == 12)
        #expect(!messages.contains { $0["role"] as? String == "tool" })
        #expect(fixture.scopes.count == 1)
    }

    @Test func hintEnvelopeCacheAndClipping() async throws {
        let fixture = KBFixture()
        let client = try fixture.client()
        for value in [" ", "{oops", #"{"question":3}"#, #"{"answer":"test"}"#] {
            let result = try await client.proactiveHint(text: value)
            #expect(result == value)
        }
        #expect(fixture.requests.isEmpty)
        fixture.answer = "\n答\t案" + String(repeating: "🙂", count: 100)
        let input = try kbJSON(["question": "测试", "answer": "原答", "other": [1, 2]])
        let output = try await client.proactiveHint(text: input)
        let object = try jsonObject(Data(output.utf8))
        let answer = try #require(object["answer"] as? String)
        #expect(answer.hasPrefix("答案") && answer.utf16.count <= 120 && !answer.contains("�"))
        #expect(object["other"] as? [Int] == [1, 2])
        let payload = try fixture.payload()
        #expect(payload["cloud_candidate"] as? String == "原答")
        #expect(fixture.models.first?["max_tokens"] as? Int == 2048)
        #expect(fixture.requests.allSatisfy { $0.timeoutInterval <= 15 })
        let cached = try await client.proactiveHint(text: " 测试 ")
        #expect(cached == answer)
        #expect(fixture.models.count == 1 && fixture.scopes.count == 1)
        _ = try await client.proactiveHint(text: "测试", namespaces: ["新库"])
        #expect(fixture.models.count == 2)
    }

    @Test func hintFallbacks() async throws {
        let fixture = KBFixture()
        let kbOnly = try fixture.client(withModel: false)
        let excerpt = try await kbOnly.proactiveHint(text: "资料")
        #expect(excerpt == "【知识库摘录】参考文字")
        #expect(fixture.models.isEmpty)
        let client = try fixture.client()
        fixture.finish = "length"
        let fallback = try await client.proactiveHint(text: "资料")
        #expect(fallback == excerpt)
        fixture.finish = "stop"
        fixture.content["structured_data"] = ["coverage_ratio": 0.5, "namespaces_failed": ["B"]]
        for _ in 0..<2 {
            let partial = try await client.proactiveHint(text: "资料")
            #expect(partial == "模型回答 部分知识库检索失败（B）")
        }
        #expect(fixture.models.count == 3)
        fixture.content = ["structuredContent": ["results": []]]
        let empty = try await client.proactiveHint(text: "资料")
        #expect(empty == "未找到相关内容")
        fixture.content["structured_data"] = ["coverage_ratio": 0, "namespaces_failed": ["B"]]
        let failed = try await client.proactiveHint(text: "资料")
        #expect(failed == "知识库检索失败（B）")
        fixture.failure = AssistantError.timeout
        let input = #"{ "question": "资料", "answer": "原回答" }"#
        let original = try await client.proactiveHint(text: input)
        #expect(original == input)
    }
}
