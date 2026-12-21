import SwiftUI

@MainActor struct SensorScreen: View {
    @ObservedObject var scanner: SensorScanner
    @Environment(\.scenePhase) private var scene
    @State private var key = ""
    @State private var prefix = ""
    @State private var settings = SensorSettings()
    @State private var message = ""
    @State private var clearing = false

    private var monitor: SensorMonitor { scanner.monitor }
    private var dirty: Bool { !key.isEmpty || !prefix.isEmpty || settings != scanner.settings }

    var body: some View {
        Form {
            Section {
                Label(scanner.status, systemImage: scanner.active ? "antenna.radiowaves.left.and.right" : "pause.circle")
                Button(action: toggleScan) {
                    Label(scanner.active ? "停止扫描" : "开始扫描", systemImage: scanner.active ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(scanner.active ? .red : .accentColor)
                .disabled(!scanner.active && (scanner.deviceID == nil || dirty))
                if !message.isEmpty { Text(message).font(.callout) }
            } header: { Text("ESP32-C3 · BMP280") } footer: {
                Text("保存配置并开始扫描后，可离开本页。普通扫描切后台暂停，返回自动恢复。无需蓝牙配对。")
            }
            #if os(iOS) && R3_SENSOR_ACTIVITY
            if #available(iOS 26.0, *), LiveSensorActivity.installed {
                Section("后台近距采样试验") {
                    Button("开启实时活动 · 120 秒") {
                        do {
                            try scanner.beginActivity { try LiveSensorActivity(onEnd: $0) }
                            message = ""
                        } catch { message = "请检查实时活动授权、蓝牙和设备解锁状态" }
                    }.disabled(!scanner.canStartActivity)
                    if let stats = scanner.liveStats {
                        LabeledContent("试验结果", value: stats.outcome.rawValue)
                        LabeledContent("前台 / 后台 / 返回（秒）",
                            value: String(format: "%.1f / %.1f / %.1f", stats.beforeDuration, stats.backgroundDuration, stats.afterDuration))
                        LabeledContent("后台通过认证", value: String(stats.authenticated))
                        LabeledContent("后台近距有效", value: String(stats.nearby))
                        LabeledContent("后台可供数", value: String(format: "%.3f 秒", stats.availableDuration))
                        LabeledContent("后台未满足近距", value: String(format: "%.3f 秒", stats.unavailableNear))
                        LabeledContent("后台样本过期", value: String(format: "%.3f 秒", stats.unavailableAge))
                        LabeledContent("后台近距最长静默", value: String(format: "%.3f 秒", stats.longestGap))
                        LabeledContent("含切换的最长样本年龄", value: String(format: "%.3f 秒", stats.maxAge))
                        LabeledContent("返回后近距恢复", value: stats.recovery.map { String(format: "%.3f 秒", $0) } ?? "未观测")
                    }
                    Text("保持解锁，前台约 20 秒、切到其他应用 80 秒、返回 20 秒。实时活动只显示最近近距样本的时间。后台不发送字幕或看板数据。点停止扫描、结束活动或受保护数据不可用时停止试验。")
                        .font(.footnote)
                }
            }
            #endif
            telemetry
            captions
            diagnostics
            configuration
        }
        .navigationTitle("FPS-SCADA 监控")
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: reload)
        .onDisappear(perform: resetInputs)
        .onChange(of: scene) { phase in
            if phase != .active { resetInputs() }
        }
    }

    private var telemetry: some View {
        Section("近距遥测") {
            if let reading = scanner.reading {
                LabeledContent("温度", value: reading.temperature)
                LabeledContent("环境气压", value: reading.pressure)
                LabeledContent("近距计数器", value: String(reading.counter))
                if let age = monitor.age {
                    Label("\(monitor.gate.stale ? "已过期" : monitor.gate.near ? "近距有效" : "已离开，仅供参考") · \(age) 秒前",
                          systemImage: monitor.gate.near ? "checkmark.circle.fill" : "clock")
                        .foregroundStyle(monitor.gate.near ? Color.green : Color.orange)
                }
            } else {
                Text(scanner.active ? "等待连续 3 个通过认证的近距广播" : "暂无近距读数")
                    .foregroundStyle(.secondary)
            }
            if scanner.active && !monitor.gate.near {
                ProgressView("连续达标 \(monitor.gate.consecutive) / 3", value: Double(monitor.gate.consecutive), total: 3)
            }
        }.monospacedDigit()
    }

    private var captions: some View {
        Section {
            LabeledContent("宿主字幕通道", value: scanner.hasCaptionHandler ? "已绑定" : "未绑定")
            Text(scanner.caption.state.rawValue)
            if let id = scanner.pendingClearID {
                Button("我已核实镜片字幕已清除") { _ = scanner.confirmClear(id) }
            }
        } header: { Text("镜片字幕") } footer: {
            Text("仅发送温度和环境气压。离开近距或 10 秒未收到近距读数时请求清屏，30 秒后移除本地读数。清屏确认后，下一条有效近距读数可恢复字幕。")
        }
    }

    private var diagnostics: some View {
        Section("扫描统计") {
            LabeledContent("设备 ID", value: scanner.deviceID.map { "•••• " + $0.suffix(4) } ?? "未配置")
            LabeledContent("进入 / 退出边界", value: "\(scanner.settings.threshold) / \(scanner.settings.exitThreshold) dBm")
            LabeledContent("最近有效 RSSI", value: monitor.latest.map { "\($0.rssi) dBm" } ?? "—")
            LabeledContent("已保存计数器", value: scanner.highWater.map { String($0) } ?? "—")
            LabeledContent("有效 / 重放 / 拒绝", value: "\(monitor.valid) / \(monitor.replayed) / \(monitor.rejected)")
            Button("刷新配置与计数器", action: reload).disabled(scanner.active || dirty)
        }.monospacedDigit()
    }

    private var configuration: some View {
        Section {
            Group {
                SecureField("AES-128 密钥（32 位十六进制）", text: $key)
                SecureField("Nonce 前缀（16 位十六进制）", text: $prefix)
                Stepper("进入阈值  \(settings.threshold) dBm", value: $settings.threshold, in: -100...0)
                Stepper("退出回差  \(settings.hysteresis) dB", value: $settings.hysteresis, in: 1...30)
                Text("连续 3 次达到 \(settings.threshold) dBm 时进入，低于 \(settings.exitThreshold) dBm 时退出。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("恢复默认阈值与回差") { settings = SensorSettings() }
                Button("保存到钥匙串", action: save).disabled(!dirty)
                if dirty { Button("放弃更改", action: resetInputs) }
            }.disabled(scanner.active)
            Button("清除传感器配置", role: .destructive) { clearing = true }
                .confirmationDialog("停止扫描并清除密钥和前缀？防重放记录将保留。", isPresented: $clearing, titleVisibility: .visible) {
                    Button("停止并清除", role: .destructive, action: clear)
                    Button("取消", role: .cancel) {}
                }
        } header: { Text("设备配置与 RSSI 标定") } footer: {
            Text("首次请填写两项凭据，之后留空可沿用已存值。扫描时不能修改配置。RSSI 需现场标定，不能直接换算为距离。")
        }
    }

    private func toggleScan() {
        message = ""
        if scanner.active { scanner.stop(); return }
        do { try scanner.start() }
        catch { message = "启动失败，请检查配置、钥匙串和防重放记录。" }
    }

    private func resetInputs() {
        key = ""
        prefix = ""
        settings = scanner.settings
    }

    private func reload() {
        do {
            try scanner.refreshConfiguration()
            resetInputs()
            message = ""
        } catch { message = "无法读取配置或防重放记录，扫描已禁用。" }
    }

    private func save() {
        do {
            try scanner.configure(keyText: key, prefixText: prefix, settings: settings)
            resetInputs()
            message = "配置已保存"
        } catch { message = "无法保存，请检查凭据格式、钥匙串及防重放记录。" }
    }

    private func clear() {
        do {
            try scanner.clearConfiguration()
            resetInputs()
            message = "防重放记录已保留"
        } catch { message = "清除失败，请检查钥匙串。" }
    }
}
