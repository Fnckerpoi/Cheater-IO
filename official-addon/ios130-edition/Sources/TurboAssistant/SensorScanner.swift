import Foundation
import Combine
import CoreBluetooth
import Darwin

func sensorNow() -> TimeInterval {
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

    typealias OpenRadio = (SensorSession, @escaping @MainActor (CBManagerState) -> Void,
                           @escaping @MainActor (SensorResult) -> Void) -> (() -> Void)?
    private let openRadio: OpenRadio
    private var stopRadio: (() -> Void)?
    private var foreground = true
    private var resumeScan = false
    private var acceptingSince: TimeInterval?
    private var session: SensorSession?
    private var tickTimer: Timer?
    private var expiry: DispatchWorkItem?
    private let provisioning: SensorProvisioning
    private var activity: (any SensorActivity)?
    private var activityID: UUID?
    private var deadline: TimeInterval?
    private var backgroundSince: TimeInterval?
    @Published private(set) var live = false
    @Published private(set) var liveStats: SensorActivityStats?
    var canStartActivity: Bool { foreground && active && acceptingSince != nil && !live }

    public override convenience init() {
        self.init(store: ProtectedStore()) { session, update, deliver in
            #if os(iOS)
            guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String,
                  !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            #endif
            let radio = SensorRadio(session: session, update: update, deliver: deliver)
            return { radio.stop() }
        }
    }

    init(store: SensorStorage, openRadio: @escaping OpenRadio) {
        provisioning = SensorProvisioning(store: store)
        self.openRadio = openRadio
        super.init()
    }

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

    // One foreground opt-in per background transition. Starting the radio trial alone never arms a link.
    private var pendingDashboard: (() throws -> Void)?
    private var backgroundDashboard: DashboardDriver?

    func backgroundReceipts(on adapter: DashboardTransport) -> DashboardSession.Receipts? {
        backgroundDashboard?.receipts(on: adapter)
    }

    func revokeBackgroundDashboard() {
        pendingDashboard = nil
        let previous = backgroundDashboard
        backgroundDashboard = nil
        previous?.stop()
    }

    func armBackgroundDashboard(on adapter: DashboardTransport, reserveMS: Int64,
                                authorized: @escaping @MainActor () -> Bool) throws {
        revokeBackgroundDashboard()
        guard foreground, live, active, let activityID, let deadline, sensorNow() < deadline,
              activity?.usable == true, authorized(), !adapter.updating,
              let connection = adapter.connection, let ownership = adapter.ownership,
              ownership.connection == connection, ownership.cards.contains(.scada),
              (0..<Int64(DashboardSession.streamWindowMS)).contains(reserveMS)
        else { throw AssistantError.invalidConfiguration }

        let driver = DashboardDriver(allowed: { [weak self, weak adapter] in
            guard let self, let adapter, self.activityID == activityID, self.live, self.active,
                  !self.foreground, self.backgroundSince != nil, sensorNow() < deadline,
                  self.activity?.usable == true, adapter.connection == connection,
                  adapter.ownership == ownership, !adapter.updating else { return false }
            return authorized()
        }, sample: { [weak self] in
            // Never capture the workbench, account, pairing code or any free text.
            (AATimeline(status: .unconfigured), AAAccount(), true, self?.monitor)
        }, requiredCard: .scada, sequences: .host)
        backgroundDashboard = driver
        pendingDashboard = { try driver.start(on: adapter, reserveMS: reserveMS) }
    }

    private func startArmedDashboard() {
        let start = pendingDashboard
        pendingDashboard = nil
        do { try start?() } catch { revokeBackgroundDashboard() }
    }

    private func deliverBackgroundSample(_ sample: SensorSample, near: Bool, wasNear: Bool) {
        guard let driver = backgroundDashboard, let since = backgroundSince, !foreground else { return }
        // A late pre-entry sample can invalidate the gate, but cannot supply a new reading.
        guard (!near && wasNear) || (near && sample.captured >= since) else { return }
        do { try driver.tick(changed: near != wasNear) }
        catch { revokeBackgroundDashboard() }
    }

    // A new activity may only attach to a powered-on scanner started by the user.
    func beginActivity(now: TimeInterval = sensorNow(),
                       create: (@escaping @MainActor () -> Void) throws -> any SensorActivity) throws {
        guard canStartActivity, now.isFinite else { throw AssistantError.invalidConfiguration }
        let id = UUID()
        let lease = try create { [weak self] in
            guard let self, self.activityID == id else { return }
            self.stop()
            self.status = "实时活动已结束，扫描已停止"
        }
        guard lease.usable else { lease.end(); throw AssistantError.invalidConfiguration }
        activityID = id
        activity = lease
        deadline = now + SensorActivityStats.duration
        liveStats = SensorActivityStats(started: now)
        live = true
        status = "实时活动试验中，最长 120 秒"
    }

    func protectedDataUnavailable() {
        if live { stop(); status = "设备受保护，试验已停止" }
    }

    @discardableResult func checkActivity(at now: TimeInterval) -> Bool {
        guard let deadline else { return foreground }
        let usable = activity?.usable == true
        guard now < deadline, usable else {
            let elapsed = usable && now >= deadline
            stop(at: now, completed: elapsed)
            status = elapsed ? "试验计时结束，扫描已停止" : "实时活动不可用，扫描已停止"
            return false
        }
        return true
    }

    func suspend() {
        guard foreground else { return }
        foreground = false
        guard active else { return }
        let now = sensorNow()
        if live {
            guard checkActivity(at: now) else { return }
            closeCaption()
            return
        }
        stop()
        resumeScan = true
        status = "已暂停，返回前台自动恢复"
    }

    func didEnterBackground() {
        guard !foreground, live, backgroundSince == nil else { return }
        let now = sensorNow()
        guard checkActivity(at: now) else { return }
        backgroundSince = now
        liveStats?.transition(background: true, at: now,
                              nearAtEntry: monitor.gate.near && monitor.reading != nil)
        startArmedDashboard()
    }

    func willEnterForeground() {
        revokeBackgroundDashboard()
        guard live, backgroundSince != nil else { return }
        let now = sensorNow()
        guard checkActivity(at: now) else { return }
        liveStats?.transition(background: false, at: now)
        backgroundSince = nil
    }

    func resume() {
        let restored = !foreground
        foreground = true
        if restored { revokeBackgroundDashboard() }
        if restored && live {
            let now = sensorNow()
            guard checkActivity(at: now) else { return }
            liveStats?.transition(background: false, at: now)
            backgroundSince = nil
            acceptingSince = now
            monitor.resetReadings()
            monitor.gate = Proximity(settings: settings)
        }
        guard resumeScan else { return }
        resumeScan = false
        do { try start() }
        catch { status = "恢复失败，请检查配置、钥匙串和防重放记录后重新扫描" }
    }

    public func start() throws {
        guard foreground, !active else { return }
        let (config, saved) = try SensorSession.worker.sync {
            guard let config = try provisioning.current() else { throw AssistantError.invalidConfiguration }
            return try (config, provisioning.counter(for: config))
        }
        refresh(config, counter: saved)
        monitor = SensorMonitor()
        monitor.gate = Proximity(settings: config.settings)
        let scan = SensorSession(config: config, provisioning: provisioning, started: sensorNow())
        session = scan
        status = "等待蓝牙就绪"
        stopRadio = openRadio(scan, { [weak self, weak scan] state in
            guard let self, let scan, self.session === scan else { return }
            self.handle(state)
        }, { [weak self, weak scan] result in
            guard let self, let scan, self.session === scan else { return }
            self.receive(result)
        })
        guard stopRadio != nil else {
            session = nil
            status = "宿主未声明蓝牙用途，无法启动"
            return
        }
        active = true
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.tick() }
        }
        tickTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handle(_ state: CBManagerState) {
        if state != .poweredOn {
            if live { stop(); status = "蓝牙不可用，试验已停止"; return }
            acceptingSince = nil
            monitor.resetReadings()
            monitor.gate = Proximity(settings: settings)
            closeCaption()
        }
        switch state {
        case .poweredOn:
            acceptingSince = sensorNow()
            status = "正在扫描 BLE 广播"
        case .unknown: status = "等待蓝牙就绪"
        case .unauthorized: stop(); status = "未获蓝牙权限，请在系统设置中允许访问蓝牙"
        case .poweredOff: status = "等待开启蓝牙，开启后自动恢复"
        case .resetting: status = "蓝牙重置中，等待恢复"
        default: stop(); status = "此设备不支持蓝牙扫描"
        }
    }

    public func stop() { stop(at: sensorNow(), completed: false) }

    private func stop(at time: TimeInterval, completed: Bool) {
        revokeBackgroundDashboard()
        if live {
            liveStats?.finish(at: time, completed: completed)
            activityID = nil
            deadline = nil
            backgroundSince = nil
            live = false
            activity?.end()
            activity = nil
        }
        if resumeScan { status = "扫描已停止" }
        resumeScan = false
        guard active else { return }
        acceptingSince = nil
        session = nil
        active = false
        stopRadio?()
        stopRadio = nil
        tickTimer?.invalidate()
        tickTimer = nil
        monitor.resetReadings()
        status = "扫描已停止"
        closeCaption()
    }

    private func receive(_ result: SensorResult) {
        let now = sensorNow()
        guard checkActivity(at: now) else { return }
        if case .valid(let sample) = result {
            guard let acceptingSince, sample.captured >= acceptingSince else { return }
        }
        let wasNear = monitor.gate.near
        monitor.receive(result, now: now)
        if !monitor.gate.near { closeCaption() }
        if case .storageFailure = result {
            stop()
            status = "防重放计数读写失败，已停止扫描"
            return
        }
        guard case .valid(let sample) = result else { return }
        highWater = sample.reading.counter
        let freshNear = monitor.gate.near && monitor.reading == sample.reading && monitor.gate.lastNear == sample.captured
        if live && monitor.latest == sample {
            if foreground || backgroundSince != nil {
                liveStats?.received(near: freshNear, at: now, captured: sample.captured)
            }
            if freshNear { activity?.publish(at: Date().addingTimeInterval(sample.captured - now)) }
            deliverBackgroundSample(sample, near: freshNear, wasNear: wasNear)
        }
        guard foreground, active, freshNear, let onCaption else { return }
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
        guard checkActivity(at: now) else { return }
        if live { liveStats?.advance(to: now) }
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
