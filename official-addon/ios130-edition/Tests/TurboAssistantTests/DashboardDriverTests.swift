import Foundation
import Testing
@testable import TurboAssistant

@MainActor final class FixtureDashboard: DashboardTransport {
    var connection: UUID? = UUID()
    var updating = false
    var verifiedCards = Set(DashboardBridge.Card.allCases)
    private let device = UUID()
    private var instances: [DashboardBridge.Card: UUID] = [.aa: UUID(), .scada: UUID()]
    var ownership: DashboardOwnership? {
        guard let connection else { return nil }
        let records = verifiedCards.compactMap { card in
            instances[card].map { DashboardOwnership.Installation(device: device, card: card, instance: $0) }
        }
        return DashboardOwnership(device: device, connection: connection, approved: Set(records),
            observed: records.map { .init(connection: connection, installation: $0) })
    }
    func reinstall(_ card: DashboardBridge.Card) { instances[card] = UUID() }
    var reads = [DashboardSession.ReadRequest]()
    var sent = [DashboardSession.Packet]()
    var cancelled = 0
    var failSend = false
    typealias Callback = @MainActor (UUID, UInt32, Object) -> Void
    var queries = [Callback]()
    var receipts = [Callback]()

    func readConfiguration(_ request: DashboardSession.ReadRequest, completion: @escaping Callback) throws {
        reads.append(request)
        queries.append(completion)
    }

    func sendUpdate(_ packet: DashboardSession.Packet, on connection: UUID, completion: @escaping Callback) throws {
        guard connection == self.connection, !failSend else { throw DashboardBridge.Invalid.frame }
        sent.append(packet)
        receipts.append(completion)
    }

    func cancelPending() { cancelled += 1 }

    func confirm(_ i: Int, supported: Bool = true, missing: Set<DashboardBridge.Card> = [],
                 omit: Set<DashboardBridge.Card> = []) {
        let rows = verifiedCards.subtracting(omit).map { card -> [String: String] in
            var row = ["id": card.id, "type": "a2ui", "name": card.name]
            if !missing.contains(card) { row["cheater_layout"] = card.layout }
            return row
        }
        let data: Object = supported ? [DashboardBridge.capabilities: "1", "widgets_v2": rows] : ["widgets": [2]]
        let payload: Object = ["version": 1, "value": 0, "data": data]
        queries[i](reads[i].connection, reads[i].sequence, ["cmd": "dashboard_config", "payload": payload])
    }
}

@MainActor private final class DashboardFixture {
    let adapter = FixtureDashboard()
    var now: UInt64 = 0
    var enabled = true
    var samples = 0
    var onSample: (() -> Void)?
    lazy var driver = DashboardDriver(allowed: { [unowned self] in enabled }, sample: { [unowned self] in
        samples += 1
        onSample?()
        let binding = AABinding(selection: AASelection(runtime: "test", session: "session"), computer: "unit")
        let account = AAAccount(token: "test-login", bindings: [binding], active: "test", showCard: true)
        let timeline = AATimeline(status: .running, stateReceivedAt: self.date,
                                  homeTurn: .init(session: "session", input: "本次查询", status: .running))
        return (timeline, account, false, nil)
    }, clock: { [unowned self] in (now, date, Double(now) / 1000) })
    var date: Date { Date(timeIntervalSince1970: 1800000000 + Double(now) / 1000) }

    func start() throws {
        try driver.start(on: adapter, reserveMS: 50)
        adapter.confirm(adapter.reads.count - 1)
    }
}

@Suite @MainActor struct DashboardDriverTests {
    @Test func inspectOnlyNeverSamplesOrGrantsPublication() throws {
        for missing: Set<DashboardBridge.Card> in [[], [.scada]] {
            let f = DashboardFixture()
            try f.driver.inspectOnce(on: f.adapter)
            #expect(throws: DashboardBridge.Invalid.self) { try f.driver.inspectOnce(on: f.adapter) }
            f.adapter.confirm(0, missing: missing)
            #expect(f.driver.inspection == .advertised(rows: 2, installed: [.aa, .scada], missingLayout: missing))
            #expect(f.driver.state == .stopped)
            f.now = 2000
            try f.driver.tick(changed: true)
            f.adapter.confirm(0, supported: false)
            #expect(f.driver.inspection == .advertised(rows: 2, installed: [.aa, .scada], missingLayout: missing))
            #expect(f.adapter.reads.count == 1 && f.samples == 0 && f.adapter.sent.isEmpty)
            try f.start()
            #expect(f.driver.inspection == nil && f.driver.state == .ready)
            #expect(throws: DashboardBridge.Invalid.self) { try f.driver.inspectOnce(on: f.adapter) }
            #expect(f.driver.state == .ready && f.adapter.reads.count == 2)
            f.driver.stop()
        }
    }

    @Test func inspectOnlyDiscardsStaleAndRevokedCallbacks() throws {
        for reason in 0..<5 {
            let f = DashboardFixture()
            try f.driver.inspectOnce(on: f.adapter)
            switch reason {
            case 0: f.driver.stop()
            case 1: f.adapter.connection = UUID()
            case 2: f.enabled = false
            case 3: f.adapter.updating = true
            default: f.now = DashboardSession.streamWindowMS
            }
            f.adapter.confirm(0)
            #expect(f.driver.inspection == (reason == 4 ? .timedOut : nil))
            #expect(f.driver.state == .stopped && f.samples == 0 && f.adapter.sent.isEmpty)
            #expect(f.adapter.cancelled == 1)
        }
    }

    @Test func ownershipRequiresUnambiguousCurrentInstallations() throws {
        typealias Proof = DashboardOwnership
        let device = UUID(), connection = UUID()
        let a = Proof.Installation(device: device, card: .aa, instance: UUID())
        let s = Proof.Installation(device: device, card: .scada, instance: UUID())
        let replacement = Proof.Installation(device: device, card: .aa, instance: UUID())
        func evidence(_ observed: [Proof.Installation], approved: Set<Proof.Installation>,
                      on link: UUID? = nil) -> Proof? {
            Proof(device: device, connection: connection, approved: approved,
                  observed: observed.map { .init(connection: link ?? connection, installation: $0) })
        }
        let first = try #require(evidence([a, s], approved: [a, s]))
        #expect(first.cards == [.aa, .scada])
        #expect(first == evidence([s, a], approved: [s, a]))
        #expect(evidence([], approved: [a]) == nil)
        #expect(evidence([a], approved: []) == nil)
        #expect(evidence([a], approved: [a], on: UUID()) == nil)
        #expect(evidence([replacement], approved: [a]) == nil)
        #expect(evidence([a], approved: [a, replacement]) == nil)
        #expect(evidence([a, a], approved: [a]) == nil)
        let foreign = Proof.Installation(device: UUID(), card: .aa, instance: a.instance)
        #expect(evidence([foreign], approved: [foreign]) == nil)
        let alias = Proof.Installation(device: device, card: .scada, instance: a.instance)
        #expect(evidence([a, alias], approved: [a, alias]) == nil)
    }

    @Test func sameCardReinstalledDuringSessionCancelsGrant() throws {
        for stage in 0..<4 {
            let f = DashboardFixture()
            try f.driver.start(on: f.adapter, reserveMS: 0)
            let old = try #require(f.adapter.ownership)
            if stage == 1 { f.adapter.confirm(0, missing: [.aa]) }
            if stage >= 2 { f.adapter.confirm(0) }
            if stage == 3 { try f.driver.tick() }
            f.adapter.reinstall(.aa)
            let new = try #require(f.adapter.ownership)
            #expect(new != old && new.cards == old.cards && new.connection == old.connection)
            if stage == 0 { f.adapter.confirm(0) }
            if stage == 3 {
                let packet = try #require(f.adapter.sent.first)
                f.adapter.receipts[0](new.connection, packet.sequence, ["code": 0])
            }
            f.now = 2000
            try f.driver.tick(changed: true)
            #expect(f.driver.state == .stopped && f.driver.metrics == nil)
            #expect(f.adapter.reads.count == 1 && f.adapter.cancelled == 1)
            #expect(f.samples == (stage == 3 ? 1 : 0) && f.adapter.sent.count == f.samples)
            try f.start()
            try f.driver.tick()
            #expect(f.driver.state == .ready && f.adapter.reads.count == 2)
            #expect(f.samples == (stage == 3 ? 2 : 1))
        }
    }

    @Test func delayedFirstDrawRequiresFreshQueryBeforeSampling() throws {
        let f = DashboardFixture()
        try f.driver.start(on: f.adapter, reserveMS: 0)
        f.adapter.confirm(0, missing: [.aa, .scada])
        #expect(f.driver.state == .awaitingLayout)
        f.now = 1999
        try f.driver.tick(changed: true)
        #expect(f.adapter.reads.count == 1 && f.samples == 0)
        f.now = 2000
        try f.driver.tick()
        #expect(f.adapter.reads.count == 2 && f.driver.state == .querying)
        f.adapter.confirm(0)
        #expect(f.driver.state == .querying)
        f.adapter.confirm(1, missing: [.scada])
        f.now = 4000
        try f.driver.tick()
        #expect(f.adapter.reads.map { $0.sequence } == [1, 2, 3])
        #expect(f.samples == 0 && f.adapter.sent.isEmpty)
        f.adapter.confirm(2)
        try f.driver.tick()
        #expect(f.driver.state == .ready && f.samples == 1)
        #expect(f.adapter.sent.first?.sequence == 4)
    }

    @Test func layoutRechecksAreBoundedAndReadOnly() throws {
        let f = DashboardFixture()
        try f.driver.start(on: f.adapter, reserveMS: 0)
        for i in 0..<4 {
            f.adapter.confirm(i, missing: [.aa])
            f.now += 2000
            try f.driver.tick(changed: true)
        }
        f.adapter.confirm(3)
        try f.driver.tick()
        #expect(f.driver.state == .layoutUnconfirmed)
        #expect(f.adapter.reads.count == 4 && f.adapter.cancelled == 1)
        #expect(f.adapter.sent.isEmpty && f.samples == 0)
        try f.start()
        try f.driver.tick()
        #expect(f.samples == 1 && f.adapter.sent.count == 1)
    }

    @Test func waitingDrawRejectsLostEvidenceAndConnectionChanges() throws {
        for reason in 0..<9 {
            let f = DashboardFixture()
            try f.driver.start(on: f.adapter, reserveMS: 0)
            f.adapter.confirm(0, missing: [.scada])
            f.now = 2000
            switch reason {
            case 0: f.enabled = false
            case 1: f.adapter.connection = UUID()
            case 2: f.adapter.updating = true
            case 3: f.adapter.verifiedCards.remove(.aa)
            case 4: f.now = 6000
            default: break
            }
            try f.driver.tick()
            if reason < 5 {
                #expect(f.adapter.reads.count == 1 && f.driver.state == .stopped)
            } else {
                #expect(f.adapter.reads.count == 2)
                switch reason {
                case 5: f.adapter.confirm(1, missing: [.aa])
                case 6: f.adapter.confirm(1, omit: [.scada])
                case 7: f.adapter.confirm(1, supported: false)
                default: f.now += 6000; f.adapter.confirm(1)
                }
                let expected: DashboardSession.State = reason == 7 ? .unsupported : reason == 8 ? .timedOut : .invalid
                #expect(f.driver.state == expected)
            }
            try f.driver.tick(changed: true)
            #expect(f.adapter.sent.isEmpty && f.samples == 0)
        }
    }

    @Test func noAdapterOrOrdinaryConfigurationDoesNotSample() throws {
        let f = DashboardFixture()
        try f.driver.start(on: nil, reserveMS: 0)
        try f.driver.tick()
        #expect(f.samples == 0 && f.driver.state == .stopped)
        try f.driver.start(on: f.adapter, reserveMS: 50)
        f.adapter.confirm(0, supported: false)
        try f.driver.tick(changed: true)
        #expect(f.driver.state == .unsupported && f.adapter.sent.isEmpty && f.samples == 0)
    }

    @Test func oneInFlightAndAckBinding() throws {
        let f = DashboardFixture()
        try f.start()
        try f.driver.tick()
        let packet = try #require(f.adapter.sent.first)
        let link = try #require(f.adapter.connection)
        #expect(packet.sequence != f.adapter.reads[0].sequence)
        #expect(packet.bytes.range(of: Data("本次查询".utf8)) != nil)
        #expect(packet.bytes.range(of: Data("test-login".utf8)) == nil)
        f.now = 90
        f.adapter.receipts[0](UUID(), packet.sequence, ["code": 0])
        f.adapter.receipts[0](link, f.adapter.reads[0].sequence, ["code": 0])
        try f.driver.tick(changed: true)
        #expect(f.samples == 1 && f.driver.metrics == nil)
        f.adapter.receipts[0](link, packet.sequence, ["code": 0])
        #expect(f.driver.metrics?.roundTripMS == 90)
        try f.driver.tick()
        #expect(f.samples == 2 && f.adapter.sent.count == 2)
        f.adapter.receipts[0](link, packet.sequence, ["code": 1])
        #expect(f.driver.state == .ready)
        f.driver.stop()
        f.adapter.receipts[1](link, f.adapter.sent[1].sequence, ["code": 0])
        #expect(f.driver.metrics == nil && f.driver.state == .stopped)
    }

    @Test func singleCardAndReconnection() throws {
        let f = DashboardFixture()
        try f.start()
        let old = try #require(f.adapter.connection)
        f.adapter.connection = UUID()
        try f.driver.tick()
        #expect(f.driver.state == .stopped && f.samples == 0)
        f.adapter.verifiedCards = [.scada]
        try f.start()
        f.adapter.queries[0](old, f.adapter.reads[0].sequence, [:])
        try f.driver.tick()
        let packet = try #require(f.adapter.sent.first)
        #expect(packet.bytes.range(of: Data("本次查询".utf8)) == nil)
        #expect(packet.bytes.range(of: Data("0|0|0|0|0".utf8)) != nil)
        f.adapter.verifiedCards = []
        try f.driver.tick()
        #expect(f.driver.state == .stopped && f.adapter.cancelled == 2)
    }

    @Test func timeoutOrRevocationDoesNotRetry() throws {
        for mode in 0..<3 {
            let f = DashboardFixture()
            try f.driver.start(on: f.adapter, reserveMS: 0)
            if mode == 0 { f.now = 6000 }
            if mode == 1 { f.enabled = false }
            if mode == 2 { f.adapter.updating = true }
            try f.driver.tick()
            f.adapter.confirm(0)
            try f.driver.tick(changed: true)
            #expect(f.adapter.cancelled == 1 && f.samples == 0 && f.adapter.sent.isEmpty)
            #expect(f.driver.state == (mode == 0 ? .timedOut : .stopped))
        }
    }

    @Test func eventBeforeTimerCannotResumeSilentStream() throws {
        // The 81,420 ms interval comes from the ordinary 586 radio trace.
        // Apply it as a synthetic sender stall, not as a measured transport delay.
        for gap: UInt64 in [5999, 6000, 81420] {
            let f = DashboardFixture()
            try f.start()
            let link = try #require(f.adapter.connection)
            try f.driver.tick()
            let first = try #require(f.adapter.sent.first)
            f.now = 5900
            f.adapter.receipts[0](link, first.sequence, ["code": 0])
            #expect(f.driver.metrics?.roundTripMS == 5900)
            f.now = gap
            try f.driver.tick(changed: true)
            if gap < 6000 {
                #expect(f.adapter.sent.count == 2 && f.samples == 2)
                continue
            }
            #expect(f.driver.state == .stopped && f.driver.metrics == nil)
            #expect(f.adapter.sent.count == 1 && f.samples == 1 && f.adapter.cancelled == 1)
            f.adapter.receipts[0](link, first.sequence, ["code": 0])
            try f.driver.tick(changed: true)
            #expect(f.samples == 1)
            try f.start()
            try f.driver.tick()
            #expect(f.driver.state == .ready && f.adapter.reads.count == 2 && f.samples == 2)
        }
    }

    @Test func unscopedAdapterRequiresExplicitHandoff() throws {
        let first = DashboardFixture(), second = DashboardFixture()
        try first.driver.start(on: first.adapter, reserveMS: 0)
        #expect(throws: DashboardBridge.Invalid.self) { try second.driver.inspectOnce(on: first.adapter) }
        #expect(first.adapter.cancelled == 0 && first.adapter.reads.count == 1)
        first.adapter.confirm(0)
        #expect(first.driver.state == .ready)
        first.driver.stop()
        try second.driver.inspectOnce(on: first.adapter)
        first.adapter.confirm(1)
        #expect(second.driver.inspection != nil && first.adapter.cancelled == 2)
    }

    @Test func changesDuringQueryAndLayoutRetryDrainOnceAfterVerification() throws {
        let f = DashboardFixture()
        try f.driver.start(on: f.adapter, reserveMS: 0)
        try f.driver.tick(changed: true)
        try f.driver.tick(changed: true)
        f.adapter.confirm(0, missing: [.scada])
        f.now = 2000
        try f.driver.tick()
        f.adapter.confirm(0)
        #expect(f.samples == 0 && f.adapter.sent.isEmpty)
        f.adapter.confirm(1)
        try #require(f.samples == 1 && f.adapter.sent.count == 1)
        let link = try #require(f.adapter.connection)
        f.adapter.receipts[0](link, f.adapter.sent[0].sequence, ["code": 0])
        try f.driver.tick()
        #expect(f.samples == 1 && f.adapter.sent.count == 1)
    }

    @Test func queryChangesCannotCrossGrantsOrTriggerInspection() throws {
        let f = DashboardFixture()
        try f.driver.start(on: f.adapter, reserveMS: 0)
        try f.driver.tick(changed: true)
        try f.start()
        f.adapter.confirm(0)
        #expect(f.driver.state == .ready && f.samples == 0)
        f.driver.stop()
        try f.driver.inspectOnce(on: f.adapter)
        try f.driver.tick(changed: true)
        f.adapter.confirm(2)
        #expect(f.driver.state == .stopped && f.samples == 0 && f.adapter.sent.isEmpty)
    }

    @Test func sampleFinishingAtStreamDeadlineCannotRenewGrant() throws {
        for finish: UInt64 in [5999, 6000, 81420] {
            let f = DashboardFixture()
            try f.start()
            f.now = 5900
            f.onSample = { [unowned f] in f.now = finish }
            try f.driver.tick(changed: true)
            #expect(f.samples == 1)
            if finish == 5999 {
                let packet = try #require(f.adapter.sent.first)
                let link = try #require(f.adapter.connection)
                f.adapter.receipts[0](link, packet.sequence, ["code": 0])
                #expect(f.driver.metrics?.roundTripMS == 0)
                #expect(packet.bytes.range(of: Data("本次查询".utf8)) != nil)
            } else {
                #expect(f.driver.state == .stopped && f.adapter.sent.isEmpty && f.adapter.cancelled == 1)
            }
        }
    }

    @Test func delayedFirstSampleRequiresNewRead() throws {
        let f = DashboardFixture()
        try f.start()
        f.now = 81420
        try f.driver.tick(changed: true)
        #expect(f.driver.state == .stopped && f.adapter.sent.isEmpty && f.samples == 0)
    }

    // Synthetic callback timing constrained by the field totals, not a trace of the phone.
    // Drive the real queue from sensor events only, without assuming an iOS background timer.
    @Test func confirmedFramesDoNotDoubleCountUnchangedSourceSamples() throws {
        let adapter = FixtureDashboard()
        let link = try #require(adapter.connection)
        let origin = Date(timeIntervalSince1970: 1800000000)
        let binding = AABinding(selection: AASelection(runtime: "unit", session: "s1"), computer: "test")
        let account = AAAccount(token: "fixture", bindings: [binding], active: "unit")
        var timeline = AATimeline(status: .running, stateReceivedAt: origin)
        var monitor = SensorMonitor()
        var ms: UInt64 = 0
        func capture(_ counter: UInt32, at t: Double) {
            let reading = SensorReading(counter: counter, centiCelsius: 2571, pascals: 101920)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: t)), now: t)
        }
        for n in 1...3 { capture(UInt32(n), at: Double(n)) }
        let driver = DashboardDriver(allowed: { true }, sample: {
            (timeline, account, false, monitor)
        }, clock: {
            let delta = Double(ms) / 1000
            return (ms, origin.addingTimeInterval(delta), 3 + delta)
        })
        try driver.start(on: adapter, reserveMS: 0)
        #expect(driver.receipts(on: adapter) == nil)
        adapter.confirm(0)
        #expect(driver.receipts(on: adapter) == DashboardSession.Receipts())
        func acknowledge(_ index: Int) throws {
            try #require(adapter.sent.count == index + 1)
            let packet = adapter.sent[index]
            adapter.receipts[index](link, packet.sequence, ["code": 0])
        }
        try driver.tick()
        #expect(driver.receipts(on: adapter)?.frames == 0)
        try acknowledge(0)
        ms = 2000
        try driver.tick() // Same measurements with shorter remaining lifetimes.
        try acknowledge(1)
        let first = try #require(driver.receipts(on: adapter))
        #expect(first.summary == ["acknowledgedFrames": 2, "workbenchRefreshes": 1, "sensorSamples": 1])
        ms = 4000
        capture(4, at: 7) // Fresh sample, same numerical value.
        try driver.tick()
        timeline.stateReceivedAt = origin.addingTimeInterval(4) // Changed after packet creation.
        try acknowledge(2)
        #expect(driver.receipts(on: adapter)?.workbench == 1)
        #expect(driver.receipts(on: adapter)?.sensor == 2)
        ms = 6000
        try driver.tick()
        try acknowledge(3)
        let current = try #require(driver.receipts(on: adapter))
        #expect(current.summary == ["acknowledgedFrames": 4, "workbenchRefreshes": 2, "sensorSamples": 2])
        #expect(driver.receipts(on: FixtureDashboard()) == nil)
        #expect(adapter.sent.count == 4 && adapter.reads.count == 1)
        ms = 12000
        #expect(driver.receipts(on: adapter) == nil && driver.state == .stopped)
    }

    @Test func confirmationsExpireAndCannotCrossAuthorizations() throws {
        let f = DashboardFixture()
        try f.start()
        let link = try #require(f.adapter.connection)
        try f.driver.tick()
        let packet = try #require(f.adapter.sent.first)
        let ack = try #require(f.adapter.receipts.first)
        ack(UUID(), packet.sequence, ["code": 0])
        ack(link, packet.sequence + 1, ["code": 0])
        #expect(f.driver.receipts(on: f.adapter)?.frames == 0)
        ack(link, packet.sequence, ["code": 0])
        ack(link, packet.sequence, ["code": 0])
        #expect(f.driver.receipts(on: f.adapter)?.frames == 1)
        try f.start()
        ack(link, packet.sequence, ["code": 0])
        #expect(f.driver.receipts(on: f.adapter) == DashboardSession.Receipts())
        try f.driver.tick()
        f.adapter.reinstall(.aa)
        #expect(f.driver.receipts(on: f.adapter) == nil)
        #expect(f.driver.state == .stopped)
    }

    @Test func acknowledgementAtSensorExpiryDoesNotCountExpiredReading() throws {
        let adapter = FixtureDashboard()
        let link = try #require(adapter.connection)
        var ms: UInt64 = 0
        var monitor = SensorMonitor()
        let driver = DashboardDriver(allowed: { true }, sample: {
            (AATimeline(status: .unconfigured), AAAccount(), true, monitor)
        }, clock: {
            let delta = Double(ms) / 1000
            return (ms, Date(timeIntervalSince1970: 1800000000 + delta), 3 + delta)
        })
        try driver.start(on: adapter, reserveMS: 0)
        adapter.confirm(0)
        try driver.tick()
        let first = try #require(adapter.sent.first)
        adapter.receipts[0](link, first.sequence, ["code": 0])
        #expect(driver.receipts(on: adapter)?.sensor == 0)
        for n in 1...3 {
            let reading = SensorReading(counter: UInt32(n), centiCelsius: 2571, pascals: 101920)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: Double(n))), now: Double(n))
        }
        ms = 5000
        try driver.tick()
        try #require(adapter.sent.count == 2)
        ms = 10000
        adapter.receipts[1](link, adapter.sent[1].sequence, ["code": 0])
        #expect(driver.receipts(on: adapter)?.frames == 2)
        #expect(driver.receipts(on: adapter)?.sensor == 0)
    }

    @Test func publisherSwitchConsumesQueryAndUnacknowledgedSequences() throws {
        let adapter = FixtureDashboard()
        let counter = DashboardSequence(after: UInt32.max - 3)
        func publisher() -> DashboardDriver {
            DashboardDriver(allowed: { true }, sample: {
                (AATimeline(status: .unconfigured), AAAccount(), true, nil)
            }, sequences: counter)
        }
        let foreground = publisher(), background = publisher()
        for (i, driver) in [foreground, background, foreground].enumerated() {
            try driver.start(on: adapter, reserveMS: 0)
            adapter.confirm(i)
            try driver.tick()
            try #require(adapter.sent.count == i + 1)
            if i > 0 {
                let link = try #require(adapter.connection)
                adapter.receipts[i - 1](link, adapter.sent[i - 1].sequence, ["code": 0])
                #expect(driver.metrics == nil)
            }
            driver.stop()
        }
        #expect(adapter.reads.map { $0.sequence } == [UInt32.max - 2, .max, 2])
        #expect(adapter.sent.map { $0.sequence } == [UInt32.max - 1, 1, 3])
        for packet in adapter.sent {
            let data = try DashboardBridge.frame(["cmd": DashboardBridge.capabilities,
                "payload": ["data": "0|0|0|0|0"]], sequence: packet.sequence)
            #expect(data == packet.bytes)
        }
    }

    @Test func sensorOnlyDeliveryWithIrregularCallbacksAndNoBackgroundTimer() throws {
        let adapter = FixtureDashboard()
        let link = try #require(adapter.connection)
        var ms: UInt64 = 0
        var monitor = SensorMonitor()
        let origin = Date(timeIntervalSince1970: 1800000000)
        let driver = DashboardDriver(allowed: { true }, sample: {
            (AATimeline(status: .unconfigured), AAAccount(), true, monitor)
        }, clock: {
            let t = Double(ms) / 1000
            return (ms, origin.addingTimeInterval(t), t + 3)
        })
        func capture(_ count: UInt32, _ t: Double) {
            let reading = SensorReading(counter: count, centiCelsius: 2400 + Int(count), pascals: 101325)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -50, captured: t)), now: t)
        }
        // The phone entered the trial with an established near-range reading.
        for n in 1...3 { capture(UInt32(n), Double(n - 1)) }
        try driver.start(on: adapter, reserveMS: 50)
        adapter.confirm(0)
        var prior: UInt64 = 0, maxGap: UInt64 = 0, maxFrameGap: UInt64 = 0
        var lastFrame: UInt64?
        var frames = 0
        for i in 0..<191 {
            ms = 100 + UInt64(i) * 410 + (i >= 95 ? 1177 : 0)
            maxGap = max(maxGap, ms - prior)
            prior = ms
            capture(UInt32(i + 4), 3 + Double(ms) / 1000)
            #expect(monitor.gate.near)
            try driver.tick()
            guard adapter.sent.count != frames else { continue }
            if let lastFrame {
                #expect(ms - lastFrame >= 2000)
                maxFrameGap = max(maxFrameGap, ms - lastFrame)
            }
            lastFrame = ms
            let packet = try #require(adapter.sent.last)
            let body = "0|0|" + String(2404 + i) + "|101325|9950"
            #expect(packet.bytes.range(of: Data(body.utf8)) != nil)
            adapter.receipts[frames](link, packet.sequence, ["code": 0])
            #expect(driver.metrics?.workbenchAgeMS == nil && driver.metrics?.sensorAgeMS == 0)
            frames += 1
        }
        #expect(maxGap == 1587 && frames == 39 && maxFrameGap == 3227)
        // No keepalive while the process is suspended. A late event must not revive this grant.
        ms += DashboardSession.streamWindowMS
        capture(195, 3 + Double(ms) / 1000)
        try driver.tick()
        #expect(driver.state == .stopped && adapter.sent.count == frames)
    }

    @Test func timelyFramesKeepWorkbenchAliveButNeverRenewAnOldSensorSample() throws {
        let adapter = FixtureDashboard()
        var ms: UInt64 = 0
        let origin = Date(timeIntervalSince1970: 1800000000)
        let binding = AABinding(selection: AASelection(runtime: "unit", session: "s1"), computer: "test")
        let account = AAAccount(token: "fixture", bindings: [binding], active: "unit")
        var monitor = SensorMonitor()
        for count in 1...3 {
            let reading = SensorReading(counter: UInt32(count), centiCelsius: 2571, pascals: 101920)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: Double(count))), now: Double(count))
        }
        let driver = DashboardDriver(allowed: { true }, sample: {
            (AATimeline(status: .running, stateReceivedAt: origin), account, false, monitor)
        }, clock: {
            let delta = Double(ms) / 1000
            return (ms, origin.addingTimeInterval(delta), 3 + delta)
        })
        let link = try #require(adapter.connection)
        try driver.start(on: adapter, reserveMS: 0)
        adapter.confirm(0)
        // The radio stops delivering new samples while the application remains runnable.
        for step in 0...41 {
            ms = min(UInt64(step * 2000), 81420)
            try driver.tick(changed: true)
            let frame = try #require(adapter.sent.last)
            #expect(adapter.sent.count == step + 1)
            adapter.receipts[step](link, frame.sequence, ["code": 0])
            #expect(driver.metrics?.workbenchAgeMS == Int64(ms))
            #expect(driver.metrics?.sensorAgeMS == (ms < 10000 ? Int64(ms) : nil))
            if ms >= 10000 { #expect(frame.bytes.range(of: Data("|0|0|0".utf8)) != nil) }
        }
        for count in 4...6 {
            ms += 500
            let captured = 3 + Double(ms) / 1000
            let reading = SensorReading(counter: UInt32(count), centiCelsius: 2603, pascals: 101870)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: captured)), now: captured)
            try driver.tick(changed: true)
            let frame = try #require(adapter.sent.last)
            #expect((frame.bytes.range(of: Data("|2603|101870|".utf8)) != nil) == (count == 6))
            let receipt = try #require(adapter.receipts.last)
            receipt(link, frame.sequence, ["code": 0])
        }
    }

    @Test func foregroundTicksCoalesceAndRequireFreshGrantAfterLongGap() async throws {
        let f = DashboardFixture()
        let (events, wake) = AsyncStream<Void>.makeStream()
        let (waits, waiting) = AsyncStream<Void>.makeStream()
        var clock = events.makeAsyncIterator()
        var ready = waits.makeAsyncIterator()
        defer { wake.finish(); waiting.finish(); f.driver.stop() }
        try f.driver.startForeground(on: f.adapter, reserveMS: 50) {
            waiting.yield(())
            guard await clock.next() != nil else { throw CancellationError() }
        }
        _ = await ready.next()
        f.adapter.confirm(0)
        f.now = 2000
        wake.yield(())
        _ = await ready.next()
        #expect(f.samples == 1 && f.adapter.sent.count == 1)
        f.now = 4000
        wake.yield(())
        _ = await ready.next()
        #expect(f.samples == 1 && f.adapter.sent.count == 1)
        let link = try #require(f.adapter.connection)
        f.adapter.receipts[0](link, f.adapter.sent[0].sequence, ["code": 0])
        f.now = 6000
        wake.yield(())
        _ = await ready.next()
        #expect(f.samples == 2 && f.adapter.sent.count == 2)
        f.adapter.receipts[1](link, f.adapter.sent[1].sequence, ["code": 0])
        f.now = 12000
        wake.yield(())
        for _ in 0..<100 where f.driver.state == .ready { await Task.yield() }
        #expect(f.driver.state == .stopped && f.adapter.cancelled == 1)
        #expect(f.samples == 2 && f.driver.metrics == nil)
    }

    @Test func cancelledTimerCannotStopANewGrant() async throws {
        let f = DashboardFixture()
        let (signal, started) = AsyncStream<Void>.makeStream()
        var ready = signal.makeAsyncIterator()
        defer { started.finish(); f.driver.stop() }
        try f.driver.startForeground(on: f.adapter, reserveMS: 0) {
            started.yield(())
            try await Task.sleep(for: .seconds(10))
        }
        _ = await ready.next()
        try f.start()
        try f.driver.tick()
        await Task.yield()
        #expect(f.driver.state == .ready && f.samples == 1 && f.adapter.cancelled == 1)
    }

    @Test func staleOrConflictingReceiptCannotConfirmUpdate() throws {
        for response: Object in [["code": 0, "cmd": "dashboard_update"], ["code": 0, "error": "stale"],
                                 ["code": false], ["code": "0"], ["code": 0, "payload": ["value": 1]]] {
            let f = DashboardFixture()
            try f.start()
            try f.driver.tick()
            let link = try #require(f.adapter.connection)
            f.adapter.receipts[0](link, f.adapter.sent[0].sequence, response)
            #expect(f.driver.state == .rejected && f.driver.metrics == nil && f.adapter.cancelled == 1)
        }
    }

    @Test func transportExceptionClosesLease() throws {
        let f = DashboardFixture()
        try f.start()
        f.adapter.failSend = true
        do { try f.driver.tick(); Issue.record("Expected send failure") }
        catch DashboardBridge.Invalid.frame { }
        try f.driver.tick(changed: true)
        #expect(f.samples == 1 && f.adapter.cancelled == 1 && f.driver.state == .stopped)
    }
}
