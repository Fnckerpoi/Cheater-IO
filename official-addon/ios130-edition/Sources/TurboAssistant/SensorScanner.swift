import Foundation
import Combine
import CoreBluetooth
import Darwin

private func sensorNow() -> TimeInterval {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
}

// CoreBluetooth has no public advertisement timestamp. Timestamp the callback
// before queueing decryption and Keychain I/O, away from UI thread stalls.
private final class SensorRadio: NSObject, CBCentralManagerDelegate {
    private let queue = DispatchQueue(label: "io.turboio.scada.ble")
    private var central: CBCentralManager?
    private weak var session: SensorSession?
    private let update: @MainActor (CBManagerState) -> Void
    private let deliver: @MainActor (SensorResult) -> Void

    init(session: SensorSession, update: @escaping @MainActor (CBManagerState) -> Void,
         deliver: @escaping @MainActor (SensorResult) -> Void) {
        self.session = session
        self.update = update
        self.deliver = deliver
        super.init()
        queue.async { self.central = CBCentralManager(delegate: self, queue: self.queue) }
    }

    func stop() {
        queue.async {
            self.central?.delegate = nil
            if self.central?.isScanning == true { self.central?.stopScan() }
            self.central = nil
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        let state = central.state
        if state == .poweredOn {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
        DispatchQueue.main.async { [update] in update(state) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let captured = sensorNow()
        guard central === self.central, let session,
              let bytes = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              bytes.starts(with: [0xff, 0xff, 1]) else { return }
        let rssi = RSSI.intValue
        SensorSession.worker.async { [weak session, deliver] in
            guard let session else { return }
            let result = session.process(bytes, rssi: rssi, captured: captured, now: sensorNow())
            DispatchQueue.main.async { deliver(result) }
        }
    }
}

@MainActor public final class SensorScanner: NSObject, ObservableObject {
    @Published public private(set) var status = "未开始扫描"
    @Published public private(set) var active = false
    @Published private(set) var monitor = SensorMonitor()
    @Published private(set) var caption = SensorCaption()
    @Published private(set) var deviceID: String?
    @Published private(set) var settings = SensorSettings()
    @Published private(set) var highWater: UInt32?
    public var reading: SensorReading? { monitor.reading }
    public var pendingClearID: UUID? { caption.pendingID }
    @Published private(set) var hasCaptionHandler = false
    public var onCaption: ((String?) -> Void)? {
        willSet { closeCaption() }
        didSet { hasCaptionHandler = onCaption != nil }
    }

    private var radio: SensorRadio?
    private var session: SensorSession?
    private var tickTimer: Timer?
    private var expiry: DispatchWorkItem?
    private let provisioning = SensorProvisioning(store: ProtectedStore())

    private func refresh(_ config: SensorKey?, counter: Int64?) {
        deviceID = config?.deviceID
        settings = config?.settings ?? SensorSettings()
        highWater = counter.flatMap(UInt32.init(exactly:))
    }

    func refreshConfiguration() throws {
        guard !active else { return }
        let (config, counter) = try SensorSession.worker.sync {
            let config = try provisioning.current()
            return try (config, config.map { try provisioning.counter(for: $0) })
        }
        refresh(config, counter: counter)
    }

    public func configure(key: Data, prefix: Data) throws {
        guard !active else { throw AssistantError.invalidConfiguration }
        let next = try SensorKey(key: key, prefix: prefix, settings: settings)
        try SensorSession.worker.sync { try provisioning.save(next) }
        try refreshConfiguration()
    }

    func configure(keyText: String, prefixText: String, settings: SensorSettings) throws {
        guard !active else { throw AssistantError.invalidConfiguration }
        try SensorSession.worker.sync {
            _ = try provisioning.save(keyText: keyText, prefixText: prefixText, settings: settings)
        }
        try refreshConfiguration()
    }

    func clearConfiguration() throws {
        stop()
        try SensorSession.worker.sync { try provisioning.clear() }
        refresh(nil, counter: nil)
        monitor = SensorMonitor()
        status = "已清除传感器配置"
    }

    public func start() throws {
        guard !active else { return }
        #if os(iOS)
        guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String,
              !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "宿主未声明蓝牙用途，无法启动"
            return
        }
        #endif
        let (config, saved) = try SensorSession.worker.sync {
            guard let config = try provisioning.current() else { throw AssistantError.invalidConfiguration }
            return try (config, provisioning.counter(for: config))
        }
        refresh(config, counter: saved)
        monitor = SensorMonitor()
        monitor.gate = Proximity(settings: config.settings)
        let scan = SensorSession(config: config, provisioning: provisioning, started: sensorNow())
        session = scan
        active = true
        status = "等待蓝牙就绪"
        radio = SensorRadio(session: scan, update: { [weak self, weak scan] state in
            guard let self, let scan, self.session === scan else { return }
            self.handle(state)
        }, deliver: { [weak self, weak scan] result in
            guard let self, let scan, self.session === scan else { return }
            self.receive(result)
        })
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.tick() }
        }
        tickTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handle(_ state: CBManagerState) {
        switch state {
        case .poweredOn: status = "正在扫描 BLE 广播"
        case .unknown: status = "等待蓝牙就绪"
        case .unauthorized: stop(); status = "未获蓝牙权限，请在系统设置中允许访问蓝牙"
        case .poweredOff: stop(); status = "蓝牙已关闭，请开启后重新扫描"
        case .resetting: stop(); status = "蓝牙已重置，请重新扫描"
        default: stop(); status = "此设备不支持蓝牙扫描"
        }
    }

    public func stop() {
        guard active else { return }
        session = nil
        active = false
        radio?.stop()
        radio = nil
        tickTimer?.invalidate()
        tickTimer = nil
        monitor.resetReadings()
        status = "扫描已停止"
        closeCaption()
    }

    private func receive(_ result: SensorResult) {
        let now = sensorNow()
        monitor.receive(result, now: now)
        if !monitor.gate.near { closeCaption() }
        if case .storageFailure = result {
            stop()
            status = "防重放计数读写失败，已停止扫描"
            return
        }
        guard case .valid(let sample) = result else { return }
        highWater = sample.reading.counter
        guard active, monitor.gate.near, monitor.reading == sample.reading, let onCaption else { return }
        let text = sample.reading.caption
        let sentAt = sensorNow()
        guard caption.offer(captured: sample.captured, now: sentAt) else { return }
        expiry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.tick() }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (sample.captured + Proximity.staleAfter - sentAt), execute: work)
        onCaption(text)
    }

    private func tick() {
        let now = sensorNow()
        monitor.tick(now)
        caption.tick(now)
        if !monitor.gate.near { closeCaption() }
    }

    private func closeCaption() {
        expiry?.cancel()
        expiry = nil
        guard caption.close(now: sensorNow()), let id = pendingClearID else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.pendingClearID == id else { return }
            self.caption.tick(sensorNow())
        }
        onCaption?(nil)
    }

    // A nil callback is only a request. Require confirmation from the operator
    // or a matching lens acknowledgement before offering another fresh sample.
    @discardableResult public func confirmClear(_ id: UUID) -> Bool {
        caption.confirm(id, now: sensorNow())
    }

    @discardableResult public func confirmClear() -> Bool {
        guard let id = pendingClearID else { return false }
        return confirmClear(id)
    }
}
