import Foundation
import CoreBluetooth
import CryptoKit
import Testing
@testable import TurboAssistant

private final class MemorySensorStorage: SensorStorage {
    var values: [String: Data] = [:]
    var rejectWrites = false

    func load<T: Decodable>(_ type: T.Type, name: String) throws -> T? {
        try values[name].map { try JSONDecoder().decode(type, from: $0) }
    }

    func save<T: Encodable>(_ value: T, name: String) throws {
        if rejectWrites { throw AssistantError.invalidConfiguration }
        values[name] = try JSONEncoder().encode(value)
    }

    func removeSensor() throws { values[SensorProvisioning.item] = nil }
}

@Suite struct SCADATests {
    private let packet = Data([255,255,1,1,2,3,4,0xd5,0xa1,0x8d,0xf8,0x34,5,0xb5,0x91,0x5a,0xf4,0xd0,0xa3,0x40,0x6b,0xfe,0x43,0x24])
    private let key = Data(0..<16), prefix = Data(16..<24)
    private let reading = SensorReading(counter: 0x01020304, centiCelsius: 2345, pascals: 101325)

    @Test func provisioningAndCalibration() throws {
        let p = SensorProvisioning(store: MemorySensorStorage())
        let defaults = SensorSettings()
        #expect(throws: AssistantError.invalidConfiguration) { try p.save(keyText: "", prefixText: "", settings: defaults) }
        let hex = key.map { String(format: "%02X", $0) }.joined()
        let saved = try p.save(keyText: " \(hex) ", prefixText: "1011121314151617", settings: defaults)
        #expect(saved.key == key && saved.prefix == prefix)
        #expect(saved.deviceID == "1011121314151617")
        let adjusted = SensorSettings(threshold: -64, hysteresis: 4)
        let next = try p.save(keyText: "", prefixText: "", settings: adjusted)
        #expect(next.ledger == saved.ledger)
        #expect(try p.current()?.settings == adjusted)
        for bad in ["ff", String(repeating: "x", count: 32), String(repeating: "１", count: 32)] {
            #expect(throws: AssistantError.invalidConfiguration) { try p.save(keyText: bad, prefixText: "", settings: defaults) }
        }
        for invalid in [SensorSettings(threshold: -101), SensorSettings(threshold: 1), SensorSettings(hysteresis: 0), SensorSettings(hysteresis: 31)] {
            #expect(throws: AssistantError.invalidConfiguration) { try p.save(keyText: "", prefixText: "", settings: invalid) }
        }
        #expect(try p.current()?.settings == adjusted)
    }

    @Test func legacyRotationAndRemovalPreserveReplayProtection() throws {
        let storage = MemorySensorStorage()
        let p = SensorProvisioning(store: storage)
        try storage.save(["key": key, "prefix": prefix], name: SensorProvisioning.item)
        let first = try #require(try p.current())
        #expect(first.settings == SensorSettings())
        try storage.save(Int64(reading.counter), name: first.ledger)
        let second = try SensorKey(key: key, prefix: Data(17..<25))
        try p.save(second)
        #expect(try p.counter(for: second) == -1)
        try p.save(first)
        #expect(try p.counter(for: first) == Int64(reading.counter))
        try p.clear()
        #expect(try p.current() == nil)
        try p.save(first)
        let session = SensorSession(config: first, provisioning: p, started: 0)
        #expect(session.process(packet, rssi: -60, captured: 1, now: 1) == .replay)
        try p.clear()
        storage.values[first.ledger] = nil
        #expect(throws: AssistantError.invalidConfiguration) { try p.save(first) }
        for bad in [Int64(-2), Int64(UInt32.max) + 1] {
            try storage.save(bad, name: first.ledger)
            #expect(throws: AssistantError.invalidConfiguration) { try p.save(first) }
        }
        try storage.save("invalid", name: first.ledger)
        #expect(throws: (any Error).self) { try p.save(first) }
    }

    @Test func authenticationFreshnessAndDurability() throws {
        let storage = MemorySensorStorage()
        let p = SensorProvisioning(store: storage)
        let config = try SensorKey(key: key, prefix: prefix)
        try p.save(config)
        let session = SensorSession(config: config, provisioning: p, started: 5)
        for (time, now, rssi) in [(4.0,5.0,-60),(6,5,-60),(5,15,-60),(5,5,127),(5,5,-128)] {
            #expect(session.process(packet, rssi: rssi, captured: time, now: now) == .rejected)
        }
        #expect(session.process(packet.dropLast(), rssi: -60, captured: 5, now: 5) == .rejected)
        #expect(try p.counter(for: config) == -1)
        let valid = SensorSample(reading: reading, rssi: -60, captured: 6)
        #expect(session.process(packet, rssi: -60, captured: 6, now: 15.999) == .valid(valid))
        #expect(try p.counter(for: config) == Int64(reading.counter))
        #expect(session.process(packet, rssi: -60, captured: 5, now: 6) == .rejected)
        #expect(session.process(packet, rssi: -60, captured: 7, now: 7) == .replay)
        #expect(reading.caption == "SCADA\n温度：23.45 °C\n环境气压：101.33 kPa")
    }

    @Test func failedCommitNeverPublishes() throws {
        let storage = MemorySensorStorage()
        let p = SensorProvisioning(store: storage)
        let config = try SensorKey(key: key, prefix: prefix)
        try p.save(config)
        let session = SensorSession(config: config, provisioning: p, started: 0)
        storage.rejectWrites = true
        #expect(session.process(packet, rssi: -70, captured: 1, now: 1) == .storageFailure)
        storage.rejectWrites = false
        #expect(session.process(packet, rssi: -70, captured: 2, now: 2) == .storageFailure)
        #expect(try p.counter(for: config) == -1)
    }

    @Test func calibrationExpiryAndOrdering() {
        var gate = Proximity(settings: SensorSettings(threshold: -64, hysteresis: 4))
        for (index, rssi) in [-64,-64,-65,-64,-64,-64,-68,-69].enumerated() {
            let near = gate.accept(rssi: rssi, at: Double(index))
            #expect(near == (index == 5 || index == 6))
        }
        for _ in 0..<3 { _ = gate.accept(rssi: -45, at: 6.9, now: 8) }
        #expect(!gate.near && gate.consecutive == 0)
        gate.tick(15.999)
        #expect(!gate.stale)
        gate.tick(16)
        #expect(gate.stale && gate.lastNear == 6)
        gate.tick(36)
        #expect(gate.lastNear == nil)
        for _ in 0..<3 { _ = gate.accept(rssi: -40, at: 8) }
        #expect(!gate.near)
    }

    @Test func dualCardSnapshotUsesNearCaptureTimeAndRawUnits() {
        var monitor = SensorMonitor()
        let now = Date(timeIntervalSince1970: 1_700_000_004)
        let refreshed = Date(timeIntervalSince1970: 1_700_000_000.125)
        func encode(_ uptime: TimeInterval, aa: Date? = nil, failed: Bool = false) -> String? {
            DualCardSnapshot(status: .running, lastRefresh: aa, refreshFailed: failed, activeMonitor: monitor,
                             now: now, uptime: uptime)?.text
        }
        for t in [1.0, 2.0] {
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: t)), now: t)
        }
        #expect(encode(4) == nil)
        monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: 3)), now: 3.5)
        monitor.receive(.replay, now: 4)
        #expect(encode(4.25, aa: refreshed) == "C586/1|1700000000125|running|1700000002750|2345|101325")
        let sensorOnly = "C586/1|0|none|1700000002750|2345|101325"
        #expect(encode(4.25) == sensorOnly)
        #expect(encode(4.25, aa: refreshed, failed: true) == sensorOnly)
        #expect(encode(4.25, aa: now.addingTimeInterval(-90)) == sensorOnly)
        #expect(encode(2.99) == nil)
        #expect(encode(12.999) != nil)
        #expect(encode(13) == nil)
        #expect(encode(13, aa: refreshed) == "C586/1|1700000000125|running|0|0|0")
        let cold = SensorReading(counter: 123, centiCelsius: -750, pascals: 100001)
        monitor.receive(.valid(SensorSample(reading: cold, rssi: -55, captured: 5)), now: 5)
        #expect(encode(5) == "C586/1|0|none|1700000004000|-750|100001")
        monitor.receive(.valid(SensorSample(reading: reading, rssi: -90, captured: 6)), now: 6)
        #expect(monitor.reading != nil && !monitor.gate.near)
        #expect(encode(6) == nil)
    }

    @Test func delayedPresentationRemoteAndRejectedPacketsCannotRenew() {
        var monitor = SensorMonitor()
        for t in [1.0, 2.0, 3.0] {
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -60, captured: t)), now: t + 0.5)
        }
        #expect(monitor.reading == reading && monitor.gate.near)
        monitor.receive(.replay, now: 4)
        monitor.receive(.rejected, now: 5)
        monitor.receive(.valid(SensorSample(reading: reading, rssi: -77, captured: 6)), now: 6)
        #expect(!monitor.gate.near && monitor.gate.lastNear == 3)
        monitor.receive(.valid(SensorSample(reading: reading, rssi: -60, captured: 3)), now: 13)
        #expect(monitor.gate.stale && monitor.reading == reading)
        #expect(monitor.valid == 4 && monitor.replayed == 1 && monitor.rejected == 2)
        monitor.tick(33)
        #expect(monitor.reading == nil)
    }

    @Test func captionRequiresMatchingConfirmationAndFreshFacts() throws {
        var caption = SensorCaption()
        #expect((caption.offer(captured: 0, now: 10)) == false)
        #expect((caption.offer(captured: 0, now: 9.999)) == true)
        #expect((caption.close(now: 10)) == true)
        let first = try #require(caption.pendingID)
        #expect((caption.close(now: 11)) == false)
        caption.tick(17.999)
        #expect(caption.state == .requested)
        caption.tick(18)
        #expect(caption.state == .uncertain)
        #expect((caption.offer(captured: 18, now: 18)) == false)
        #expect((caption.confirm(first, now: 19)) == true)
        #expect((caption.offer(captured: 19, now: 20)) == false)
        #expect((caption.offer(captured: 20, now: 20)) == true)
        #expect((caption.close(now: 21)) == true)
        #expect((caption.confirm(first, now: 22)) == false)
        #expect(caption.pendingID != first && caption.state == .requested)
    }

    @MainActor private final class Lease: SensorActivity {
        var usable = true
        var ended = 0
        var published = 0
        func publish(at date: Date) { published += 1 }
        func end() { ended += 1 }
    }

    @MainActor private final class DashboardTrial {
        let radio: SensorScanner
        let lease = Lease()
        let adapter = FixtureDashboard()
        var permitted = true
        private let worker: SensorSession
        private let deliver: @MainActor (SensorResult) -> Void
        private let key = Data(0..<16), prefix = Data(16..<24)
        private var count: UInt32 = 0

        init() throws {
            var state: (@MainActor (CBManagerState) -> Void)?
            var callback: (@MainActor (SensorResult) -> Void)?
            var scan: SensorSession?
            radio = SensorScanner(store: MemorySensorStorage()) { s, status, sample in
                scan = s; state = status; callback = sample; return {}
            }
            try radio.configure(key: key, prefix: prefix)
            try radio.start()
            state?(.poweredOn)
            worker = try #require(scan)
            deliver = try #require(callback)
        }

        func arm() throws {
            try radio.armBackgroundDashboard(on: adapter, reserveMS: 50) { [weak self] in self?.permitted == true }
        }

        func enter() {
            radio.suspend()
            radio.didEnterBackground()
        }

        func broadcast(_ rssi: Int = -50, captured: TimeInterval? = nil, corrupt: Bool = false) throws {
            count += 1
            let header = Data([255, 255, 1]) + withUnsafeBytes(of: count.bigEndian) { Data($0) }
            let nonce = try AES.GCM.Nonce(data: prefix + header.suffix(4))
            let sealed = try AES.GCM.seal(Data([9, 41, 1, 139, 205]), using: SymmetricKey(data: key),
                                          nonce: nonce, authenticating: header)
            var packet = header + sealed.ciphertext + sealed.tag.prefix(12)
            if corrupt { packet[packet.count - 1] ^= 1 }
            deliver(worker.process(packet, rssi: rssi, captured: captured ?? sensorNow(), now: sensorNow()))
        }

        func acknowledge(_ index: Int) throws {
            let link = try #require(adapter.connection)
            try #require(adapter.receipts.indices.contains(index))
            adapter.receipts[index](link, adapter.sent[index].sequence, ["code": 0])
        }
    }

    @Test @MainActor func backgroundRearmPreservesSequenceOnSameLink() throws {
        let trial = try DashboardTrial()
        defer { trial.radio.stop() }
        try trial.radio.beginActivity { _ in trial.lease }
        let adapter = trial.adapter
        for pass in 0..<2 {
            try trial.arm()
            trial.enter()
            try #require(adapter.reads.count == pass + 1)
            adapter.confirm(pass)
            for _ in 0..<3 { try trial.broadcast() }
            try #require(adapter.sent.count == pass + 1)
            if pass == 1 {
                try trial.acknowledge(0) // The retired driver cannot consume the new receipt.
                #expect(adapter.reads[1].connection == adapter.reads[0].connection)
                #expect(adapter.reads[1].sequence > adapter.sent[0].sequence)
                #expect(adapter.sent[1].sequence > adapter.reads[1].sequence)
                #expect(adapter.sent[1].sequence != adapter.sent[0].sequence)
            }
            // First frame may have reached the glasses even without a returned acknowledgement.
            if pass == 1 { try trial.acknowledge(pass) }
            trial.radio.willEnterForeground()
            trial.radio.resume()
        }
    }

    @Test @MainActor func activityAloneNeverArmsDashboard() throws {
        let trial = try DashboardTrial()
        defer { trial.radio.stop() }
        #expect(throws: AssistantError.invalidConfiguration) { try trial.arm() }
        try trial.radio.beginActivity { _ in trial.lease }
        trial.permitted = false
        #expect(throws: AssistantError.invalidConfiguration) { try trial.arm() }
        trial.permitted = true
        trial.adapter.verifiedCards = [.aa]
        #expect(throws: AssistantError.invalidConfiguration) { try trial.arm() }
        trial.enter()
        for _ in 0..<3 { try trial.broadcast() }
        #expect(trial.radio.liveStats?.nearby == 1)
        #expect(trial.adapter.reads.isEmpty && trial.adapter.sent.isEmpty)
    }

    @Test @MainActor func authenticatedRadioFeedsOnlyAuthorizedBackgroundTemperature() throws {
        let trial = try DashboardTrial()
        defer { trial.radio.stop() }
        try trial.radio.beginActivity { _ in trial.lease }
        try trial.arm()
        let adapter = trial.adapter
        let queued = sensorNow()
        trial.radio.suspend()
        #expect(adapter.reads.isEmpty)
        trial.radio.didEnterBackground()
        trial.radio.didEnterBackground()
        try #require(adapter.reads.count == 1)
        adapter.confirm(0)
        try trial.broadcast(captured: queued)
        try trial.broadcast(corrupt: true)
        try trial.broadcast()
        #expect(adapter.sent.isEmpty && trial.radio.monitor.rejected == 1)
        try trial.broadcast()
        let first = try #require(adapter.sent.first)
        #expect(first.bytes.range(of: Data("0|0|2345|101325|".utf8)) != nil)
        try trial.acknowledge(0)
        #expect(trial.radio.backgroundReceipts(on: adapter)?.summary ==
            ["acknowledgedFrames": 1, "workbenchRefreshes": 0, "sensorSamples": 1])
        try trial.broadcast(-120)
        try #require(adapter.sent.count == 2)
        #expect(adapter.sent[1].bytes.range(of: Data("0|0|0|0|0".utf8)) != nil)
        try trial.acknowledge(1)
        #expect(trial.radio.backgroundReceipts(on: adapter)?.summary ==
            ["acknowledgedFrames": 2, "workbenchRefreshes": 0, "sensorSamples": 1])
        try trial.broadcast(); try trial.broadcast()
        #expect(adapter.sent.count == 2)
        try trial.broadcast()
        try #require(adapter.sent.count == 3)
        #expect(adapter.sent[2].bytes.range(of: Data("0|0|2345|101325|".utf8)) != nil)
        trial.radio.willEnterForeground()
        try trial.acknowledge(2)
        #expect(trial.radio.backgroundReceipts(on: adapter) == nil)
        trial.radio.resume()
        #expect(trial.radio.reading == nil && trial.radio.live)
        trial.enter()
        for _ in 0..<4 { try trial.broadcast() }
        #expect(adapter.reads.count == 1 && adapter.sent.count == 3 && adapter.cancelled == 1)
    }

    @Test @MainActor func backgroundExitWhileWaitingForAckFlushesWithoutAnotherSample() throws {
        for revoke in [false, true] {
            let trial = try DashboardTrial()
            defer { trial.radio.stop() }
            try trial.radio.beginActivity { _ in trial.lease }
            try trial.arm()
            trial.enter()
            let adapter = trial.adapter
            try #require(adapter.reads.count == 1)
            adapter.confirm(0)
            for _ in 0..<3 { try trial.broadcast() }
            try #require(adapter.sent.count == 1)
            try trial.broadcast(-120)
            #expect(adapter.sent.count == 1)
            if revoke { trial.permitted = false }
            try trial.acknowledge(0)
            if revoke {
                #expect(adapter.sent.count == 1 && adapter.cancelled == 1)
            } else {
                try #require(adapter.sent.count == 2)
                #expect(adapter.sent[1].bytes.range(of: Data("0|0|0|0|0".utf8)) != nil)
                try trial.acknowledge(0) // late duplicate cannot generate a new update
                try trial.acknowledge(1)
                #expect(adapter.sent.count == 2)
            }
        }
    }

    @Test @MainActor func activityDoesNotPublishWithoutCurrentSensorCard() throws {
        for reason in 0..<9 {
            let trial = try DashboardTrial()
            defer { trial.radio.stop() }
            try trial.radio.beginActivity { _ in trial.lease }
            try trial.arm()
            if reason == 0 { trial.adapter.reinstall(.scada) }
            trial.enter()
            let adapter = trial.adapter
            if reason == 0 { #expect(adapter.reads.isEmpty); continue }
            try #require(adapter.reads.count == 1)
            adapter.confirm(0, supported: reason != 1, missing: reason == 2 ? [.scada] : [],
                            omit: reason == 3 ? [.scada] : [])
            switch reason {
            case 4: trial.permitted = false
            case 5: adapter.connection = UUID()
            case 6: adapter.updating = true
            case 7: trial.radio.revokeBackgroundDashboard()
            case 8: trial.radio.protectedDataUnavailable()
            default: break
            }
            for _ in 0..<4 { try trial.broadcast() }
            #expect(adapter.sent.isEmpty)
        }
    }

    @Test @MainActor func backgroundRequiresAuthenticationAndFreshNearSamples() throws {
        var updates: (@MainActor (CBManagerState) -> Void)?
        var receive: (@MainActor (SensorResult) -> Void)?
        var session: SensorSession?
        let scanner = SensorScanner(store: MemorySensorStorage()) { s, state, sample in
            session = s; updates = state; receive = sample
            return {}
        }
        let lease = Lease()
        var captions = 0
        scanner.onCaption = { if $0 != nil { captions += 1 } }
        try scanner.configure(key: key, prefix: prefix)
        try scanner.start()
        #expect(!scanner.canStartActivity)
        updates?(.poweredOn)
        try scanner.beginActivity { _ in lease }
        scanner.suspend()
        scanner.resume() // A transient interruption is not background time.
        #expect(scanner.liveStats?.longestGap == 0)
        scanner.suspend()
        scanner.didEnterBackground()
        let worker = try #require(session)
        let send = try #require(receive)
        let stamp = sensorNow()
        let result = worker.process(packet, rssi: -50, captured: stamp, now: stamp)
        send(result)
        send(worker.process(packet, rssi: -50, captured: stamp, now: stamp))
        send(worker.process(packet.dropLast(), rssi: -50, captured: stamp, now: stamp))
        #expect(scanner.liveStats?.authenticated == 1 && scanner.liveStats?.nearby == 0)
        #expect(scanner.monitor.replayed == 1 && scanner.monitor.rejected == 1)
        for i in 1...2 {
            let count = reading.counter + UInt32(i)
            let header = Data([255,255,1,1,2,3,UInt8(truncatingIfNeeded: count)])
            let nonce = try AES.GCM.Nonce(data: prefix + header.suffix(4))
            let sealed = try AES.GCM.seal(Data([9,41,1,139,205]), using: SymmetricKey(data: key),
                                          nonce: nonce, authenticating: header)
            let bytes = header + sealed.ciphertext + sealed.tag.prefix(12)
            let capture = sensorNow()
            send(worker.process(bytes, rssi: -50, captured: capture, now: capture))
        }
        #expect(scanner.liveStats?.authenticated == 3 && scanner.liveStats?.nearby == 1)
        #expect(scanner.monitor.gate.near && scanner.reading?.pascals == 101325)
        #expect(scanner.reading?.centiCelsius == 2345 && lease.published == 1 && captions == 0)
        scanner.willEnterForeground()
        scanner.resume()
        #expect(scanner.active && scanner.live && scanner.reading == nil && !scanner.monitor.gate.near)
        send(result)
        #expect(scanner.reading == nil && scanner.monitor.gate.consecutive == 0)
        scanner.stop()
        #expect(lease.ended == 1 && !scanner.active)
    }

    @Test @MainActor func sensorLeaseStopsWithoutReopening() throws {
        for reason in 0..<7 {
            var signal: (@MainActor (CBManagerState) -> Void)?
            var deliver: (@MainActor (SensorResult) -> Void)?
            var closes = 0
            let scanner = SensorScanner(store: MemorySensorStorage()) { _, state, sample in
                signal = state; deliver = sample; return { closes += 1 }
            }
            try scanner.configure(key: key, prefix: prefix)
            try scanner.start()
            signal?(.poweredOn)
            let lease = Lease(), now = sensorNow()
            var dismissed: (@MainActor () -> Void)?
            try scanner.beginActivity(now: now) { close in dismissed = close; return lease }
            #expect(!scanner.canStartActivity)
            scanner.suspend()
            scanner.didEnterBackground()
            #expect(scanner.active && scanner.live)
            switch reason {
            case 0: scanner.protectedDataUnavailable()
            case 1: dismissed?()
            case 2: signal?(.poweredOff)
            case 3: deliver?(.storageFailure)
            case 4: lease.usable = false; deliver?(.rejected)
            case 5:
                #expect(scanner.checkActivity(at: now + 119.999))
                #expect(!scanner.checkActivity(at: now + 120))
            default: scanner.stop()
            }
            scanner.resume()
            #expect(!scanner.active && !scanner.live && scanner.reading == nil)
            #expect(lease.ended == 1 && closes == 1)
            try scanner.start()
            signal?(.poweredOn)
            dismissed?()
            #expect(scanner.active && !scanner.live)
            scanner.stop()
        }
    }

    @Test func activityStatsRequireCompleteSingleWindowAndRecovery() {
        func trial(entry: Double = 20, exit: Double = 100, reference: Bool = true,
                   recovered: Bool = true, repeated: Bool = false, completed: Bool = true) -> SensorActivityStats {
            var stats = SensorActivityStats(started: 500)
            if reference { stats.received(near: true, at: 500 + entry - 1) }
            stats.transition(background: true, at: 500 + entry)
            stats.transition(background: true, at: 500 + entry + 0.5)
            for t in stride(from: entry + 1, to: exit, by: 2) {
                stats.received(near: true, at: 500 + t)
            }
            stats.transition(background: false, at: 500 + exit)
            stats.transition(background: false, at: 500 + exit + 0.25)
            if recovered { stats.received(near: true, at: 500 + exit + 1) }
            if repeated {
                stats.transition(background: true, at: 605)
                stats.transition(background: false, at: 606)
            }
            stats.finish(at: 625, completed: completed)
            return stats
        }
        let good = trial()
        #expect(good.beforeDuration == 20 && good.backgroundDuration == 80 && good.afterDuration == 20)
        #expect(good.recovery == 1 && good.nearby == 40 && good.maxAge == 2 && good.outcome == .passed)
        #expect(trial(entry: 15, exit: 100).outcome == .passed)
        #expect(trial(entry: 25, exit: 100).outcome == .passed)
        #expect(trial(entry: 26).outcome == .timing)
        #expect(trial(exit: 104, recovered: false).outcome == .noRecovery)
        #expect(trial(reference: false).outcome == .noReference)
        #expect(trial(repeated: true).outcome == .repeated)
        #expect(trial(completed: false).outcome == .interrupted)
    }

    @Test func activityStatsIncludeCaptureDelayAndBothTransitions() {
        func trial(before: Double = 19, lag: Double = 0, returned: Double = 101) -> SensorActivityStats {
            var stats = SensorActivityStats()
            stats.received(near: true, at: before)
            stats.transition(background: true, at: 20)
            stats.received(near: true, at: 20.5, captured: 19.9) // Queued before entering background.
            for t in stride(from: 21.0, through: 96.0, by: 5.0) {
                stats.received(near: true, at: t, captured: t == 46 ? t - lag : t)
            }
            stats.transition(background: false, at: 100)
            stats.received(near: true, at: 100.5, captured: 99.8) // Not a fresh return.
            stats.received(near: true, at: returned)
            stats.finish(at: 120, completed: true)
            return stats
        }
        let ok = trial(lag: 4.99)
        #expect(ok.authenticated == 16 && ok.nearby == 16 && ok.recovery == 1)
        #expect(ok.outcome == .passed)
        let delayed = trial(lag: 5)
        #expect(delayed.longestGap == 5 && delayed.maxAge == 10 && delayed.outcome == .stale)
        #expect(trial(before: 11).outcome == .stale)
        #expect(trial(returned: 106).outcome == .stale)
    }

    @Test func briefProximityLossIsNotContinuousSupply() {
        var stats = SensorActivityStats(started: 500)
        stats.received(near: true, at: 519)
        stats.transition(background: true, at: 520)
        for second in 521..<600 {
            // A weak authenticated packet exits immediately. Three strong packets are needed to re-enter.
            stats.received(near: !(550...552).contains(second), at: Double(second))
        }
        stats.transition(background: false, at: 600)
        stats.received(near: true, at: 601)
        stats.finish(at: 620, completed: true)
        #expect(stats.authenticated == 79 && stats.nearby == 76)
        #expect(stats.longestGap == 4 && stats.maxAge == 4)
        #expect(stats.unavailableNear == 3 && stats.unavailableAge == 0)
        #expect(stats.availableDuration == 77 && stats.outcome == .lostProximity)
    }

    @Test func supplyCountsOnlyBackgroundAndExpiresFromCapture() {
        var stats = SensorActivityStats()
        stats.received(near: true, at: 19, captured: 17)
        stats.transition(background: true, at: 20)
        stats.advance(to: 26)
        stats.advance(to: 29)
        stats.received(near: true, at: 31, captured: 30)
        stats.received(near: false, at: 35)
        stats.advance(to: 41)
        stats.received(near: true, at: 42)
        stats.transition(background: false, at: 44)
        stats.finish(at: 60, completed: false)
        #expect(stats.unavailableAge == 4 && stats.unavailableNear == 7)
        #expect(stats.availableDuration == 13 && stats.backgroundDuration == 24)
        #expect(stats.outcome == .interrupted)
    }

    @Test func backgroundStartsWithActualGateAndIgnoresOldDeliveries() {
        var stats = SensorActivityStats()
        stats.received(near: true, at: 19)
        stats.transition(background: true, at: 20, nearAtEntry: false)
        stats.received(near: true, at: 21, captured: 19.5)
        stats.transition(background: true, at: 22)
        stats.received(near: true, at: 23)
        stats.transition(background: false, at: 25)
        stats.advance(to: 30)
        #expect(stats.authenticated == 1 && stats.nearby == 1)
        #expect(stats.unavailableNear == 3 && stats.availableDuration == 2)
    }

    @Test func queuedWeakPacketCanClearAvailabilityWithoutCountingAsBackground() {
        var stats = SensorActivityStats()
        stats.received(near: true, at: 19)
        stats.transition(background: true, at: 20)
        stats.received(near: false, at: 20.5, captured: 19.75)
        stats.received(near: true, at: 22, captured: 19.9)
        stats.received(near: true, at: 23)
        stats.transition(background: false, at: 25)
        #expect(stats.authenticated == 1 && stats.nearby == 1)
        #expect(stats.availableDuration == 2.5 && stats.unavailableNear == 2.5)
    }

    @Test func backgroundSupplyMatchesSnapshotAtEveryHalfSecond() {
        var stats = SensorActivityStats()
        var monitor = SensorMonitor()
        var eligible: Double = 0
        for index in 0..<200 {
            let t = Double(index) / 2
            if index == 40 { stats.transition(background: true, at: t, nearAtEntry: monitor.gate.near) }
            if index == 68 || index == 96 {
                monitor.receive(.replay, now: t)
            } else if !(100...130).contains(index) {
                let sample = SensorSample(reading: reading, rssi: index == 67 ? -120 : -45, captured: t)
                monitor.receive(.valid(sample), now: t)
                stats.received(near: monitor.gate.near, at: t)
            }
            guard index >= 40 else { continue }
            let snapshot = DualCardSnapshot(status: .unknown, lastRefresh: nil, refreshFailed: true,
                activeMonitor: monitor, now: Date(timeIntervalSince1970: 1800000000 + t), uptime: t)
            if snapshot?.hasSensor == true { eligible += 0.5 }
        }
        stats.transition(background: false, at: 100)
        #expect(stats.availableDuration == eligible && eligible == 71)
        #expect(stats.unavailableAge == 6 && stats.unavailableNear == 3)
    }

    @Test func incompleteActivityRetainsOnlyMeasuredTime() {
        var stats = SensorActivityStats()
        stats.transition(background: true, at: 20)
        stats.advance(to: 45)
        stats.finish(at: 60, completed: false)
        let snapshot = stats
        stats.transition(background: false, at: 65)
        stats.received(near: true, at: 70)
        stats.finish(at: 120, completed: true)
        #expect(stats == snapshot && stats.outcome == .interrupted)
        #expect(stats.backgroundDuration == 40 && stats.longestGap == 40 && stats.afterDuration == 0)
    }

    @Test func backgroundGapIncludesTailButNotForeground() {
        var stats = SensorActivityStats()
        stats.transition(background: true, at: 10)
        stats.received(near: true, at: 10.5)
        stats.received(near: false, at: 15)
        stats.transition(background: false, at: 20.5)
        stats.advance(to: 100)
        #expect(stats.longestGap == 10 && stats.authenticated == 2 && stats.nearby == 1)
    }

    @Test @MainActor func foregroundResumesOnlyRequestedScan() throws {
        var openings = 0, closings = 0
        var update: (@MainActor (CBManagerState) -> Void)?
        var receive: (@MainActor (SensorResult) -> Void)?
        let scanner = SensorScanner(store: MemorySensorStorage()) { _, state, deliver in
            openings += 1
            update = state
            receive = deliver
            return { closings += 1 }
        }
        try scanner.configure(key: key, prefix: prefix)
        scanner.suspend()
        scanner.resume()
        #expect(!scanner.active && openings == 0)
        try scanner.start()
        try scanner.start()
        let old = try #require(update)
        let oldSample = try #require(receive)
        old(.poweredOn)
        old(.poweredOff)
        #expect(scanner.active && closings == 0)
        old(.poweredOn)
        #expect(scanner.status == "正在扫描 BLE 广播")
        scanner.suspend()
        scanner.suspend()
        #expect(!scanner.active && closings == 1)
        scanner.resume()
        scanner.resume()
        #expect(scanner.active && openings == 2)
        old(.unauthorized)
        oldSample(.storageFailure)
        #expect(scanner.active)
        scanner.stop()
        scanner.suspend()
        scanner.resume()
        #expect(!scanner.active && openings == 2 && closings == 2)
        try scanner.start()
        receive?(.storageFailure)
        scanner.suspend()
        scanner.resume()
        #expect(!scanner.active && openings == 3 && closings == 3)
        try scanner.start()
        scanner.suspend()
        try scanner.clearConfiguration()
        scanner.resume()
        #expect(!scanner.active && scanner.deviceID == nil && openings == 4 && closings == 4)
    }

    @Test func continuingFreshSamplesDoNotTimeOutAfterAnHour() {
        var monitor = SensorMonitor()
        var caption = SensorCaption()
        for index in 0...750 {
            let time = Double(index * 5)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: time)), now: time)
            if monitor.gate.near { _ = caption.offer(captured: time, now: time) }
        }
        #expect(caption.state == .submitted && monitor.gate.near)
        monitor.tick(3759.999)
        #expect(monitor.gate.near)
        monitor.tick(3760)
        #expect(!monitor.gate.near && monitor.gate.stale)
    }
}
