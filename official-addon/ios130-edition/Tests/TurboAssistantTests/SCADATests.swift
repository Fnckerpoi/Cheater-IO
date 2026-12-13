import Foundation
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
