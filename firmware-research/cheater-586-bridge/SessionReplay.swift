import Foundation

// Simulates the already decoded query object. No installation or connection to a real transport.
func sessionReplay(binding: AABinding, account: AAAccount, monitor: SensorMonitor, date: Date,
                   rows: [Object]) throws -> [Data] {
    typealias Card = DashboardBridge.Card
    let owned = Set(Card.allCases)
    let todo: Object = ["type": "todo", "id": "2", "name": "待办"]
    func row(_ card: Card) -> Object { ["type": "a2ui", "id": card.id, "name": card.name, "cheater_layout": card.layout] }
    func config(_ list: [Object]) -> Object { [DashboardBridge.capabilities: "1", "widgets_v2": list] }
    let both = config([todo, row(.aa), row(.scada)])
    var session = DashboardSession()
    var samples = 0
    var state: Object = ["sessionId": "demo", "runtimeId": "pc", "status": "idle"]
    func read(_ ms: UInt64, delay: Double = 0) throws -> DashboardSession.Packet? {
        var value = try AATimeline.evaluate(binding, state: ["state": state], timeline: ["sessionId": "demo", "items": rows])
        value.stateReceivedAt = date.addingTimeInterval(-1)
        return try session.next(at: ms, date: date.addingTimeInterval(delay), uptime: 12.5 + delay, reserveMS: 50) {
            samples += 1
            return (value, account, false, monitor)
        }
    }
    let invalid: [Object] = [[:], ["widgets": [2]], ["cheater_cards_v1": "1", "widgets_v2": [todo]],
        [DashboardBridge.capabilities: 1, "widgets_v2": [row(.aa)]],
        [DashboardBridge.capabilities: "2", "widgets_v2": [row(.aa)]],
        [DashboardBridge.capabilities: "1"], config([]), config([todo]), config([row(.aa), row(.aa)]),
        config([row(.aa), ["id": "2", "type": "todo"]]), config([row(.aa), ["id": "2", "type": "a2ui", "name": "x"]]),
        config([["id": Card.aa.id, "name": "other", "type": "a2ui"]]), config(Array(repeating: todo, count: 36))]
    for (index, candidate) in (invalid + [both]).enumerated() {
        let token = session.beginQuery()
        session.accept(candidate, for: token, verified: index == invalid.count ? [] : owned)
        session.requestUpdate(for: token)
        let p = try read(0)
        precondition(p == nil && samples == 0 && session.state != .ready)
    }
    var output = [Data]()
    func envelope(_ data: Object, value: Any = 0, cmd: String = "dashboard_config") -> Object {
        ["cmd": cmd, "payload": ["data": data, "value": value, "version": 1] as Object]
    }
    let link = UUID()
    precondition(session.beginRead(connection: link, sequence: 0, at: 0, date: date, uptime: 0) == nil)
    for response in [envelope(["widgets": [2]]), envelope(both, value: false), envelope(both, value: 1),
                     envelope(both, cmd: "dashboard_update"), ["widgetsCount": 1], ["code": 0],
                     ["cmd": "dashboard_config", "payload": ["data": both] as Object]] {
        let request = session.beginRead(connection: link, sequence: 1, at: 0, date: date, uptime: 0)!
        let denied = session.receiveConfig(response, request: request, connection: link, sequence: 1, verified: owned, at: 0)
        precondition(denied == nil && session.state != .ready)
    }
    let previous = session.beginRead(connection: link, sequence: 2, at: 0, date: date.addingTimeInterval(-10), uptime: 2.5)!
    let current = session.beginRead(connection: link, sequence: 2, at: 0, date: date.addingTimeInterval(-10), uptime: 2.5)!
    let reply = envelope(both)
    precondition(session.receiveConfig(reply, request: previous, connection: link, sequence: 2, verified: owned, at: 0) == nil)
    precondition(session.receiveConfig(reply, request: current, connection: UUID(), sequence: 2, verified: owned, at: 0) == nil)
    precondition(session.receiveConfig(reply, request: current, connection: link, sequence: 1, verified: owned, at: 0) == nil)
    precondition(session.state == .querying)
    guard let old = session.receiveConfig(reply, request: current, connection: link, sequence: 2, verified: owned, at: 0)
        else { throw DashboardBridge.Invalid.frame }
    precondition(session.receiveConfig(reply, request: current, connection: link, sequence: 2, verified: owned, at: 0) == nil)
    session.requestUpdate(for: old)
    guard let initial = try read(0) else { throw DashboardBridge.Invalid.frame }
    output.append(initial.bytes)
    for _ in 0..<1000 { session.requestUpdate(for: old) }
    let blocked = try read(1)
    precondition(blocked == nil && samples == 1)
    session.acknowledge(["code": 0], for: old, sequence: initial.sequence + 1, at: 10)
    precondition(session.metrics == nil)
    session.acknowledge(["code": 0], for: old, sequence: initial.sequence, at: 120)
    guard let metrics = session.metrics else { throw DashboardBridge.Invalid.frame }
    let fields = try jsonObject(JSONEncoder().encode(metrics))
    precondition(Set(fields.keys) == ["roundTripMS", "workbenchAgeMS", "sensorAgeMS"])
    precondition(metrics.roundTripMS == 120 && metrics.workbenchAgeMS == 1000 && metrics.sensorAgeMS == 9500)
    state["status"] = "running"
    guard let fresh = try read(121, delay: 1) else { throw DashboardBridge.Invalid.frame }
    output.append(fresh.bytes)
    precondition(samples == 2)
    session.requestUpdate(for: old)
    session.acknowledge(["code": 1], for: old, sequence: fresh.sequence, at: 122)
    let retry = try read(123)
    precondition(session.state == .rejected && retry == nil && samples == 2)
    let new = session.beginQuery()
    session.accept(both, for: old, verified: owned)
    precondition(session.state == .querying)
    session.accept(config([todo, row(.scada)]), for: new, verified: [.scada])
    session.requestUpdate(for: old)
    let stale = try read(130)
    precondition(stale == nil)
    session.requestUpdate(for: new)
    guard let sensor = try read(140) else { throw DashboardBridge.Invalid.frame }
    output.append(sensor.bytes)
    session.acknowledge(["code": 0], for: old, sequence: sensor.sequence, at: 141)
    precondition(session.metrics == nil)
    session.requestUpdate(for: new)
    let expired = try read(6140)
    precondition(expired == nil && session.state == .timedOut)
    let last = session.beginQuery()
    session.accept(config([row(.aa)]), for: last, verified: [.aa])
    session.requestUpdate(for: last)
    state["status"] = "idle"
    guard let agent = try read(6200) else { throw DashboardBridge.Invalid.frame }
    output.append(agent.bytes)
    session.acknowledge(["code": false], for: last, sequence: agent.sequence, at: 6201)
    precondition(session.state == .rejected)
    session.stop()
    precondition(session.state == .stopped && session.metrics == nil)
    for reason in 0..<4 {
        let lease = session.beginQuery()
        session.accept(both, for: lease, verified: owned)
        func tick(_ ms: UInt64) {
            session.tick(for: lease, at: ms, active: true, protectedDataAvailable: true, connected: true, updating: false)
        }
        tick(0)
        guard let heartbeat = try read(0) else { throw DashboardBridge.Invalid.frame }
        session.acknowledge(["code": 0], for: lease, sequence: heartbeat.sequence, at: 1)
        tick(1999)
        let early = try read(1999)
        precondition(early == nil)
        tick(2000)
        guard let second = try read(2000, delay: 2) else { throw DashboardBridge.Invalid.frame }
        session.tick(for: lease, at: 2010, active: reason != 0, protectedDataAvailable: reason != 1,
                     connected: reason != 2, updating: reason == 3)
        session.acknowledge(["code": 0], for: lease, sequence: second.sequence, at: 2020)
        tick(4000)
        let stopped = try read(4000)
        precondition(stopped == nil && session.state == .stopped && session.metrics == nil)
    }
    let single = session.beginQuery()
    session.accept(config([row(.scada)]), for: single, verified: [.scada])
    let refused = try session.nextSnapshot(DualCardExchange.empty, for: single, at: 0, nowMS: 1800000000000)
    precondition(refused == nil)
    // Configuration may arrive long after a reconnect or after the process was suspended.
    for late: UInt64 in [49, 6050] {
        let read = session.beginRead(connection: link, sequence: 3, at: 50, date: date, uptime: 12.5)!
        let rejected = session.receiveConfig(reply, request: read, connection: link, sequence: 3, verified: owned, at: late)
        precondition(rejected == nil && session.state == .timedOut)
    }
    // Both sources are fresh under their own TTL. Reject only the ones older than this connection.
    for (aaFresh, sensorFresh) in [(false, false), (true, false), (false, true), (true, true)] {
        let query = session.beginRead(connection: link, sequence: 4, at: 100,
                                      date: date.addingTimeInterval(-5), uptime: 7.5)!
        let lease = session.receiveConfig(reply, request: query, connection: link, sequence: 4, verified: owned, at: 101)!
        var source = monitor
        if sensorFresh {
            for step in 8...10 {
                let reading = SensorReading(counter: UInt32(step), centiCelsius: 2571, pascals: 101920)
                source.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: Double(step))), now: Double(step))
            }
        }
        let value = AATimeline(status: .running, stateReceivedAt: date.addingTimeInterval(aaFresh ? -1 : -6))
        session.requestUpdate(for: lease)
        guard let packet = try session.next(at: 102, date: date, uptime: 12.5, reserveMS: 0,
                                            sample: { (value, account, false, source) }) else { throw DashboardBridge.Invalid.frame }
        session.acknowledge(["code": 0], for: lease, sequence: packet.sequence, at: 103)
        guard let result = session.metrics else { throw DashboardBridge.Invalid.frame }
        precondition(result.workbenchAgeMS == (aaFresh ? 1000 : nil))
        precondition(result.sensorAgeMS == (sensorFresh ? 2500 : nil))
    }
    // The injected snapshot path must obey the same fence, even if the other source is fresh.
    let wall = Date(timeIntervalSince1970: 1800000000)
    let request = session.beginRead(connection: link, sequence: 5, at: 500, date: wall, uptime: 3)!
    let token = session.receiveConfig(reply, request: request, connection: link, sequence: 5, verified: owned, at: 6499)!
    for raw in ["C586/1|1799999999999|running|1800000000000|2571|101920",
                "C586/1|1800000000000|running|1799999999999|2571|101920"] {
        let blocked = try session.nextSnapshot(raw, for: token, at: 6500, nowMS: 1800000006000)
        precondition(blocked == nil && session.metrics == nil)
    }
    let currentPair = "C586/1|1800000000000|running|1800000000000|2571|101920"
    let pair = try session.nextSnapshot(currentPair, for: token, at: 6501, nowMS: 1800000006001)
    precondition(pair != nil)
    // The rApp fixture must also re-read configuration after a silent interval.
    if let pair {
        session.acknowledge(["code": 0], for: token, sequence: pair.sequence, at: 12000)
        let afterGap = "C586/1|1800000012001|completed|1800000012001|2603|101870"
        let dropped = try session.nextSnapshot(afterGap, for: token, at: 12501, nowMS: 1800000012001)
        precondition(dropped == nil && session.state == .stopped && session.metrics == nil)
    }
    session.stop()
    return output
}
