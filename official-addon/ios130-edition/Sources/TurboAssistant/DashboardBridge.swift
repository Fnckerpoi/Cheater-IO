import Foundation

/// Shared snapshot encoder. No account lookup, device access or template installation.
enum DashboardBridge {
    enum Invalid: Error { case snapshot, frame }
    static let capabilities = "cheater_cards_v2"
    static let statuses = ["none", "selected", "submitted", "running", "approval", "completed", "failed", "idle", "unknown"]

    // Same observation as the local preview. Only the native path carries short text.
    static func update(_ timeline: AATimeline, account: AAAccount, refreshFailed: Bool, monitor: SensorMonitor?,
                       now: Date, uptime: TimeInterval, reserveMS: Int64 = 0,
                       refreshedSince: Date? = nil) throws -> [String: Any] {
        let sample = R3CardSample(timeline, account: account, refreshFailed: refreshFailed,
                                  monitor: monitor, now: now, uptime: uptime, refreshedSince: refreshedSince)
        guard let ms = Int64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) else { throw Invalid.snapshot }
        return try update(sample.snapshot?.text ?? DualCardExchange.empty, nowMS: ms, reserveMS: reserveMS,
                          input: sample.input, summary: sample.summary)
    }

    static func update(_ snapshot: String, nowMS: Int64, reserveMS: Int64 = 0) throws -> [String: Any] {
        try update(snapshot, nowMS: nowMS, reserveMS: reserveMS, input: "", summary: "")
    }

    private static func update(_ snapshot: String, nowMS: Int64, reserveMS: Int64,
                               input: String, summary: String) throws -> [String: Any] {
        guard snapshot.utf8.count <= 96, nowMS > 0, (0...90_000).contains(reserveMS) else { throw Invalid.snapshot }
        let f = snapshot.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard f.count == 6, f[0] == "C586/1", let status = statuses.firstIndex(of: f[2]) else { throw Invalid.snapshot }
        func number(_ index: Int) throws -> Int64 {
            guard let n = Int64(f[index]), String(n) == f[index] else { throw Invalid.snapshot }
            return n
        }
        func remaining(_ index: Int, _ window: Int64) throws -> Int64 {
            let time = try number(index)
            if time == 0 { return 0 }
            guard time > 0, f[index].count == 13, time <= nowMS else { throw Invalid.snapshot }
            return max(0, window - (nowMS - time) - reserveMS)
        }
        let aa = try remaining(1, 90_000), sensor = try remaining(3, 10_000)
        let temp = try number(4), pressure = try number(5)
        guard (f[1] == "0") == (status == 0),
              f[3] == "0" ? (temp == 0 && pressure == 0) : ((-4000...12500).contains(temp) && (30000...120000).contains(pressure))
        else { throw Invalid.snapshot }
        let fields: [Int64] = [aa > 0 ? Int64(status) : 0, aa, sensor > 0 ? temp : 0, sensor > 0 ? pressure : 0, sensor]
        var body = fields.map(String.init).joined(separator: "|")
        if aa > 0 && !input.isEmpty {
            body += "|" + input + "|" + (f[2] == "completed" ? summary : "")
        }
        return ["cmd": capabilities, "payload": ["data": body]]
    }

    enum Card: String, CaseIterable {
        case aa, scada
        var id: String { "turbo_ui_card_c586_" + rawValue }
        var name: String { self == .aa ? "FPS-Agent工作台" : "FPS-SCADA" }
        var layout: String { self == .aa ? "agent-1" : "scada-1" }
    }

    static func json(_ body: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // Legacy TDCRequest framing for local compatibility tests only.
    static func frame(_ body: [String: Any], sequence: UInt32) throws -> Data {
        let payload = try json(body)
        guard sequence != 0, payload.count <= 7500 else { throw Invalid.frame }
        var packet = Data([8, 1, 16, 18, 26])
        func appendVarint(_ input: UInt32) {
            var n = input
            while n >= 128 { packet.append(UInt8(n & 127) | 128); n >>= 7 }
            packet.append(UInt8(n))
        }
        appendVarint(UInt32(payload.count))
        packet.append(payload)
        packet.append(40)
        appendVarint(sequence)
        packet.append(contentsOf: [48, 1])
        return packet
    }
}
