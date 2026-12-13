import Foundation

struct AABinding: Codable, Equatable, Identifiable {
    var selection: AASelection
    var computer: String
    var message = ""
    var pending = false
    var id: String { selection.runtime }
    var label: String { selection.alias.isEmpty ? computer : selection.alias }
    var initial: AAStatus {
        if pending { return .pending }
        if selection.session.isEmpty { return .ready }
        return message.isEmpty ? .selected : .unknown
    }
}

struct AAAccount: Codable, Equatable {
    var user = "", token = ""
    var bindings = [AABinding]()
    var active = ""
    var showCard = false, showSummary = false, voice = true
    var current: AABinding? { bindings.first { $0.id == active } }
    var locked: Bool { bindings.contains { $0.pending } }

    mutating func bind(_ target: AASelection, computer: String) throws {
        let alias = AAVoice.key(target.alias)
        guard !locked, alias.unicodeScalars.count <= 32,
              !["aa", "aa工作台", "dsh"].contains(alias),
              target.alias.rangeOfCharacter(from: AAVoice.separators.union(.controlCharacters)) == nil,
              alias.isEmpty || !bindings.contains(where: { $0.id != target.runtime && AAVoice.key($0.selection.alias) == alias })
        else { throw AAError.alias }
        let old = bindings.first { $0.id == target.runtime }
        var retained = bindings.filter { $0.id != target.runtime && !$0.selection.alias.isEmpty }
        guard retained.count < 8 else { throw AAError.alias }
        let message = old?.selection.matches(target) == true ? old?.message ?? "" : ""
        retained.append(AABinding(selection: target, computer: computer, message: message))
        bindings = retained
        active = target.runtime
    }
}

enum AAVoice: Equatable {
    case send(String, String?), status(String?), end(String?)
    static let separators = CharacterSet(charactersIn: "，,：:。！？!?、")
    static func key(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func parse(_ text: String, aliases: [String]) -> AAVoice? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "。！？!?")))
        let normalized = key(raw)
        for label in ["dsh", "aa", "aa工作台"] + aliases {
            let name = key(label)
            let alias = ["dsh", "aa", "aa工作台"].contains(name) ? nil : label
            let command = normalized.replacingOccurrences(of: " " + name, with: name)
                .replacingOccurrences(of: name + " ", with: name)
            if ["查询\(name)状态", "查询\(name)结果", "\(name)状态", "\(name)进度", "\(name)结果", "\(name)任务进度"].contains(command) {
                return .status(alias)
            }
            if ["结束\(name)会话", "清空\(name)会话", "\(name)新建会话"].contains(command) { return .end(alias) }
        }
        // A bare mention such as “DSH 的原理是什么” must not send a task.
        let delimiter = CharacterSet(charactersIn: "，,：:、")
        let commands = ["让 DSH", "让DSH", "发给 DSH", "发给DSH", "派发给 DSH", "派发给DSH", "继续 DSH", "继续DSH", "DSH", "AA工作台", "AA"]
        let verbs = ["请检查", "检查", "执行", "帮我", "查看", "运行", "继续", "总结", "分析", "修复", "测试", "更新", "创建", "处理", "看下"]
        for prefix in commands {
            guard let match = raw.range(of: prefix, options: [.anchored, .caseInsensitive, .widthInsensitive]) else { continue }
            let task = String(raw[match.upperBound...]).trimmingCharacters(in: .whitespaces)
            if verbs.contains(where: task.hasPrefix) { return .send(task, nil) }
        }
        guard let separator = raw.rangeOfCharacter(from: delimiter) else { return nil }
        let head = key(String(raw[..<separator.lowerBound]))
        let task = String(raw[separator.upperBound...]).trimmingCharacters(in: separators.union(.whitespaces))
        let excluded = ["不要", "别", "是什么", "是什么意思", "怎么", "如何", "为什么", "能否", "取消派发"]
        guard !task.isEmpty, !excluded.contains(where: task.hasPrefix) else { return nil }
        if ["dsh", "aa", "aa工作台", "让dsh", "派发给dsh", "发给dsh", "继续dsh"].contains(head.replacingOccurrences(of: " ", with: "")) {
            if ["状态", "进度", "查询状态", "查询结果", "结果"].contains(task) { return .status(nil) }
            if ["结束会话", "新建会话", "清空会话"].contains(task) { return .end(nil) }
            return .send(task, nil)
        }
        for verb in ["继续", "发给", "派发给", "让"] where head.hasPrefix(verb) && !aliases.isEmpty {
            let name = key(String(head.dropFirst(verb.count)))
            guard !name.isEmpty, !task.isEmpty, aliases.contains(where: { key($0) == name }) else { return nil }
            return .send(task, name)
        }
        return nil
    }
}

enum AAStatus: String {
    case unconfigured = "未配置", ready = "待命", selected = "已选会话", submitted = "已提交"
    case running = "执行中", approval = "等待审批", completed = "已完成", failed = "执行失败"
    case idle = "空闲 · 无回复", pending = "提交待核对", unknown = "状态待查询"

    var detail: String {
        switch self {
        case .ready, .selected: return "等待派发任务"
        case .approval: return "请在电脑上处理审批"
        case .unconfigured: return "请在手机绑定电脑"
        case .pending: return "请在 AA 核对，禁止重复派发"
        default: return "请在手机查看详情"
        }
    }

    func card(target: String, summary: String?) -> String {
        func line(_ value: String, limit: Int) -> String {
            let clean = value.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
                .filter { !$0.isEmpty }.joined(separator: " ")
            return clean.count <= limit ? clean : String(clean.prefix(limit - 1)) + "…"
        }
        let excerpt = line(summary ?? "", limit: 14)
        return ["AA 工作台 · " + line(target, limit: 13), rawValue, self == .completed && !excerpt.isEmpty ? excerpt : detail]
            .joined(separator: "\n")
    }
}

struct AATimeline {
    var status: AAStatus
    var answer = ""
    var history = [String]()
    var matched = false

    private static func content(_ item: Object) -> String {
        let parts = item["content"] as? [Any] ?? [item["content"] as Any]
        let text = parts.map { part in
            part as? String ?? (part as? Object)?.aaText("text", "content") ?? ""
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return String((text.isEmpty ? item.aaText("text", "answer") : text).prefix(2000))
    }

    static func evaluate(_ binding: AABinding, state response: Object, timeline: Object) throws -> AATimeline {
        let target = binding.selection
        guard let state = response["state"] as? Object, state.aaText("sessionId") == target.session,
              timeline.aaText("sessionId") == target.session, !target.session.isEmpty else { throw AAError.invalidTarget }
        for (key, expected) in ["connectorId": target.connector, "projectId": target.project, "runtimeId": target.runtime, "runtime": "dsh"] {
            if state[key] != nil && state.aaText(key) != expected { throw AAError.invalidTarget }
        }
        if binding.message.isEmpty && state.aaText("runtimeId") != target.runtime { throw AAError.invalidTarget }
        guard let rows = ["items", "timeline", "events", "messages", "data"].compactMap({ timeline[$0] as? [Object] }).first else {
            throw AAError.invalidResponse
        }
        var result = AATimeline(status: binding.message.isEmpty ? .selected : .unknown)
        var latest = "", turns = Set<String>(), failures = Set<String>()
        let failed = ["failed", "interrupted", "cancelled", "canceled", "error", "blocked"]
        var subsequent = false
        for row in rows {
            let item = row["item"] as? Object ?? row
            let type = item.aaText("type"), role = item.aaText("role"), turn = item.aaText("turnId")
            let status = item.aaText("status").isEmpty ? row.aaText("status") : item.aaText("status")
            if type == "turn.end", failed.contains(status), result.matched { failures.insert(turn) }
            guard type == "message", ["user", "assistant"].contains(role) else { continue }
            let text = content(item)
            if !text.isEmpty { result.history.append((role == "user" ? "我 · " : "DSH · ") + text) }
            if role == "user" {
                if result.matched { subsequent = true }
                let source = item["source"] as? Object ?? row["source"] as? Object
                if !binding.message.isEmpty, source?.aaText("clientMessageId") == binding.message { result.matched = true }
            } else if result.matched && !subsequent {
                turns.insert(turn)
                latest = status
                result.answer = text
            }
        }
        guard result.matched, !subsequent else { result.answer = ""; return result }
        let runtime = state.aaText("status").lowercased()
        if !turns.isDisjoint(with: failures) || failed.contains(runtime) || failed.contains(latest) { result.status = .failed }
        else if runtime == "waiting_approval" { result.status = .approval }
        else if runtime == "idle" && latest == "done" { result.status = .completed }
        else if ["running", "starting", "pending"].contains(runtime) || latest == "running" { result.status = .running }
        else if runtime == "idle" { result.status = .idle }
        return result
    }
}
