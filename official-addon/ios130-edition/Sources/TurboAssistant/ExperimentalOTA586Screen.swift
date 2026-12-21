#if os(iOS)
#if CHEATER_OTA586
import SwiftUI

// Experimental T10813 (R3 layout1) flash section: stage the verified ZIP, run
// version/battery/idle probes, authorize the byte-exact gate once, then watch
// the official host push slices and release after a verified fresh boot.
struct OTA586FlashSection: View {
    @ObservedObject var flash: OTAFlashModel
    let active: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var confirmation = ""
    @State private var showRisk = false
    @State private var confirmedFor: OTAFlashModel.Confirmation?

    private func clearConfirmation() {
        confirmation = ""
        confirmedFor = nil
        showRisk = false
    }

    var body: some View {
        Section("T10813 实验固件（R3 布局包）") {
            LabeledContent("预检版", value: "15")
            if let counts = flash.status["guard"] as? [String: Any],
               let blocked = counts["blockedCalls"] as? Int, blocked > 0 {
                LabeledContent("本次启动累计拦截", value: "\(blocked) 次")
                if let capacity = counts["blockedCapacityRequests"] as? Int, capacity > 0 {
                    Text("本次启动曾拦截容量检查请求。若官方页同时提示空间不足，请先停止安装，不能据此判断眼镜剩余空间。").font(.footnote).foregroundStyle(.orange)
                }
                if let feed = flash.status["feed"] as? [String: Any],
                   let queries = feed["firmwareQueries"] as? Int, queries == 0 {
                    Text("本机更新源尚未收到固件查询。请先核对版本查询结果，无需重复导入。").font(.footnote)
                }
            }
            LabeledContent("门禁构建", value: flash.hostMatches ? "已启用" : "未启用")
            if flash.unresolved {
                Text("无法确认上次传输已结束，已阻止授权。请先核对眼镜状态。")
                    .foregroundStyle(.red)
            }
            LabeledContent("更新源监听", value: flash.feedHealthy ? "健康" : "未就绪")
            LabeledContent("候选只下载", value: flash.feedArmed ? "已准备" : "未准备")
            if flash.feedArmed {
                LabeledContent("只下载剩余时间", value: "\(flash.remaining) 秒")
            }
            LabeledContent("传输钩子", value: flash.transportReady ? "已就绪" : "未就绪")
            LabeledContent("官方自动更新", value: flash.autoUpdateText)
            if !flash.autoUpdateDisabled {
                Text("插件无法确认自动更新已关闭。请在实验版固件页核对，未确认前不能授权刷写。").font(.footnote)
            }
            if !active { Text("当前窗口未激活，请返回前台后重试。").foregroundStyle(.orange) }
            LabeledContent("设备号", value: flash.capturedDevice.isEmpty
                ? "未捕获（先开实验版固件页）" : String(flash.capturedDevice.suffix(8)))
            Text("仅接受已审核的 T10813-CROWN-R3-layout1-lab.zip（11,382,975 字节）。先关闭自动更新，再通过实验版固件页核对下载结果。")
                .font(.footnote)
            Button(flash.importing ? "正在验证 ZIP…" : "导入手机中的候选 ZIP") {
                guard active, let url = TIOOTA586DeliveredArchiveURL() else { return }
                flash.select(.success(url))
            }.disabled(!flash.canImport || !active)
            Button("从文件 App 另选候选 ZIP") { picking = true }
                .disabled(!flash.canImport || !active)
            if !flash.stagedName.isEmpty {
                Label("已导入 \(flash.stagedName)", systemImage: "checkmark.seal.fill")
            } else if !flash.feedArmed && flash.stage == 0 {
                Text("先导入候选，验证通过后才能准备只下载。下方的离线比对不会导入。").font(.footnote)
            }
            Button(flash.preparing ? "正在准备只下载…" : "准备只下载") { flash.prepareDownload() }
                .disabled(!flash.canPrepare || !active)
            Text("只下载不会授权刷写。官方页显示准备就绪时，请选「稍后再说」，不要点「开始安装」。")
                .font(.footnote).foregroundStyle(.secondary)
            if !flash.lastError.isEmpty {
                Text(flash.lastError).foregroundStyle(.orange).font(.footnote)
            }
            Button("版本/电量/空闲预检") { flash.preflight() }
                .disabled(!flash.canPreflight || !active)
            if flash.stage == 0 && flash.feedArmed && !flash.preflightReady {
                if flash.retrySeconds > 0 {
                    Text("等待本轮回执，剩余 \(flash.retrySeconds) 秒。此时不能重复预检。").font(.footnote)
                } else if flash.preflightNeedsReconnect {
                    Text("本次连接已用于版本读取或预检。请勿重复预检，需重新连接同一副眼镜后再核对。").font(.footnote)
                }
            }
            if !flash.preflightReady && flash.stage == 0 {
                Text("预检未就绪").font(.footnote).foregroundStyle(.secondary)
            } else if flash.stage == 0 && !flash.unresolved && !flash.autoUpdateDisabled {
                Text("自动更新状态未核实，仅可保留下载准备。不能授权刷写。").font(.footnote)
            } else if flash.stage == 0 && !flash.unresolved {
                TextField("输入 \(flash.candidateName)", text: $confirmation)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Button("授权单次刷写（仅在准备有效期内）", role: .destructive) {
                    confirmedFor = flash.confirmationContext
                    showRisk = confirmedFor != nil
                }
                    .disabled(confirmation != flash.candidateName || !flash.canAuthorize || !active)
            }
            if let offered = flash.offeredHandoff {
                let download = flash.stage == 0
                Button(download ? "保留只下载准备并返回" : "保留单次授权并返回", role: download ? nil : .destructive) {
                    if active && flash.retainForOfficialPage(offered) { dismiss() }
                }
                .disabled(!active)
                Text("请使用上方按钮返回，再打开实验版固件页（本机更新源）。直接返回或切到后台会撤销未使用的准备和授权。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if flash.stage >= 1 {
                LabeledContent("阶段", value: flash.stageDescription)
                if flash.stage == 2 {
                    LabeledContent("宿主已接受分片", value: "\(flash.slices) 段 / \(flash.bytes) / \(flash.totalBytes) 字节")
                }
                if !flash.failure.isEmpty {
                    Text(flash.failure).foregroundStyle(.red).font(.footnote)
                }
            }
            DisclosureGroup("恢复原厂前检查") {
                switch flash.recoveryStep {
                case .officialApp:
                    Text("实验更新源未提供候选。此实验版仍使用本机更新源。请在未修改的雷鸟 AI 眼镜 App 中检查官方固件，仅使用官方为当前眼镜提供的版本。")
                    Text("若已是最新版，请联系官方支持。同版本覆盖未经验证，原厂 ZIP 仅供比对。")
                case .withdraw:
                    Text("先撤销尚未使用的下载准备或授权。已下载的文件会保留，撤销不会改变眼镜固件。")
                case .waiting:
                    Text(flash.stage == 0 ? "正在处理本机文件，请等待操作完成。" : "请保持连接，不要中断更新。等待眼镜自然重连，再核对版本和空闲状态。")
                case .readBack:
                    Text("请先回读同一副眼镜的版本和空闲状态。仅重连无法确认更新结果。")
                case .checkCapability:
                    Text("同版本号无法区分原厂和实验固件。等待当前眼镜的看板配置回执，不要重试安装。")
                case .release:
                    Text("回读已通过。释放设备只会结束本次保护，不会恢复原厂固件。")
                case .hold:
                    Text("尚未确认更新已结束。不要重试、删除应用或清除数据。若眼镜无法开机或连接，请联系官方支持。")
                        .foregroundStyle(.orange)
                }
            }.font(.footnote)
            if flash.recoveryStep == .withdraw {
                Button(flash.stage == 1 ? "撤销授权并退出只下载" : "撤销只下载准备", role: .destructive) {
                    clearConfirmation()
                    flash.cancel()
                }.disabled(!active || flash.canceling)
            } else if flash.recoveryStep == .release {
                Text("已确认空闲及 R3 双卡能力。此结果不能识别具体 ZIP，也不能证明卡片归属。")
                Button("释放设备") { flash.release() }.disabled(!active)
            } else if flash.recoveryStep == .checkCapability {
                Text("已确认空闲。请在本应用打开一次眼镜看板，再返回此页。若没有可核对的双卡能力回执，请保留保护并停止操作。")
                    .font(.footnote)
            } else if flash.recoveryStep == .readBack {
                Button("重连后回读版本和空闲状态") { flash.readBack() }.disabled(!active)
            } else if flash.stage == 2 && flash.status["readbackRequested"] as? Bool == true {
                Text("等待同轮版本和空闲回执。回读失败或超过 60 秒后，需要眼镜重新连接才能重试。").font(.footnote)
            } else if flash.stage == 3 {
                Text("结果待核对，请保留应用数据，不要重试安装或清除保护。").foregroundStyle(.orange)
            } else if flash.stage == 2 || flash.stage == 4 {
                Text("请勿中断更新。等待眼镜重连后再回读。").font(.footnote)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip]) { result in
            flash.select(result)
        }
        .confirmationDialog("确认授权 \(flash.candidateName)？开始后不能中断。",
            isPresented: $showRisk, titleVisibility: .visible) {
            Button("授权", role: .destructive) {
                if active { flash.authorize(confirmation, for: confirmedFor) }
                clearConfirmation()
            }
            Button("取消", role: .cancel) { clearConfirmation() }
        }
        .onChange(of: showRisk) { if !$0 { clearConfirmation() } }
        .onChange(of: flash.confirmationContext) { _ in clearConfirmation() }
        .onChange(of: active) { if !$0 { clearConfirmation() } }
        .onDisappear { clearConfirmation() }
    }
}

// Experimental dashboard diagnostics: one read-only configuration query over
// the real business-15 route. No cards are installed and no data frames are
// sent; a full reply yields one observation and then the transaction ends.
struct Dashboard586ProbeSection: View {
    @ObservedObject var model: Dashboard586ProbeModel
    let active: Bool

    var body: some View {
        Section("看板通道自检（实验）") {
            LabeledContent("设备", value: model.deviceTail)
            LabeledContent("只读通道", value: model.connected ? "可查询" : "未就绪")
            if model.connected {
                LabeledContent("当前连接", value: model.snapshot.bidirectional ? "已收到看板消息" : "仅观察到发送")
                LabeledContent("看板配置", value: model.snapshot.configurationObserved ? "已解析" : "待查询")
            }
            LabeledContent("已发送查询 / 已解析配置", value: "\(model.sent)/\(model.received)")
            if model.rejected > 0 {
                LabeledContent("发送失败", value: "\(model.rejected)")
            }
            if model.downEvents > 0 {
                LabeledContent("断连次数", value: "\(model.downEvents)")
            }
            if let error = model.lastError {
                Text(error).foregroundStyle(.orange).font(.footnote)
            }
            if !model.connected {
                Text(model.updating ? "固件准备、传输或结果待核对期间暂停看板查询。" : "尚未确认当前眼镜的看板通道。保持前台，打开一次官方看板再返回。").font(.footnote)
            } else if !active {
                Text("当前窗口未激活，请返回前台。").font(.footnote)
            } else if model.busy {
                Text("正在等待本次查询的配置回执…").font(.footnote)
            } else if model.inspectionText == nil {
                Text("已识别看板通道。点下方按钮确认眼镜是否支持双卡。").font(.footnote)
            }
            Button("查询一次看板能力") { [token = model.snapshot.token] in model.probe(displayed: token) }
                .disabled(model.busy || !model.connected || !active)
            if let text = model.inspectionText {
                Text(text).font(.footnote)
            }
            Text("只读诊断：只发一次 dashboard_config 查询；回执描述眼镜侧看板能力与预留卡版式。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

@MainActor final class Dashboard586ProbeModel: ObservableObject {
    @Published private(set) var snapshot = DashboardLink586.Snapshot(device: nil, connected: false,
                                                                     sent: 0, received: 0, rejected: 0,
                                                                     downEvents: 0, lastError: nil)
    @Published private(set) var inspectionText: String?
    @Published private(set) var busy = false

    private let link = DashboardLink586.sharedProbe
    private lazy var transport = DashboardWireTransport(link)
    private var driver: DashboardDriver?
    private var queryConnection: UUID?
    private var priorRejected = 0
    private var timer: Timer?

    var deviceTail: String {
        guard let device = snapshot.device, !device.isEmpty else { return "未捕获（连接眼镜后使用官方看板页）" }
        return String(device.suffix(8))
    }
    var updating: Bool { link.updating }
    var connected: Bool { snapshot.connected && !updating }
    var sent: Int { snapshot.sent }
    var received: Int { snapshot.received }
    var rejected: Int { snapshot.rejected }
    var downEvents: Int { snapshot.downEvents }
    var lastError: String? { snapshot.lastError }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        driver?.stop()
        driver = nil
        queryConnection = nil
        busy = false
        inspectionText = nil
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let current = link.snapshot
        if current.token != snapshot.token { inspectionText = nil }
        snapshot = current
        if let queryConnection, queryConnection != link.connection || link.updating {
            driver?.stop()
            driver = nil
            busy = false
            self.queryConnection = nil
            inspectionText = "连接或更新状态已变化，请重新查询。"
        }
    }

    func probe(displayed: UUID?) {
        refresh()
        guard !busy, connected else { return }
        guard let displayed, snapshot.token == displayed else {
            inspectionText = "眼镜连接已变化，请核对当前设备后再查询。"
            return
        }
        busy = true
        inspectionText = nil
        queryConnection = displayed
        priorRejected = link.snapshot.rejected
        let driver = DashboardDriver(allowed: { !TIOOTA586DashboardBlocked() },
                                     sample: { (AATimeline(status: .unconfigured), AAAccount(), false, nil) },
                                     sequences: .host)
        self.driver = driver
        do {
            try driver.inspectOnce(on: transport, expectedConnection: displayed)
        } catch {
            inspectionText = "查询未启动：\(error)"
            finishProbe()
            return
        }
        poll(driver, attempt: 0)
    }

    private func poll(_ request: DashboardDriver, attempt: Int) {
        guard busy, driver === request else { return }
        refresh()
        guard busy, driver === request else { return }
        if let inspection = request.inspection {
            inspectionText = request.inspectionFailure.map { "已匹配本次查询，\($0)。" } ?? Self.describe(inspection)
        } else if link.updating || link.connection != queryConnection {
            inspectionText = "更新状态或连接已变化，查询已取消。"
        } else if rejected != priorRejected {
            inspectionText = lastError ?? "宿主拒绝了查询。"
        } else if attempt >= 35 {
            inspectionText = "未获得看板回执。"
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak request] in
                guard let request else { return }
                self?.poll(request, attempt: attempt + 1)
            }
            return
        }
        finishProbe()
    }

    private func finishProbe() {
        driver?.stop()
        driver = nil
        queryConnection = nil
        busy = false
        refresh()
    }

    static func describe(_ inspection: DashboardSession.Inspection) -> String {
        switch inspection {
        case .invalid: return "已匹配本次查询，配置内容校验未通过。"
        case .notAdvertised: return "本次查询成功，眼镜未声明双卡能力（cheater_cards_v2）。"
        case .unsupportedVersion: return "看板协议版本不支持。"
        case .timedOut: return "6 秒内未获得看板回执。"
        case .advertised(let rows, let installed, let missingLayout):
            let names = installed.map(\.name).sorted().joined(separator: "、")
            let missing = missingLayout.map(\.name).sorted().joined(separator: "、")
            var text = "看板已声明：rows=\(rows)"
            if !names.isEmpty { text += "；已安装：\(names)" }
            if !missing.isEmpty { text += "；缺版式：\(missing)" }
            return text
        }
    }
}
#endif
#endif
