import Foundation

// RadioBaseline is shared with the standalone ScanLab in ScanTrial.swift.

#if os(iOS) && R3_RADIO_CHECK
import CoreBluetooth
import SwiftUI
import UIKit

@MainActor enum LabReceipt {
    static func preview(_ sample: R3CardSample) -> [String: Bool] {
        ["workbench": sample.status != nil, "sensor": sample.reading != nil]
    }

    static func save<T: Encodable>(_ value: T, as name: String) -> String {
        guard UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable,
              Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) else { return "仅限已解锁的研究版前台" }
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
            return "已保存本机临时记录 · " + Date().formatted(date: .omitted, time: .standard)
        } catch { return "保存失败，请重试" }
    }
}

@MainActor final class BaselineRadio: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    @Published private(set) var measurement = RadioBaseline()
    @Published private(set) var running = false
    @Published private(set) var status = "未开始"
    private var radio: CBCentralManager?
    private var started: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var elapsed: TimeInterval {
        guard let started else { return 0 }
        let parts = started.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    func start() {
        guard !running, UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable,
              Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]),
              let usage = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String,
              !usage.isEmpty, (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("bluetooth-central") == true
        else { status = "当前环境不满足蓝牙实验条件"; return }
        measurement = RadioBaseline()
        status = "等待蓝牙就绪"
        running = true
        radio = CBCentralManager(delegate: self, queue: .main)
        timer = Task { [weak self] in
            for _ in 0..<150 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.running else { return }
                if !self.measurement.tick(self.elapsed) { self.stop(); return }
            }
            self?.stop(.unavailable)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard running, central === radio, central.state != .unknown else { return }
        guard central.state == .poweredOn else { stop(.unavailable); return }
        guard started == nil else { return }
        guard UIApplication.shared.applicationState == .active else { stop(.unavailable); return }
        started = .now
        status = "普通扫描中"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard running, started != nil, radio === central else { return }
        let time = elapsed
        guard time < ScanTrial.limit else { stop(); return }
        let phase = UIApplication.shared.applicationState
        guard phase != .inactive, (phase == .background) == (measurement.phase == .background),
              let bytes = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              bytes.count == 24, bytes.starts(with: [255, 255, 1]) else { return }
        measurement.receive(bytes, from: peripheral.identifier, at: time)
    }

    func transition(background: Bool) {
        guard running else { return }
        guard started != nil else { if background { stop(.unavailable) }; return }
        measurement.transition(background: background, at: elapsed)
        if measurement.report.end != nil { stop() }
    }

    func stop(_ reason: RadioBaseline.End = .stopped) {
        guard running else { return }
        timer?.cancel(); timer = nil
        radio?.delegate = nil
        if radio?.isScanning == true { radio?.stopScan() }
        radio = nil
        measurement.finish(reason, at: elapsed)
        started = nil
        running = false
        switch measurement.report.end {
        case .elapsed: status = "本轮结束"
        case .interrupted: status = "再次切后台，本轮提前结束"
        case .unavailable: status = "未获授权或蓝牙不可用"
        default: status = "已提前停止"
        }
    }
}

@MainActor struct RadioBaselineSection: View {
    @StateObject private var radio = BaselineRadio()
    @ObservedObject var sensor: SensorScanner
    @State private var saved = ""
    let eligible: () -> Bool

    private func row(_ label: String, _ counts: RadioBaseline.Counts) -> some View {
        VStack(alignment: .leading) {
            Text(label + " · " + String(counts.milliseconds / 1000) + " 秒")
            Text("回调 \(counts.callbacks) · 递增 \(counts.advances) · 最长静默 \(counts.longestGapMS) ms")
                .font(.footnote).monospacedDigit()
        }
    }

    var body: some View {
        Section("FPS-SCADA · 后台广播对照") {
            Text("只计广播次数和间隔，不解密、不连接外设、不写眼镜。前台 20 秒，切后台 80 秒，再回前台 20 秒。系统挂起可能推迟停止，120 秒后不计数。")
                .font(.footnote).foregroundStyle(.secondary)
            Text(radio.status)
            if radio.running || radio.measurement.report.end != nil {
                row("前台", radio.measurement.report.before)
                row("后台", radio.measurement.report.background)
                row("返回前台", radio.measurement.report.returned)
            }
            if radio.running {
                Button("停止本轮", role: .destructive) { radio.stop() }
            } else {
                if sensor.active { Text("请先停止现有温压扫描，避免影响对照。") }
                Button("开始 120 秒普通扫描（含后台）") {
                    guard eligible(), !sensor.active else { return }
                    saved = ""
                    radio.start()
                }.disabled(sensor.active)
                if radio.measurement.report.end != nil {
                    Button("仅保存本轮统计到手机临时目录") {
                        saved = LabReceipt.save(radio.measurement.report, as: "r3-radio-baseline.json")
                    }
                }
                if !saved.isEmpty { Text(saved).font(.footnote) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in radio.transition(background: true) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in radio.transition(background: false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in radio.stop() }
        .onChange(of: sensor.active) { active in if active { radio.stop() } }
        .onDisappear { radio.stop() }
    }
}
#endif
