import Foundation
import CoreFoundation

extension Dictionary where Key == String, Value == Any {
    func aaText(_ fields: String...) -> String {
        for field in fields { if let text = self[field] as? String, !text.isEmpty { return text } }
        return ""
    }

    func aaFlag(_ key: String) -> Bool? {
        guard let value = self[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }

    func aaRows(_ key: String) throws -> [Object] {
        guard let rows = self[key] as? [Object] else { throw AAError.invalidResponse }
        return rows
    }
}

struct AASelection: Codable, Equatable {
    var connector = "", project = "", runtime = "", session = ""
    var model = "", permission = "", alias = ""

    static func safeID(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9_-]{1,200}\z"#, options: .regularExpression) != nil
    }

    func matches(_ other: AASelection) -> Bool {
        connector == other.connector && project == other.project && runtime == other.runtime && session == other.session
    }

    func message(_ task: String, id: String) -> Object {
        var body: Object = ["content": task, "clientMessageId": id]
        if session.isEmpty {
            body["connectorId"] = connector
            body["projectId"] = project
            body["runtime"] = "dsh"
            body["runtimeId"] = runtime
            body["selections"] = ["model": model, "permission": permission]
        }
        return body
    }
}

struct AAOption: Identifiable, Equatable {
    let id: String, title: String
    var available = true
}

struct AADirectory {
    var connectors = [AAOption](), projects = [AAOption](), runtimes = [AAOption]()
    var sessions = [AAOption](), models = [AAOption](), permissions = [AAOption]()

    func validate(_ target: AASelection) throws {
        guard connectors.contains(where: { $0.id == target.connector }),
              projects.contains(where: { $0.id == target.project }),
              runtimes.contains(where: { $0.id == target.runtime && $0.available }),
              target.session.isEmpty || sessions.contains(where: { $0.id == target.session }),
              models.contains(where: { $0.id == target.model }),
              permissions.contains(where: { $0.id == target.permission }) else { throw AAError.invalidTarget }
    }

    static func validSelection(_ id: String, model: Bool) -> Bool {
        let prefix = model ? "dsh:model:" : "dsh:permission:"
        guard id.hasPrefix(prefix) else { return false }
        let raw = String(id.dropFirst(prefix.count))
        let base64 = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.aaBase64 == raw,
              let value = String(data: data, encoding: .utf8) else { return false }
        if !model { return ["read-only", "workspace-write", "danger-full-access", "auto"].contains(value) }
        guard let fields = try? JSONDecoder().decode([String?].self, from: data), fields.count == 3,
              fields[0]?.isEmpty == false, fields[1]?.isEmpty == false else { return false }
        return true
    }

    static func catalog(_ response: Object, model: Bool) throws -> [AAOption] {
        guard let catalog = response["catalog"] as? Object, catalog.aaText("runtime") == "dsh" else { throw AAError.invalidTarget }
        var result = [AAOption]()
        for row in try catalog.aaRows(model ? "models" : "permissions") {
            let label = row.aaText("displayName")
            guard !label.isEmpty else { continue }
            if !model && (row["metadata"] as? Object)?.aaFlag("enabled") != true { continue }
            if model, let efforts = row["reasoningItems"] as? [Object], !efforts.isEmpty {
                for effort in efforts {
                    let id = effort.aaText("selectionId"), name = effort.aaText("displayName")
                    if validSelection(id, model: true), !name.isEmpty {
                        result.append(AAOption(id: id, title: label + " · " + name))
                    }
                }
            } else {
                let id = row.aaText("selectionId", "id")
                if validSelection(id, model: model) { result.append(AAOption(id: id, title: label)) }
            }
        }
        return result
    }

    static func sessions(_ rows: [Object], for target: AASelection) -> [AAOption] {
        var seen = Set<String>()
        return rows.compactMap { row in
            let id = row.aaText("id"), status = row.aaText("status")
            guard AASelection.safeID(id), row.aaText("connectorId") == target.connector,
                  row.aaText("projectId") == target.project, row.aaText("runtimeId") == target.runtime,
                  row.aaText("runtimeType", "runtime") == "dsh", row.aaFlag("archived") == false,
                  row.aaText("archivedAt").isEmpty, !status.isEmpty,
                  !["archived", "deleted", "missing"].contains(status.lowercased()), seen.insert(id).inserted else { return nil }
            return AAOption(id: id, title: row.aaText("title", "id") + " · " + status)
        }
    }
}

extension AAClient {
    func directory(_ target: AASelection, token: String) async throws -> AADirectory {
        var result = AADirectory()
        let computers = try await request("connectors", token: token)
        result.connectors = try computers.aaRows("connectors").compactMap { row in
            let id = row.aaText("id")
            return AASelection.safeID(id) ? AAOption(id: id, title: row.aaText("name", "id")) : nil
        }
        guard result.connectors.contains(where: { $0.id == target.connector }) else { return result }
        let projects = try await request("projects", token: token)
        result.projects = try projects.aaRows("projects").compactMap { row in
            guard row.aaText("connectorId") == target.connector, AASelection.safeID(row.aaText("id")) else { return nil }
            let name = row.aaText("name", "id")
            let title = name.contains("/") || name.contains("\\") || name.hasPrefix("~") ? row.aaText("id") : name
            return AAOption(id: row.aaText("id"), title: title)
        }
        let path = "connectors/\(target.connector)/runtimes"
        let runtimes = try await request(path, token: token)
        guard runtimes.aaText("connectorId") == target.connector else { throw AAError.invalidTarget }
        result.runtimes = try runtimes.aaRows("runtimes").compactMap { row in
            let id = row.aaText("runtimeId")
            guard AASelection.safeID(id), row.aaText("runtimeType") == "dsh",
                  ["", target.connector].contains(row.aaText("connectorId")) else { return nil }
            let usable = row.aaText("status") == "running" && ["available", "active", "configured"].allSatisfy { row.aaFlag($0) == true }
            return AAOption(id: id, title: row.aaText("displayName", "name", "runtimeId"), available: usable)
        }
        guard result.runtimes.contains(where: { $0.id == target.runtime && $0.available }) else { return result }
        let catalogs = path + "/\(target.runtime)/catalogs/"
        result.models = try await AADirectory.catalog(request(catalogs + "model", token: token), model: true)
        result.permissions = try await AADirectory.catalog(request(catalogs + "permission", token: token), model: false)
        if result.projects.contains(where: { $0.id == target.project }) {
            let sessions = try await request("sessions/list", token: token)
            result.sessions = try AADirectory.sessions(sessions.aaRows("sessions"), for: target)
        }
        return result
    }
}
