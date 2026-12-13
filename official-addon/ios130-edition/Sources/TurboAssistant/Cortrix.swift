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
    private let state = SessionState()

    public init(address: String, token: String) throws {
        self.endpoint = try ServiceEndpoint(address: address, token: token, modelEndpoint: false)
        self.transport = Network()
    }

    init(endpoint: ServiceEndpoint, transport: Transport) {
        self.endpoint = endpoint
        self.transport = transport
    }

    public static func parseNamespaces(_ text: String) -> [String] {
        normalized(text.components(separatedBy: CharacterSet(charactersIn: ",，")))
    }

    static func normalized(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // One immutable endpoint and credential per client. A late 404 must never
    // evict a newer handshake started by a concurrent hint or chat.
    private struct Session {
        let id: String?
        let version: String
        let generation = UUID()
    }

    private actor SessionState {
        var current: Session?
        private var nextID = 1
        func allocate() -> Int { defer { nextID += 1 }; return nextID }
        func replace(_ previous: Session?, with next: Session?) {
            if current?.generation == previous?.generation { current = next }
        }
    }

    private struct Exchange {
        let client: Cortrix
        let deadline: KBDeadline
        var version = ""
        var session: String?

        mutating func rpc(_ method: String, _ params: Object, notify: Bool = false) async throws -> Object {
            try Task.checkCancellation()
            let id = notify ? 0 : await client.state.allocate()
            var body: Object = ["jsonrpc": "2.0", "method": method, "params": params]
            if !notify { body["id"] = id }
            var request = try client.endpoint.request(body, timeout: deadline.remaining())
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
            if !version.isEmpty { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
            let reply = try await deadline.post(request, via: client.transport, id: notify ? nil : id, notification: notify)
            try Task.checkCancellation()
            if let newSession = reply.session, !newSession.isEmpty {
                guard newSession.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AssistantError.invalidResponse }
                session = newSession
            }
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
            try await verify(tool)
        }

        mutating func verify(_ tool: String) async throws {
            let listing = try await rpc("tools/list", [:])
            guard let tools = listing["tools"] as? [Object] else { throw AssistantError.invalidResponse }
            guard tools.contains(where: { $0["name"] as? String == tool }) else { throw AssistantError.missingTool(tool) }
        }

        mutating func call(_ tool: String, _ arguments: Object) async throws -> Object {
            let result = try await rpc("tools/call", ["name": tool, "arguments": arguments])
            guard result["isError"] as? Bool != true else { throw AssistantError.invalidResponse }
            return result
        }
    }

    static func contents(_ result: Object) throws -> [Any] {
        if let structured = result["structuredContent"] { return [structured] }
        guard let contents = result["content"] as? [Object] else { throw AssistantError.invalidResponse }
        let data = try contents.filter { $0["type"] as? String == "text" }.map { item -> Any in
            guard let text = item["text"] as? String else { throw AssistantError.invalidResponse }
            return try JSONSerialization.jsonObject(with: Data(text.utf8))
        }
        guard !data.isEmpty else { throw AssistantError.invalidResponse }
        return data
    }

    private func retrieve(_ arguments: Object?, deadline: KBDeadline) async throws -> Object {
        let tool = "cortrix_query"
        let cached = await state.current
        if let cached {
            var exchange = Exchange(client: self, deadline: deadline, version: cached.version, session: cached.id)
            do {
                let response: Object
                if let arguments { response = try await exchange.call(tool, arguments) }
                else { try await exchange.verify(tool); response = [:] }
                if exchange.session != cached.id {
                    await state.replace(cached, with: Session(id: exchange.session, version: exchange.version))
                }
                return response
            } catch {
                _ = try deadline.remaining()
                let expired = cached.id != nil && (error as? AssistantError) == .http(404)
                let lost = (error as? URLError)?.code == .networkConnectionLost
                guard expired || lost else { throw error }
                await state.replace(cached, with: nil)
            }
        }
        var exchange = Exchange(client: self, deadline: deadline)
        try await exchange.discover(tool)
        let response: Object
        if let arguments { response = try await exchange.call(tool, arguments) }
        else { response = [:] }
        await state.replace(nil, with: Session(id: exchange.session, version: exchange.version))
        return response
    }

    public func probe() async throws {
        _ = try await retrieve(nil, deadline: KBDeadline(15))
    }

    public func namespaces() async throws -> [String] {
        var exchange = Exchange(client: self, deadline: KBDeadline(15))
        let tool = "cortrix_list_namespaces"
        try await exchange.discover(tool)
        var offset = 0, seen = Set<String>(), ordered = [String]()
        while true {
            let page = try Self.contents(await exchange.call(tool, ["limit": 100, "offset": offset]))
            guard let envelope = page.first as? Object else { throw AssistantError.invalidResponse }
            try Self.check(envelope)
            let object = envelope["data"] as? Object ?? envelope
            guard let rows = object["namespaces"] as? [Object] else { throw AssistantError.invalidResponse }
            let old = seen.count
            for row in rows {
                guard let rawName = (row["namespace"] ?? row["name"]) as? String, !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AssistantError.invalidResponse }
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                if seen.insert(name).inserted { ordered.append(name) }
            }
            offset += rows.count
            if let total = object["total"] as? Int, total >= 0 { if offset >= total { return ordered } }
            else if rows.count < 100 { return ordered }
            guard seen.count > old else { throw AssistantError.invalidResponse }
        }
    }

    static func check(_ object: Object) throws {
        if let category = (object["meta"] as? Object)?["category"] as? String, category != "success" {
            throw AssistantError.invalidResponse
        }
    }

    public func query(_ question: String, namespaces: [String] = [], timeout: TimeInterval = 30) async throws -> KnowledgeResult {
        let deadline = KBDeadline(timeout)
        _ = try deadline.remaining()
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            return KnowledgeResult(evidence: [], failedNamespaces: [], coverage: 1, truncated: false)
        }
        var args: Object = ["query": question, "top_k": 2, "compact": true, "rerank": false]
        let selection = Self.normalized(namespaces)
        if !selection.isEmpty { args["namespaces"] = selection }
        let result = try await retrieve(args, deadline: deadline)
        let parsed = try KnowledgeResult.parse(result)
        _ = try deadline.remaining()
        return parsed
    }
}
