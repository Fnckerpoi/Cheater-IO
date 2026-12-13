import Foundation

extension KnowledgeResult {
    static func failedPayload(_ error: Error) -> Object {
        let status: String, message: String
        switch error {
        case AssistantError.timeout: (status, message) = ("TIMEOUT", "知识库检索超时")
        case AssistantError.http(401), AssistantError.http(403): (status, message) = ("AUTH_FAILED", "知识库认证失败")
        case AssistantError.http, is URLError: (status, message) = ("OFFLINE", "知识库服务无法连接")
        default: (status, message) = ("ERROR", "知识库协议或工具调用失败")
        }
        return ["status": status, "message": message, "count": 0, "coverage_ratio": 0.0,
                "namespaces_failed": [], "truncated": false, "evidences": []]
    }

    // Count escaped JSON, not just raw evidence. Reserve room for elapsed_ms
    // and preserve complete records whenever possible.
    func toolPayload() throws -> Object {
        var payload: Object = ["status": evidence.isEmpty ? (allFailed ? "ERROR" : "EMPTY") : "HIT",
                               "coverage_ratio": coverage, "namespaces_failed": failedNamespaces,
                               "truncated": truncated, "evidences": [], "count": 0]
        if evidence.isEmpty { payload["message"] = allFailed ? "知识库检索失败" : "未找到相关知识库内容" }
        var remaining = 19_936 - (try kbJSON(payload)).utf16.count
        if remaining < 0 {
            payload["namespaces_failed"] = []
            payload["truncated"] = true
            remaining = 19_936 - (try kbJSON(payload)).utf16.count
        }
        var rows = [Object]()
        for item in evidence {
            var row: Object = item
            row["source"] = ["source_path", "doc_id", "namespace"].compactMap { item[$0] }.first { !$0.isEmpty } ?? "unknown"
            row["source_time"] = item["source_times"] ?? "unknown"
            let score = Double(item["score"] ?? "") ?? 0
            row["score"] = score.isFinite ? score : 0
            let size = (try kbJSON(row)).utf16.count + 1
            if size > remaining {
                payload["truncated"] = true
                if !rows.isEmpty { break }
                row.removeValue(forKey: "metadata")
                var budget = 16_000
                let text = item["text"] ?? ""
                while (try kbJSON(row)).utf16.count > remaining && budget >= 500 {
                    row["text"] = text.kbClipped(budget) + "…[截断]"
                    budget /= 2
                }
                if (try kbJSON(row)).utf16.count > remaining {
                    payload["message"] = "结果过长，无法保留证据正文"
                    payload["status"] = "ERROR"
                    break
                }
                rows.append(row)
                break
            }
            rows.append(row)
            remaining -= size
        }
        payload["count"] = rows.count
        payload["evidences"] = rows
        return payload
    }
}
