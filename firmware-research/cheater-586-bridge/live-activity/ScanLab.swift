import ActivityKit
import CoreBluetooth
import SwiftUI
import UIKit

// Dedicated lab app. Never connects to a peripheral or forwards a payload.
@MainActor final class ScanLab: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    @Published private(set) var status = "未开始"
    @Published private(set) var running = false
    @Published private(set) var trial = ComparisonTrial(live: false)
    private var reference: ComparisonTrial.Reference?
    private var radio: CBCentralManager?
    private var activity: Activity<ScanAttributes>?
    private var observer: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var lastPublish: TimeInterval?
    private var started: ContinuousClock.Instant?
    private var elapsed: TimeInterval {
        guard let started else { return 0 }
        let parts = started.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private var valid: Bool {
        guard let radio, radio.state == .poweredOn, radio.isScanning else { return false }
        if trial.mode == .ordinary { return Activity<ScanAttributes>.activities.isEmpty }
        guard let activity else { return false }
        return activity.activityState == .active || activity.activityState == .stale
    }

    func transition(background: Bool) {
        guard running else { return }
        guard started != nil else { if background { stop("请在前台启动") }; return }
        let ok = valid
        trial.transition(background: background, at: elapsed, valid: ok)
        if trial.receipt != nil { stop("本轮结束") }
    }

    func start(live: Bool) {
        guard !running, UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable else { return }
        guard Activity<ScanAttributes>.activities.isEmpty else { status = "请先结束已有实时活动再开始对照"; return }
        if live && !ActivityAuthorizationInfo().areActivitiesEnabled { status = "系统未允许实时活动"; return }
        guard !live || reference != nil else { status = "请先完成并保存同一进程内的普通扫描"; return }
        trial = ComparisonTrial(live: live, reference: reference)
        if !live { reference = nil }
        running = true
        lastPublish = nil
        status = "等待蓝牙就绪"
        radio = CBCentralManager(delegate: self, queue: .main)
        expiry = Task { [weak self] in
            for _ in 0..<150 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.running else { return }
                guard self.started != nil else { continue }
                let ok = self.valid
                if !self.trial.observe(at: self.elapsed, valid: ok) { self.stop("试验结束"); return }
            }
            self?.stop("未能按时完成")
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard running, central === radio, central.state != .unknown else { return }
        guard central.state == .poweredOn else { stop("蓝牙未就绪或未授权"); return }
        guard started == nil else { return }
        guard UIApplication.shared.applicationState == .active else { stop("需在前台启动"); return }
        if trial.mode == .live {
            do {
                let a = try Activity.request(attributes: ScanAttributes(),
                    content: ActivityContent(state: ScanState(), staleDate: nil), pushType: nil)
                activity = a
                guard a.activityState == .active else { stop("实时活动未生效"); return }
                observer = Task { [weak self] in
                    for await state in a.activityStateUpdates {
                        guard !Task.isCancelled, self?.activity?.id == a.id else { return }
                        if state == .dismissed || state == .ended { self?.stop("实时活动已关闭"); return }
                    }
                }
            } catch { stop("实时活动启动失败"); return }
        }
        started = .now
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        status = trial.mode == .live ? "实时活动对照组" : "普通扫描对照组"
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard running, started != nil, central === radio else { return }
        let time = elapsed
        guard valid else { stop("蓝牙或活动中断"); return }
        guard time < ScanTrial.limit else { stop("试验到期"); return }
        let phase = UIApplication.shared.applicationState
        guard phase != .inactive, (phase == .background) == (trial.measurement.phase == .background),
              let bytes = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              bytes.count == 24, bytes.starts(with: [255, 255, 1]),
              trial.receive(bytes, from: peripheral.identifier, at: time, valid: true) else { return }
        guard let activity, refresh == nil, time - (lastPublish ?? -10) >= 3 else { return }
        lastPublish = time
        let observed = Date()
        let state = ScanState(observedAt: observed)
        refresh = Task { [weak self] in
            guard !Task.isCancelled, self?.activity?.id == activity.id else { return }
            await activity.update(ActivityContent(state: state, staleDate: observed.addingTimeInterval(ScanState.lifetime)))
            if self?.activity?.id == activity.id { self?.refresh = nil }
        }
    }

    #if targetEnvironment(simulator)
    // No Bluetooth permission prompt and no real scan in the simulator self-test.
    func checkActivity() async {
        guard ProcessInfo.processInfo.arguments.contains("--check-activity") else { return }
        var events = [String]()
        let url = URL.documentsDirectory.appendingPathComponent("activity-check.json")
        do {
            for _ in 0..<50 where UIApplication.shared.applicationState != .active {
                try await Task.sleep(for: .milliseconds(100))
            }
            let a = try Activity.request(attributes: ScanAttributes(),
                content: ActivityContent(state: ScanState(), staleDate: nil), pushType: nil)
            events.append("requested")
            let time = Date()
            let state = ScanState(observedAt: time)
            await a.update(ActivityContent(state: state, staleDate: time.addingTimeInterval(10)))
            for _ in 0..<50 where a.content.state.observedAt == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if a.content.state.valid(at: Date()) { events.append("updated") }
            await a.end(nil, dismissalPolicy: .immediate)
            for _ in 0..<50 where a.activityState == .active { try? await Task.sleep(for: .milliseconds(100)) }
            if a.activityState == .ended || a.activityState == .dismissed { events.append("ended") }
        } catch { events.append(String(describing: error)) }
        try? JSONEncoder().encode(events).write(to: url, options: .atomic)
    }
    #endif

    func stop(_ message: String) {
        guard running else { return }
        if started != nil {
            let ok = valid
            let now = elapsed
            if trial.observe(at: now, valid: ok) { trial.stop(at: now) }
        }
        started = nil
        running = false
        radio?.delegate = nil
        if radio?.isScanning == true { radio?.stopScan() }
        radio = nil
        observer?.cancel(); observer = nil
        expiry?.cancel(); expiry = nil
        refresh?.cancel(); refresh = nil
        if let a = activity { Task { await a.end(nil, dismissalPolicy: .immediate) } }
        activity = nil
        if let receipt = trial.receipt, !receipt.continuity || receipt.radio.end == .interrupted {
            status = "观测中断，不能作为完整对照"
        } else { status = message }
    }

    func save() {
        guard !running, let receipt = trial.receipt, UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable else { return }
        let name = "r3-scan-" + receipt.mode.rawValue + ".json"
        do {
            try JSONEncoder().encode(receipt).write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name),
                                                    options: [.atomic, .completeFileProtection])
            if receipt.mode == .ordinary {
                reference = trial.reference
                guard reference != nil else { status = "已保存，但前台对照不足，请重测普通组"; return }
            }
            status = "已保存本机统计 · " + Date().formatted(date: .omitted, time: .standard)
        } catch { status = "记录保存失败，请重试" }
    }
}

@main struct RadioTrial: App {
    @StateObject private var lab = ScanLab()
    private func row(_ title: String, _ window: RadioBaseline.Counts) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title + " · 递增 / 回调", value: String(window.advances) + " / " + String(window.callbacks))
            Text(String(format: "观测 %.3f 秒 · 最长静默 %.3f 秒", Double(window.milliseconds) / 1000, Double(window.longestGapMS) / 1000))
                .font(.footnote).monospacedDigit()
        }
    }

    var body: some Scene {
        WindowGroup {
            Form {
                Section("FPS-SCADA · 后台广播试验") {
                    Text("仅统计匹配前缀的蓝牙广播，不连接设备。实时活动会在锁屏上显示最近广播时间。试验限时两分钟，系统挂起时会延迟停止。")
                    Text("先保存普通组，再测实时活动组。每轮前台 20 秒、后台 80 秒、返回 20 秒。两轮之间不要退出进程。")
                    Button("普通扫描") { lab.start(live: false) }.disabled(lab.running)
                    Button("扫描并开启实时活动") { lab.start(live: true) }.disabled(lab.running)
                    Button("停止试验", role: .destructive) { lab.stop("已停止") }.disabled(!lab.running)
                }
                Section("本轮记录") {
                    Text(lab.status)
                    let report = lab.trial.measurement.report
                    row("前台", report.before)
                    row("后台", report.background)
                    row("返回前台", report.returned)
                    LabeledContent("其他来源回调", value: String(lab.trial.measurement.otherSources))
                    if let result = lab.trial.receipt {
                        let label = result.mode == .live ? "实时活动" : "普通扫描"
                        Text(result.continuity && result.radio.end == .elapsed ? "已完成计时" : "样本不完整")
                        Button("保存" + label + "统计到手机临时目录") { lab.save() }
                    }
                    Text("普通组选取首个匹配来源，实时活动组只统计同一蓝牙标识。标识不写入文件。未验证温压或设备真实性。")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                lab.transition(background: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                lab.transition(background: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                lab.stop("受保护数据不可用")
            }
            #if targetEnvironment(simulator)
            .task { await lab.checkActivity() }
            #endif
        }
    }
}
