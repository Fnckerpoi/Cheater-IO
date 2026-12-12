import Foundation

public struct KnowledgeResult {
    public let evidence: [[String: String]]
    public let failedNamespaces: [String]
    public let coverage: Double
    public let truncated: Bool
}

public struct Cortrix {
    let endpoint: ServiceEndpoint
    let transport: Transport

    public init(address: String, token: String) throws {
        self.endpoint = try ServiceEndpoint(address: address, token: token, modelEndpoint: false)
        self.transport = Network()
    }

    init(endpoint: ServiceEndpoint, transport: Transport) {
        self.endpoint = endpoint
        self.transport = transport
    }

    private struct Exchange {
        let client: Cortrix
        let deadline: TimeInterval
        var version = ""
        var session: String?
        var nextID = 1

        mutating func rpc(_ method: String, _ params: Object, notify: Bool = false) async throws -> Object {
            try Task.checkCancellation()
            let id = nextID
            var body: Object = ["jsonrpc": "2.0", "method": method, "params": params]
            if !notify { body["id"] = id; nextID += 1 }
            var request = try client.endpoint.request(body, timeout: deadline - ProcessInfo.processInfo.systemUptime)
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
            if !version.isEmpty { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
            let reply = try await client.transport.post(request, id: notify ? nil : id, notification: notify)
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw AssistantError.timeout }
            if let newSession = reply.session { session = newSession }
            if notify { return [:] }
            guard reply.body["jsonrpc"] as? String == "2.0", matches(reply.body["id"], id),
                  reply.body["error"] == nil, let result = reply.body["result"] as? Object else {
                throw AssistantError.invalidResponse
            }
            return result
        }

        mutating func discover(_ tool: String) async throws {
            let hello = try await rpc("initialize", ["protocolVersion": "2025-03-26", "capabilities": Object(),
                                                     "clientInfo": ["name": "turboio-ios", "version": "1.0"]])
            guard let negotiated = hello["protocolVersion"] as? String,
                  ["2025-03-26", "2024-11-05"].contains(negotiated) else { throw AssistantError.invalidResponse }
            version = negotiated
            _ = try await rpc("notifications/initialized", [:], notify: true)
            let listing = try await rpc("tools/list", [:])
            guard let tools = listing["tools"] as? [Object] else { throw AssistantError.invalidResponse }
            guard tools.contains(where: { $0["name"] as? String == tool }) else { throw AssistantError.missingTool(tool) }
        }

        mutating func call(_ tool: String, _ arguments: Object) async throws -> [Any] {
            let result = try await rpc("tools/call", ["name": tool, "arguments": arguments])
            guard result["isError"] as? Bool != true else { throw AssistantError.invalidResponse }
            if let structured = result["structuredContent"] { return [structured] }
            guard let contents = result["content"] as? [Object] else { throw AssistantError.invalidResponse }
            let data = try contents.filter { $0["type"] as? String == "text" }.map { item -> Any in
                guard let text = item["text"] as? String else { throw AssistantError.invalidResponse }
                return try JSONSerialization.jsonObject(with: Data(text.utf8))
            }
            guard !data.isEmpty else { throw AssistantError.invalidResponse }
            return data
        }
    }

    public func probe() async throws {
        var exchange = Exchange(client: self, deadline: ProcessInfo.processInfo.systemUptime + 15)
        try await exchange.discover("cortrix_query")
    }

    public func namespaces() async throws -> [String] {
        var exchange = Exchange(client: self, deadline: ProcessInfo.processInfo.systemUptime + 15)
        let tool = "cortrix_list_namespaces"
        try await exchange.discover(tool)
        var offset = 0, seen = Set<String>(), ordered = [String]()
        while true {
            let page = try await exchange.call(tool, ["limit": 100, "offset": offset])
            guard let envelope = page.first as? Object else { throw AssistantError.invalidResponse }
            try Self.check(envelope)
            let object = envelope["data"] as? Object ?? envelope
            guard let rows = object["namespaces"] as? [Object] else { throw AssistantError.invalidResponse }
            let old = seen.count
            for row in rows {
                guard let name = (row["namespace"] ?? row["name"]) as? String, !name.isEmpty else { throw AssistantError.invalidResponse }
                if seen.insert(name).inserted { ordered.append(name) }
            }
            offset += rows.count
            if let total = object["total"] as? Int, total >= 0 { if offset >= total { return ordered } }
            else if rows.count < 100 { return ordered }
            guard seen.count > old else { throw AssistantError.invalidResponse }
        }
    }

    private static func check(_ object: Object) throws {
        if let category = (object["meta"] as? Object)?["category"] as? String, category != "success" {
            throw AssistantError.invalidResponse
        }
    }

    public func query(_ question: String, namespaces: [String] = [], timeout: TimeInterval = 30) async throws -> KnowledgeResult {
        var exchange = Exchange(client: self, deadline: ProcessInfo.processInfo.systemUptime + timeout)
        let tool = "cortrix_query"
        try await exchange.discover(tool)
        var args: Object = ["query": question, "top_k": 2, "compact": true, "rerank": false]
        if !namespaces.isEmpty { args["namespaces"] = namespaces }
        let envelopes = try await exchange.call(tool, args)
        var evidence = [[String: String]](), failed = [String](), coverage = 1.0, remaining = 20000, truncated = false
        for var value in envelopes {
            while let object = value as? Object {
                try Self.check(object)
                let meta = object["meta"] as? Object
                if let status = (object["structured_data"] ?? meta?["structured_data"]) as? Object {
                    coverage = status["coverage_ratio"] as? Double ?? coverage
                    for entry in status["namespaces_failed"] as? [Any] ?? [] {
                        if let name = entry as? String ?? (entry as? Object)?["namespace"] as? String, !failed.contains(name) { failed.append(name) }
                    }
                }
                if let nested = object["data"] ?? object["results"] { value = nested }
                else if object["evidence"] != nil { value = [object] }
                else { throw AssistantError.invalidResponse }
            }
            guard let rows = value as? [Object] else { throw AssistantError.invalidResponse }
            for row in rows {
                guard let items = row["evidence"] as? [Object] else { throw AssistantError.invalidResponse }
                for item in items {
                    guard let text = item["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    if text.count > remaining { truncated = true }
                    guard remaining > 0 else { continue }
                    let clipped = String(text.prefix(remaining))
                    var record = ["text": clipped]
                    for key in ["doc_id", "namespace", "source_path"] { record[key] = row[key] as? String }
                    evidence.append(record)
                    remaining -= clipped.count
                }
            }
        }
        return KnowledgeResult(evidence: evidence, failedNamespaces: failed, coverage: coverage, truncated: truncated)
    }
}
