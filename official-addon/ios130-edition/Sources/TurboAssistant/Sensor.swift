import Foundation
import CryptoKit
import CoreBluetooth
import Combine
import Darwin

public struct SensorReading: Equatable {
    public let counter: UInt32
    public let centiCelsius: Int
    public let pascals: Int
    public var caption: String {
        String(format: "SCADA\n温度：%.2f °C\n环境气压：%.2f kPa", Double(centiCelsius) / 100, Double(pascals) / 1000)
    }
}

struct SensorKey: Codable {
    let key, prefix: Data
    init(key: Data, prefix: Data) throws {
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

struct Proximity {
    var consecutive = 0, near = false
    var lastPacket: TimeInterval?, lastNear: TimeInterval?
    mutating func accept(rssi: Int, at now: TimeInterval) -> Bool {
        if let previous = lastPacket, now - previous >= 10 { consecutive = 0; near = false }
        lastPacket = now
        if near { near = rssi >= -76 }
        else { consecutive = rssi >= -70 ? consecutive + 1 : 0; near = consecutive >= 3 }
        if near { consecutive = 0; lastNear = now }
        return near
    }
}

public final class SensorScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published public private(set) var status = "未开始扫描"
    @Published public private(set) var reading: SensorReading?
    @Published public private(set) var active = false
    public var onCaption: ((String?) -> Void)?
    private var central: CBCentralManager?, timer: Timer?, config: SensorKey?, highWater: UInt32?
    private var gate = Proximity()
    private let store = ProtectedStore()

    public func configure(key: Data, prefix: Data) throws {
        let next = try SensorKey(key: key, prefix: prefix)
        stop()
        if try store.load(Int64.self, name: next.ledger) == nil {
            guard try store.load(SensorKey.self, name: "sensor")?.ledger != next.ledger else { throw AssistantError.invalidConfiguration }
            try store.save(Int64(-1), name: next.ledger)
        }
        try store.save(next, name: "sensor")
    }

    public func start() throws {
        stop()
        guard let config = try store.load(SensorKey.self, name: "sensor"),
              let saved = try store.load(Int64.self, name: config.ledger), (-1...Int64(UInt32.max)).contains(saved) else {
            throw AssistantError.invalidConfiguration
        }
        self.config = config
        highWater = UInt32(exactly: saved)
        active = true
        status = "等待蓝牙就绪"
        central = CBCentralManager(delegate: self, queue: .main)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.expire() }
    }

    public func stop() {
        active = false
        central?.stopScan(); central?.delegate = nil; central = nil
        timer?.invalidate(); timer = nil
        if gate.near { onCaption?(nil) }
        gate = Proximity(); reading = nil; config = nil; highWater = nil
        status = "未开始扫描"
    }

    private func expire() {
        guard let last = gate.lastNear else { return }
        let age = ProcessInfo.processInfo.systemUptime - last
        if age >= 10 {
            if gate.near { onCaption?(nil); gate.near = false; gate.consecutive = 0 }
            status = "读数已过期"
        }
        if age >= 30 { reading = nil; gate.lastNear = nil; status = "传感器已离开" }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard active, central === self.central else { return }
        if central.state == .poweredOn {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            status = "扫描中"
        } else if central.state != .unknown && central.state != .resetting {
            stop(); status = central.state == .unauthorized ? "蓝牙权限未授予" : "蓝牙不可用"
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard active, central === self.central, let config, (-127...20).contains(RSSI.intValue),
              let bytes = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let sample = try? config.decode(bytes), highWater.map({ sample.counter > $0 }) ?? true else { return }
        do { try store.save(Int64(sample.counter), name: config.ledger) }
        catch { stop(); status = "防重放计数保存失败，扫描已停止"; return }
        highWater = sample.counter
        let wasNear = gate.near
        if gate.accept(rssi: RSSI.intValue, at: ProcessInfo.processInfo.systemUptime) {
            reading = sample; status = "近距读数已认证"; onCaption?(sample.caption)
        } else if wasNear { status = "传感器已离开近距范围"; onCaption?(nil) }
    }
}
