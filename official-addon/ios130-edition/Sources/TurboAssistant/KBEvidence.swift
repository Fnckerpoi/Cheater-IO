import Foundation

extension String {
    var kbTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    // Android measures these budgets in UTF-16. Never split a surrogate pair.
    func kbClipped(_ limit: Int) -> String {
        let units = utf16.prefix(max(0, limit))
        if let last = units.last, (0xD800...0xDBFF).contains(last) {
            return String(decoding: units.dropLast(), as: UTF16.self)
        }
        return String(decoding: units, as: UTF16.self)
    }
}

func kbJSON(_ object: Object) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]), as: UTF8.self)
}

extension KnowledgeResult {
    var allFailed: Bool { evidence.isEmpty && coverage == 0 && !failedNamespaces.isEmpty }

    static func parse(_ result: Object) throws -> KnowledgeResult {
        var parser = Parser()
        try parser.status(result)
        for var value in try Cortrix.contents(result) {
            while let object = value as? Object {
                try parser.status(object)
                if let nested = object["data"] ?? object["results"] { value = nested }
                else if object["evidence"] != nil { value = [object] }
                else { throw AssistantError.invalidResponse }
            }
            guard let rows = value as? [Object] else { throw AssistantError.invalidResponse }
            for row in rows where !parser.truncated { try parser.append(row) }
        }
        return KnowledgeResult(evidence: parser.records, failedNamespaces: parser.failed,
                               coverage: parser.coverage, truncated: parser.truncated)
    }

    private struct Parser {
        var records = [[String: String]]()
        var coverage = 1.0
        var failed = [String]()
        var seen = Set<String>()
        var remaining = 20_000
        var truncated = false

        mutating func status(_ object: Object) throws {
            try Cortrix.check(object)
            let meta = object["meta"] as? Object
            guard let status = (object["structured_data"] ?? meta?["structured_data"]) as? Object else { return }
            if let ratio = Self.string(status["coverage_ratio"]).flatMap(Double.init), (0...1).contains(ratio) {
                coverage = ratio
            }
            for item in status["namespaces_failed"] as? [Any] ?? [] {
                let failure = item as? Object
                let fields = [item as? String ?? failure?["namespace"] as? String, failure?["error_code"] as? String]
                let name = fields.compactMap { $0?.kbTrimmed }.filter { !$0.isEmpty }.joined(separator: ":")
                if !name.isEmpty && seen.insert(name).inserted { failed.append(name) }
            }
        }

        static func string(_ value: Any?) -> String? {
            if let string = value as? String { return string }
            if let number = value as? NSNumber { return number.stringValue }
            guard let value, JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }

        static func sourceTime(_ object: Object) -> String? {
            for key in ["updated", "updated_at", "created", "created_at", "timestamp", "date", "time",
                        "datetime", "source_time", "source_times", "modified"] {
                if let value = string(object[key])?.kbTrimmed, !value.isEmpty, value.lowercased() != "null" { return value }
            }
            return nil
        }

        mutating func append(_ row: Object) throws {
            guard let items = row["evidence"] as? [Object] else { throw AssistantError.invalidResponse }
            var source = [String: String]()
            for key in ["doc_id", "namespace", "source_path", "metadata", "score"] { source[key] = Self.string(row[key]) }
            let metadata = row["metadata"] as? Object ?? (row["metadata"] as? String).flatMap { try? jsonObject(Data($0.utf8)) }
            source["source_times"] = Self.sourceTime(row) ?? metadata.flatMap(Self.sourceTime)
            for item in items {
                guard let text = item["text"] as? String, !text.kbTrimmed.isEmpty else { continue }
                if text.utf16.count > remaining {
                    truncated = true
                    if !records.isEmpty { return }
                }
                var record = source
                record["kind"] = item["kind"] as? String
                record["text"] = truncated ? text.kbClipped(remaining) : text
                records.append(record)
                if truncated { return }
                remaining -= text.utf16.count
            }
        }
    }
}
