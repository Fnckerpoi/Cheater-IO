import Foundation
import CryptoKit
import Darwin

public struct SensorReading: Equatable {
    public let counter: UInt32
    public let centiCelsius: Int
    public let pascals: Int
    var temperature: String { String(format: "%.2f °C", Double(centiCelsius) / 100) }
    // Round pascals to the nearest 0.01 kPa, matching Android half-up ties.
    var pressure: String { String(format: "%.2f kPa", Double((pascals + 5) / 10) / 100) }
    public var caption: String { "SCADA\n温度：\(temperature)\n环境气压：\(pressure)" }
}

struct SensorKey: Codable {
    let key, prefix: Data
    // Older iOS records contain only the key and nonce prefix.
    private let calibration: SensorSettings?
    var settings: SensorSettings { calibration ?? SensorSettings() }
    var deviceID: String { prefix.map { String(format: "%02X", $0) }.joined() }

    init(key: Data, prefix: Data, settings: SensorSettings = SensorSettings()) throws {
        try settings.validate()
        calibration = settings
        guard key.count == 16, prefix.count == 8 else { throw AssistantError.invalidConfiguration }
        self.key = key
        self.prefix = prefix
    }
    var ledger: String { "counter-" + SHA256.hash(data: key + prefix).map { String(format: "%02x", $0) }.joined() }

    func decode(_ manufacturer: Data) throws -> SensorReading {
        let bytes = [UInt8](manufacturer)
        guard bytes.count == 24, bytes[0...2].elementsEqual([255, 255, 1]), key.count == 16, prefix.count == 8 else {
            throw AssistantError.invalidResponse
        }
        let counter = bytes[3..<7].reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        let nonce = try AES.GCM.Nonce(data: prefix + bytes[3..<7])
        let secret = SymmetricKey(data: key)
        // CryptoKit accepts only full-length tags. For the five-byte sample, derive
        // the CTR stream, then recompute and verify the protocol's 96-bit GCM tag.
        let pad = try AES.GCM.seal(Data(repeating: 0, count: 5), using: secret, nonce: nonce).ciphertext
        let plain = Data(zip(bytes[7..<12], pad).map { $0 ^ $1 })
        let tag = try AES.GCM.seal(plain, using: secret, nonce: nonce, authenticating: bytes[0..<7]).tag
        let correct = tag.withUnsafeBytes { expected in
            manufacturer.withUnsafeBytes { packet in timingsafe_bcmp(expected.baseAddress!, packet.baseAddress!.advanced(by: 12), 12) == 0 }
        }
        guard correct else { throw AssistantError.invalidResponse }
        let temp = Int(Int16(bitPattern: UInt16(plain[0]) << 8 | UInt16(plain[1])))
        let pressure = plain[2...4].reduce(0) { ($0 << 8) | Int($1) }
        guard (-4000...12500).contains(temp), (30000...120000).contains(pressure) else { throw AssistantError.invalidResponse }
        return SensorReading(counter: counter, centiCelsius: temp, pascals: pressure)
    }
}

struct SensorSample: Equatable {
    let reading: SensorReading
    let rssi: Int
    let captured: TimeInterval
}

enum SensorResult: Equatable {
    case valid(SensorSample), replay, rejected, storageFailure
}

// Each scan owns one session. All storage operations and authentication run
// serially, so concurrent bindings cannot roll back the same replay counter.
final class SensorSession {
    static let worker = DispatchQueue(label: "io.turboio.scada", qos: .userInitiated)
    private let config: SensorKey
    private let provisioning: SensorProvisioning
    private let started: TimeInterval
    private var last: TimeInterval
    private var failed = false

    init(config: SensorKey, provisioning: SensorProvisioning, started: TimeInterval) {
        self.config = config
        self.provisioning = provisioning
        self.started = started
        last = started
    }

    func process(_ data: Data, rssi: Int, captured: TimeInterval, now: TimeInterval) -> SensorResult {
        guard !failed else { return .storageFailure }
        guard captured >= started, captured >= last, captured <= now, now - captured < Proximity.staleAfter,
              (-127...20).contains(rssi), let reading = try? config.decode(data) else { return .rejected }
        do {
            let previous = try provisioning.counter(for: config)
            guard Int64(reading.counter) > previous else { return .replay }
            try provisioning.store.save(Int64(reading.counter), name: config.ledger)
        } catch {
            failed = true
            return .storageFailure
        }
        last = captured
        return .valid(SensorSample(reading: reading, rssi: rssi, captured: captured))
    }
}
