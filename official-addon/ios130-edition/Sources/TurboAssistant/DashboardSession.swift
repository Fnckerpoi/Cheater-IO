import Foundation

/// One counter for all publishers in a host process. Only the number survives a handoff.
/// A disconnected peer accepts any nonzero first value. Never rewind on cancellation.
final class DashboardSequence {
    static let host = DashboardSequence()
    private let lock = NSLock()
    private var last: UInt32

    init(after last: UInt32 = 0) { self.last = last }

    func next() -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        last = last == .max ? 1 : last + 1
        return last
    }
}

/// Data-only queue shared by the 586 host and replay. Transport is supplied separately.
struct DashboardSession {
    typealias Card = DashboardBridge.Card
    static let streamWindowMS: UInt64 = 6000
    enum State: Equatable {
        case stopped, querying, awaitingLayout, layoutUnconfirmed, unsupported, invalid
        case noOwnedCard, ready, rejected, timedOut
    }

    struct Packet {
        let query: UUID
        let sequence: UInt32
        let bytes: Data

        fileprivate init(query: UUID, sequence: UInt32, bytes: Data) {
            self.query = query
            self.sequence = sequence
            self.bytes = bytes
        }
    }

    struct Metrics: Encodable {
        let roundTripMS: UInt64
        let workbenchAgeMS: Int64?
        let sensorAgeMS: Int64?
    }

    // Only publish counts. The two source timestamps stay in memory for this grant.
    struct Receipts: Equatable {
        fileprivate(set) var frames = 0
        fileprivate(set) var workbench = 0
        fileprivate(set) var sensor = 0

        var summary: [String: Int] {
            ["acknowledgedFrames": frames, "workbenchRefreshes": workbench, "sensorSamples": sensor]
        }
    }
    private(set) var receipts = Receipts()
    private var lastWorkbench: Date?
    private var lastSensor: TimeInterval?

    private struct Flight {
        let workbenchStamp: Date?
        let sensorStamp: TimeInterval?
        let sequence: UInt32
        let start: UInt64
        let workbenchAgeMS: Int64?
        let sensorAgeMS: Int64?
    }

    private(set) var state = State.stopped
    private(set) var metrics: Metrics?
    private var query: UUID?
    private var cards = Set<Card>()
    func includes(_ card: Card) -> Bool { state == .ready && cards.contains(card) }
    private var flight: Flight?
    private var pending = false
    var canDrain: Bool { state == .ready && pending && flight == nil }
    private var lastTick: UInt64?
    private var streamStart: UInt64?
    // Passive host observations and standalone protocol fixtures keep their own explicit IDs.
    private let outbound: DashboardSequence?
    private var sequence: UInt32 = 0

    init(outbound: DashboardSequence? = nil) { self.outbound = outbound }

    private func nextSequence() -> UInt32 {
        outbound?.next() ?? (sequence == .max ? 1 : sequence + 1)
    }

    // An adapter must bind these identifiers locally to the paired connection and request.
    // Never infer feature support from a log summary, a widget count or an update success.
    struct ReadRequest {
        let token: UUID
        let connection: UUID
        let sequence: UInt32
        fileprivate let started: UInt64
    }

    struct LayoutEvidence {
        let installed: Set<Card>
        let missing: Set<Card>
    }
    private(set) var layoutEvidence: LayoutEvidence?
    private var outstanding: ReadRequest?
    private var sampleBoundary: (date: Date, uptime: TimeInterval)?

    mutating func beginRead(connection: UUID, at now: UInt64, date: Date, uptime: TimeInterval) -> ReadRequest? {
        let next = nextSequence()
        return beginRead(connection: connection, sequence: next, at: now, date: date, uptime: uptime)
    }

    mutating func beginRead(connection: UUID, sequence: UInt32, at now: UInt64, date: Date,
                            uptime: TimeInterval) -> ReadRequest? {
        guard sequence > 0, date.timeIntervalSince1970.isFinite, uptime.isFinite, uptime >= 0 else {
            stop(); return nil
        }
        let request = ReadRequest(token: beginQuery(), connection: connection, sequence: sequence, started: now)
        sampleBoundary = (date, uptime)
        outstanding = request
        self.sequence = sequence
        return request
    }

    // A read-only observation cannot authorize future updates. No row names, IDs or payload are retained.
    // Only fixed field categories may leave the decoder. No identifiers, names or values.
    struct ConfigShape {
        enum Field: Int {
            case expected, absent, stringEquivalent, other
            init(_ value: Any?, _ expected: Int) {
                if value == nil { self = .absent }
                else if matches(value, expected) { self = .expected }
                else if value as? String == String(expected) { self = .stringEquivalent }
                else { self = .other }
            }
        }
        let value, version, code: Field
        let validCommand, hasPayload, hasData, hasFlag, hasWidgets, hasRows: Bool

        init(_ reply: Object) {
            validCommand = reply["cmd"] as? String == "dashboard_config"
            let payload = reply["payload"] as? Object
            let config = payload?["data"] as? Object
            value = Field(payload?["value"], 0)
            version = Field(payload?["version"], 1)
            code = Field(reply["code"], 0)
            hasPayload = payload != nil
            hasData = config != nil
            hasFlag = config?[DashboardBridge.capabilities] != nil
            hasWidgets = config?["widgets"] is [Any]
            hasRows = config?["widgets_v2"] is [Object]
        }

        var report: [String: Int] {
            ["value": value.rawValue, "version": version.rawValue, "code": code.rawValue,
             "payload": hasPayload ? 1 : 0, "data": hasData ? 1 : 0, "flag": hasFlag ? 1 : 0,
             "widgets": hasWidgets ? 1 : 0, "rows": hasRows ? 1 : 0]
        }

        var rejection: String {
            guard validCommand else { return "回复命令不符" }
            if !hasPayload { return code == .expected || code == .absent ? "缺少有效的配置载荷（payload）" : "code 不符，缺少有效的配置载荷" }
            var problems = [String]()
            for (key, field) in [("code", code), ("version", version), ("value", value)] {
                switch field {
                case .expected: break
                case .absent: if key != "code" { problems.append(key + " 缺失") }
                case .stringEquivalent: problems.append(key + " 是字符串")
                case .other: problems.append(key + " 不符")
                }
            }
            if !hasData { problems.append("data 缺失或格式不符") }
            return problems.isEmpty ? "卡片列表或版式不符" : problems.joined(separator: "、")
        }
    }

    enum Inspection: Equatable {
        case invalid, notAdvertised, unsupportedVersion, timedOut
        case advertised(rows: Int, installed: Set<Card>, missingLayout: Set<Card>)
    }

    private mutating func takeConfig(_ reply: Object, request: ReadRequest, connection: UUID,
                                     sequence: UInt32, at now: UInt64, inspectionOnly: Bool = false) -> Object? {
        guard let active = outstanding, active.token == request.token, active.connection == connection,
              active.sequence == sequence, query == active.token, state == .querying else { return nil }
        expire(at: now)
        guard state == .querying else { return nil }
        outstanding = nil
        guard reply["cmd"] as? String == "dashboard_config",
              let payload = reply["payload"] as? Object, matches(payload["value"], 0),
              let config = payload["data"] as? Object,
              reply["code"] == nil || matches(reply["code"], 0) else { state = .invalid; return nil }
        // Stock T10813 can omit the version. Only inspection may classify this as unadvertised.
        if inspectionOnly, payload["version"] == nil, config["widgets"] is [Any],
           config[DashboardBridge.capabilities] == nil, config["widgets_v2"] == nil {
            return config
        }
        guard matches(payload["version"], 1) else { state = .invalid; return nil }
        return config
    }

    mutating func inspectConfig(_ reply: Object, request: ReadRequest, connection: UUID,
                                sequence: UInt32, at now: UInt64) -> Inspection? {
        guard let config = takeConfig(reply, request: request, connection: connection, sequence: sequence, at: now, inspectionOnly: true) else {
            if state == .timedOut { return .timedOut }
            return state == .invalid ? .invalid : nil
        }
        stop()
        guard let flag = config[DashboardBridge.capabilities] else { return .notAdvertised }
        guard flag as? String == "1" else { return .unsupportedVersion }
        guard let layout = Self.parseLayout(config), let rows = config["widgets_v2"] as? [Object] else { return .invalid }
        return .advertised(rows: rows.count, installed: layout.installed, missingLayout: layout.missing)
    }

    mutating func receiveConfig(_ reply: Object, request: ReadRequest, connection: UUID, sequence: UInt32,
                                verified: Set<Card>, at now: UInt64, prior: LayoutEvidence? = nil) -> UUID? {
        guard let config = takeConfig(reply, request: request, connection: connection, sequence: sequence, at: now) else { return nil }
        accept(config, for: request.token, verified: verified, prior: prior)
        if state == .ready { streamStart = now }
        return state == .ready ? request.token : nil
    }

    mutating func stop() {
        state = .stopped
        query = nil
        layoutEvidence = nil
        outstanding = nil
        sampleBoundary = nil
        cards.removeAll()
        lastTick = nil
        streamStart = nil
        pending = false
        flight = nil
        metrics = nil
        receipts = Receipts()
        lastWorkbench = nil
        lastSensor = nil
    }

    mutating func endLayoutWait() {
        guard state == .awaitingLayout else { return }
        stop()
        state = .layoutUnconfirmed
    }

    mutating func beginQuery() -> UUID {
        stop()
        let token = UUID()
        query = token
        state = .querying
        return token
    }

    private static func parseLayout(_ config: Object) -> LayoutEvidence? {
        guard let rows = config["widgets_v2"] as? [Object], rows.count <= 35 else { return nil }
        var ids = Set<String>(), found = Set<Card>()
        var missing = Set<Card>()
        var customCount = 0
        let nativeTypes = ["weather", "todo", "schedule", "stock", "mail", "clock", "native", "native", "native"]
        for row in rows {
            guard let id = row["id"] as? String, ids.insert(id).inserted,
                  let type = row["type"] as? String, let name = row["name"] as? String,
                  name.utf8.count <= 63, !name.contains("\u{0}") else { return nil }
            if let n = Int(id), String(n) == id, (1...9).contains(n) {
                guard type == nativeTypes[n-1] else { return nil }
                continue
            }
            customCount += 1
            guard customCount <= 26, type == "a2ui", !name.isEmpty, id.utf8.count <= 48,
                  id == "turbo_ui_devcard_v1" || id.hasPrefix("turbo_ui_card_"),
                  id.utf8.allSatisfy({ $0 == 95 || (97...122).contains($0) || (48...57).contains($0) })
            else { return nil }
            if let card = Card.allCases.first(where: { $0.id == id }) {
                guard name == card.name else { return nil }
                if let layout = row["cheater_layout"] {
                    guard layout as? String == card.layout else { return nil }
                } else {
                    missing.insert(card)
                }
                found.insert(card)
            }
        }
        return LayoutEvidence(installed: found, missing: missing)
    }

    // Consume the decoded object augmented by tdc107_augment_query. The list does not
    // contain template bytes, so the caller must verify ownership independently.
    mutating func accept(_ config: Object, for token: UUID, verified: Set<Card>, prior: LayoutEvidence? = nil) {
        guard outstanding == nil, query == token, state == .querying else { return }
        guard config[DashboardBridge.capabilities] as? String == "1" else {
            state = .unsupported
            return
        }
        state = .invalid
        guard let layout = Self.parseLayout(config), layout.installed.isSubset(of: verified) else { return }
        let found = layout.installed, missing = layout.missing
        // Only a missing marker can resolve through a later draw. Never accept a changed
        // set of reserved cards, a lost marker, or a mismatched marker on a retry.
        if let prior {
            guard found == prior.installed, missing.isSubset(of: prior.missing) else { return }
        }
        if !missing.isEmpty {
            layoutEvidence = LayoutEvidence(installed: found, missing: missing)
            state = .awaitingLayout
            return
        }
        cards = found
        state = found.isEmpty ? .noOwnedCard : .ready
    }

    // Coalesce notifications, never queue text, credentials, or serialized frames.
    mutating func requestUpdate(for token: UUID) {
        if query == token && state == .ready { pending = true }
    }

    // Called on the owner queue, with a monotonic clock. The caller drives ticks only while eligible.
    mutating func tick(for token: UUID, at now: UInt64, active: Bool, protectedDataAvailable: Bool,
                       connected: Bool, updating: Bool) {
        guard token == query else { return }
        guard active, protectedDataAvailable, connected, !updating else { stop(); return }
        expire(at: now)
        guard state == .ready else { return }
        if let previous = lastTick {
            guard now >= previous else { stop(); return }
            guard now - previous >= 2000 else { return }
        }
        lastTick = now
        requestUpdate(for: token)
    }

    mutating func expire(at now: UInt64) {
        // A late acknowledgement or a queued change is not evidence that a new frame was sent.
        let requestStart = outstanding?.started ?? flight?.start
        guard let start = requestStart ?? streamStart else { return }
        if now < start || now - start >= Self.streamWindowMS {
            stop()
            if requestStart != nil { state = .timedOut }
        }
    }

    mutating func next(at now: UInt64, date: Date, uptime: TimeInterval, reserveMS: Int64,
                       sample: () -> (AATimeline, AAAccount, Bool, SensorMonitor?)) throws -> Packet? {
        expire(at: now)
        guard state == .ready, let query, pending, flight == nil else { return nil }
        pending = false
        let (timeline, account, failed, monitor) = sample()
        // A fast reconnect may leave a still-fresh reading from the previous connection.
        let currentMonitor = monitor.flatMap { value -> SensorMonitor? in
            if let boundary = sampleBoundary {
                guard let captured = value.gate.lastNear, captured >= boundary.uptime else { return nil }
            }
            return value
        }
        let payload = try DashboardBridge.update(timeline, account: account,
            refreshFailed: failed || !cards.contains(.aa), monitor: cards.contains(.scada) ? currentMonitor : nil,
            now: date, uptime: uptime, reserveMS: reserveMS, refreshedSince: sampleBoundary?.date)
        return try start(payload, query: query, now: now, reserveMS: reserveMS,
                         workbenchStamp: timeline.stateReceivedAt, sensorStamp: currentMonitor?.gate.lastNear)
    }

    // The experimental publisher supplies a complete fixed snapshot. Partial access stays disabled.
    mutating func nextSnapshot(_ raw: String, for token: UUID, at now: UInt64, nowMS: Int64) throws -> Packet? {
        expire(at: now)
        guard state == .ready, query == token, flight == nil, cards == Set(Card.allCases) else { return nil }
        if let boundary = sampleBoundary {
            guard raw.utf8.count <= 96 else { return nil }
            let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
            let minimum = (boundary.date.timeIntervalSince1970 * 1000).rounded(.up)
            guard parts.count == 6, [parts[1], parts[3]].allSatisfy({
                $0 == "0" || (Int64($0).map { Double($0) >= minimum } ?? false)
            }) else { return nil }
        }
        let payload = try DashboardBridge.update(raw, nowMS: nowMS)
        return try start(payload, query: token, now: now, reserveMS: 0)
    }

    private mutating func start(_ payload: Object, query: UUID, now: UInt64, reserveMS: Int64,
                                workbenchStamp: Date? = nil, sensorStamp: TimeInterval? = nil) throws -> Packet {
        guard let text = (payload["payload"] as? [String: String])?["data"] else { throw DashboardBridge.Invalid.frame }
        let fields = text.split(separator: "|", omittingEmptySubsequences: false)
        func age(_ index: Int, window: Int64) -> Int64? {
            guard let remaining = Int64(fields[index]), remaining > 0 else { return nil }
            return window - remaining - reserveMS
        }
        sequence = nextSequence()
        let packet = try DashboardBridge.frame(payload, sequence: sequence)
        streamStart = now
        flight = Flight(workbenchStamp: workbenchStamp, sensorStamp: sensorStamp,
                        sequence: sequence, start: now, workbenchAgeMS: age(1, window: 90000),
                        sensorAgeMS: age(4, window: 10000))
        return Packet(query: query, sequence: sequence, bytes: packet)
    }

    mutating func acknowledge(_ reply: Object, for token: UUID, sequence: UInt32, at now: UInt64) {
        guard query == token, let current = flight, current.sequence == sequence else { return }
        expire(at: now)
        guard state == .ready else { return }
        // R3 responds with a bare numeric code. Never accept another command’s envelope.
        guard reply.count == 1, matches(reply["code"], 0) else {
            stop()
            state = .rejected
            return
        }
        // Successful clear frames and keepalives are transport evidence only. A source
        // must advance independently and still be within its lifetime at acknowledgement.
        let elapsed = now - current.start
        receipts.frames += 1
        if let stamp = current.workbenchStamp, let age = current.workbenchAgeMS,
           age + Int64(elapsed) < Int64(DualCardSnapshot.lifetime * 1000),
           lastWorkbench.map({ stamp > $0 }) ?? true {
            receipts.workbench += 1
            lastWorkbench = stamp
        }
        if let stamp = current.sensorStamp, let age = current.sensorAgeMS,
           age + Int64(elapsed) < Int64(Proximity.staleAfter * 1000),
           lastSensor.map({ stamp > $0 }) ?? true {
            receipts.sensor += 1
            lastSensor = stamp
        }
        metrics = Metrics(roundTripMS: elapsed, workbenchAgeMS: current.workbenchAgeMS,
                          sensorAgeMS: current.sensorAgeMS)
        flight = nil
    }
}
