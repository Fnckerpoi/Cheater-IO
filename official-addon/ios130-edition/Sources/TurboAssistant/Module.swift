import Foundation

struct AssistantConfiguration: Codable, Equatable {
    var modelAddress = "", model = "", key = ""
    var mcpEnabled = false, mcpAddress = "", token = "", namespaces: [String] = []
    // Missing in previously saved 523 configurations.
    var thinkingDisabled: Bool?

    func client() throws -> Assistant {
        let kb = mcpEnabled ? try Cortrix(address: mcpAddress, token: token) : nil
        if let kb, modelAddress.isEmpty && model.isEmpty && key.isEmpty { return Assistant(knowledge: kb) }
        return try Assistant(address: modelAddress, model: model, key: key, knowledge: kb,
                             thinkingDisabled: thinkingDisabled ?? true)
    }
}

@MainActor final class AssistantClients {
    private var cached: (AssistantConfiguration, Assistant)?

    func client(for config: AssistantConfiguration) throws -> Assistant {
        if let cached, cached.0 == config { return cached.1 }
        let client = try config.client()
        cached = (config, client)
        return client
    }

    func reset() { cached = nil }
}

/// SCADA owns its near-range display until it clears. Stale exits cannot clear another source.
@MainActor final class ModuleCaptions {
    enum Source { case scada, workbench, answer }
    private var owner: Source?
    var receive: ((String?) -> Void)?

    func send(_ text: String?, from source: Source) {
        if text == nil {
            guard owner == source else { return }
            owner = nil
        } else {
            guard owner != .scada || source == .scada else { return }
            owner = source
        }
        receive?(text)
    }

    func reset() {
        if let owner { send(nil, from: owner) }
    }
}

/// Only protocol constants and integer measurements may leave the module.
struct DualCardSnapshot {
    static let lifetime: TimeInterval = 90
    private let aa: String?
    private let scada: String?
    var hasWorkbench: Bool { aa != nil }
    var hasSensor: Bool { scada != nil }

    var text: String { "C586/1|\(aa ?? "0|none")|\(scada ?? "0|0|0")" }
    var sources: String { aa == nil ? "SCADA" : scada == nil ? "FPS-Agent" : "FPS-Agent 和 SCADA" }

    init?(status: AAStatus, lastRefresh: Date?, refreshFailed: Bool, activeMonitor: SensorMonitor?,
          now: Date, uptime: TimeInterval, refreshedSince: Date? = nil) {
        if let lastRefresh, !refreshFailed, lastRefresh >= (refreshedSince ?? .distantPast),
           (0..<Self.lifetime).contains(now.timeIntervalSince(lastRefresh)),
           let at = Self.milliseconds(lastRefresh), let code = Self.code(status) {
            aa = "\(at)|\(code)"
        } else { aa = nil }

        // A retained reading can outlive proximity. Recheck age at capture, even between timer ticks.
        if let monitor = activeMonitor, monitor.gate.near, let captured = monitor.gate.lastNear,
           let reading = monitor.reading, (0..<Proximity.staleAfter).contains(uptime - captured),
           let at = Self.milliseconds(now.addingTimeInterval(captured - uptime)) {
            scada = "\(at)|\(reading.centiCelsius)|\(reading.pascals)"
        } else { scada = nil }
        guard aa != nil || scada != nil else { return nil }
    }

    private static func milliseconds(_ date: Date) -> Int64? {
        guard let value = Int64(exactly: (date.timeIntervalSince1970 * 1000).rounded(.down)), value > 0 else { return nil }
        return value
    }

    private static func code(_ status: AAStatus) -> String? {
        switch status {
        case .selected: return "selected"
        case .submitted: return "submitted"
        case .running: return "running"
        case .approval: return "approval"
        case .completed: return "completed"
        case .failed: return "failed"
        case .idle: return "idle"
        case .unknown: return "unknown"
        case .unconfigured, .ready, .pending: return nil
        }
    }
}

#if os(iOS)
import UIKit
import SwiftUI

@MainActor @objc(TIOAssistantModule) public final class AssistantModule: NSObject {
    @objc public static let shared = AssistantModule()
    fileprivate let store = ProtectedStore()
    fileprivate let sensor = SensorScanner()
    fileprivate let workbench = AAWorkbenchModel()
    fileprivate lazy var ota = ExperimentalOTA()
#if CHEATER_OTA586
    weak var otaScene: UIWindowScene?
#endif
    fileprivate lazy var cardSync = DualCardSync { [weak self] in self?.snapshot(at: Date()) }
    fileprivate var refreshBoundary: Date?
    fileprivate var canPreview: Bool {
        enabled && Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) &&
            UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }
    fileprivate lazy var writeProbe = R3WriteProbe { [weak self] in self?.canPreview == true }
    // No device adapter is selected by default. The test writer never calls this path.
    private(set) lazy var dashboard = DashboardDriver(allowed: { [weak self] in
        self?.canPreview == true
    }, sample: { [weak self] in
        guard let self else { return (AATimeline(status: .unconfigured), AAAccount(), true, nil) }
        return (self.workbench.result, self.workbench.account,
                self.workbench.refreshFailed || self.workbench.storageLocked,
                self.sensor.active ? self.sensor.monitor : nil)
    }, sequences: .host)

    // The app has no default transport. Only a verified, user-enabled adapter can supply a link.
    func startDashboard(on adapter: DashboardTransport, reserveMS: Int64) throws {
        guard canPreview else { dashboard.stop(); return }
        try dashboard.startForeground(on: adapter, reserveMS: reserveMS)
    }

    #if R3_SENSOR_ACTIVITY
    // For a trusted host after separate user consent. Never started by the sampling-only UI.
    func armSensorDashboard(on adapter: DashboardTransport, reserveMS: Int64,
                            authorized: @escaping @MainActor () -> Bool) throws {
        guard canPreview, authorized() else {
            sensor.revokeBackgroundDashboard()
            throw AssistantError.invalidConfiguration
        }
        try sensor.armBackgroundDashboard(on: adapter, reserveMS: reserveMS) {
            UIApplication.shared.isProtectedDataAvailable && authorized()
        }
    }

    func sensorReceipts(on adapter: DashboardTransport) -> DashboardSession.Receipts? {
        sensor.backgroundReceipts(on: adapter)
    }

    func revokeSensorDashboard() { sensor.revokeBackgroundDashboard() }
    #endif

    fileprivate func snapshot(at now: Date) -> DualCardSnapshot? {
        guard enabled, Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]),
              UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable else { return nil }
        return DualCardSnapshot(status: workbench.result.status, lastRefresh: workbench.lastRefresh,
                                refreshFailed: workbench.refreshFailed || workbench.storageLocked,
                                activeMonitor: sensor.active ? sensor.monitor : nil,
                                now: now, uptime: sensorNow(), refreshedSince: refreshBoundary)
    }
    fileprivate let captions = ModuleCaptions()
    private let clients = AssistantClients()
    private var chatTask: Task<Void, Never>?, hintTask: Task<Void, Never>?
    private var enabled = true
    let voice = VoiceResults()
    let interaction: GlassesInteraction
    var voiceDidEnd: (() -> Void)?

    override public convenience init() { self.init(interaction: GlassesInteraction()) }

    init(interaction: GlassesInteraction) {
        self.interaction = interaction
        super.init()
    }

    private var backgroundID: UIBackgroundTaskIdentifier = .invalid
    private var pendingAA = false
    private var expiry: Task<Void, Never>?

    func startVoice() {
        endVoice()
        let extended = interaction.supported && interaction.background
        interaction.window.start(background: extended)
        if extended {
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
                self?.endVoice()
            }
        }
    }

    func endVoice() {
        let wasActive = interaction.window.started
        expiry?.cancel(); expiry = nil
        interaction.window = VoiceWindow()
        voice.stop(); pendingAA = false
        endBackground()
        if wasActive { voiceDidEnd?() }
    }

    private func endBackground() {
        guard backgroundID != .invalid else { return }
        let id = backgroundID
        backgroundID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func beginBackground() -> Bool {
        if backgroundID == .invalid {
            backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Cheater voice answer") { [weak self] in
                self?.endVoice()
            }
        }
        return backgroundID != .invalid
    }

    private func presentAnswer(_ answer: String, fromVoice: Bool) {
        let display = enabled && (fromVoice || interaction.phoneDisplay)
        if let text = answerCaption(answer, display: display) { captions.send(text, from: .answer) }
    }

    func finalVoice(_ text: String, session: String) {
        let background = !enabled
        guard interaction.window.active, !background || interaction.window.allowsBackground() else { return }
        let aliases = workbench.account.bindings.map { $0.selection.alias }.filter { !$0.isEmpty }
        let questions = interaction.supported && interaction.window.started && interaction.questions
        guard let action = voice.commands.accept(text, session: session, aliases: aliases,
                                                questions: questions, background: background) else { return }
        guard voice.task == nil else { voice.message = "上一条指令处理中，本条未执行。"; return }
        if background && !beginBackground() { voice.message = "系统未允许后台处理。"; return }
        if case .workbench = action { pendingAA = true }
        voice.message = "正在处理语音指令…"
        voice.task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let output: String
            var answer: String?
            switch action {
            case .workbench(let phrase):
                output = await workbench.handleVoice(phrase) ?? "未识别此 FPS-Agent 指令。"
            case .model(let question):
                do {
                    guard let config = try store.load(AssistantConfiguration.self, name: "assistant"),
                          !config.model.kbTrimmed.isEmpty else {
                        throw AssistantError.invalidConfiguration
                    }
                    // A fresh turn avoids sharing phone history. Never reparse model input as an AA command.
                    let result = try await config.client().chat(question: question, namespaces: config.namespaces)
                    try Task.checkCancellation()
                    guard config == (try store.load(AssistantConfiguration.self, name: "assistant")) else {
                        throw AssistantError.invalidConfiguration
                    }
                    output = result
                    answer = result
                } catch AssistantError.invalidConfiguration {
                    output = "请先在「Cortrix 知识库与模型」中配置并保存自定义模型。"
                } catch { output = "模型问答失败，请检查服务连接与工具调用支持。" }
            case .knowledge(let question):
                do {
                    guard let config = try store.load(AssistantConfiguration.self, name: "assistant"), config.mcpEnabled else {
                        throw AssistantError.invalidConfiguration
                    }
                    let result = try await clients.client(for: config).proactiveHint(
                        question: question, original: "知识库暂时不可用", namespaces: config.namespaces)
                    output = result
                    answer = result
                } catch { output = "查库失败，请检查 Cortrix 配置。" }
            }
            guard !Task.isCancelled else { return }
            defer { voice.task = nil; pendingAA = false; endBackground() }
            guard interaction.window.active, UIApplication.shared.isProtectedDataAvailable,
                  enabled || interaction.window.allowsBackground() else { return }
            voice.message = output
            if let answer { presentAnswer(answer, fromVoice: true) }
        }
    }


    @objc public func menuController() -> UIViewController {
        UIHostingController(rootView: MenuScreen(module: self, voice: voice))
    }

    @objc public func setCaptionHandler(_ handler: ((String?) -> Void)?) {
        sensor.onCaption = nil
        workbench.onCaption = nil
        captions.reset()
        captions.receive = handler
        if handler != nil {
            sensor.onCaption = { [weak self] text in self?.captions.send(text, from: .scada) }
            workbench.onCaption = { [weak self] text in self?.captions.send(text, from: .workbench) }
        }
    }
    @objc public func cancelChat() { chatTask?.cancel(); chatTask = nil }
    @objc public func cancelHint() { hintTask?.cancel(); hintTask = nil }

    fileprivate func save(_ config: AssistantConfiguration) throws {
        _ = try config.client()
        try store.save(config, name: "assistant")
        cancelChat(); cancelHint(); endVoice(); clients.reset()
    }

    func didEnterBackground() { sensor.didEnterBackground() }
    func willEnterForeground() { sensor.willEnterForeground() }
    func protectedDataUnavailable() { sensor.protectedDataUnavailable() }

    func suspend() {
        enabled = false
        if !interaction.window.allowsBackground() { endVoice() }
        else if pendingAA || (voice.task != nil && !beginBackground()) {
            voice.stop(); pendingAA = false; endBackground()
        }
        cancelChat(); cancelHint()
        dashboard.stop()
        writeProbe.revoke()
        cardSync.suspend()
        sensor.suspend(); workbench.stop(); captions.reset()
    }

    func resume() {
        if interaction.background && !interaction.window.allowsBackground() { endVoice() }
        if !enabled { refreshBoundary = Date() }
        endBackground(); enabled = true
        workbench.resume()
        sensor.resume()
        cardSync.resume()
    }
    var pendingClearID: UUID? { sensor.pendingClearID }
    func confirmClear(_ id: UUID) -> Bool { sensor.confirmClear(id) }

    func configuredChat(_ question: String) async throws -> String {
        try Task.checkCancellation()
        guard enabled else { throw CancellationError() }
        // Explicit AA commands must never fall through to a third-party model.
        if let routed = await workbench.handleVoice(question) { return routed }
        try Task.checkCancellation()
        guard let config = try store.load(AssistantConfiguration.self, name: "assistant") else { throw AssistantError.invalidConfiguration }
        let answer = try await clients.client(for: config).chat(question: question, namespaces: config.namespaces)
        let current = try store.load(AssistantConfiguration.self, name: "assistant")
        guard config == current else { throw AssistantError.invalidConfiguration }
        try Task.checkCancellation()
        if enabled { presentAnswer(answer, fromVoice: false) }
        return answer
    }

    @objc public func chat(_ question: String, completion: @escaping (String?, NSError?) -> Void) {
        cancelChat()
        chatTask = Task {
            do {
                let answer = try await configuredChat(question)
                try Task.checkCancellation()
                completion(answer, nil)
            } catch { if !Task.isCancelled { completion(nil, error as NSError) } }
        }
    }

    @objc public func proactiveHint(_ original: String, completion: @escaping (String) -> Void) {
        cancelHint()
        hintTask = Task {
            do {
                guard enabled, let config = try store.load(AssistantConfiguration.self, name: "assistant"), config.mcpEnabled else { completion(original); return }
                let result = try await clients.client(for: config).proactiveHint(text: original, namespaces: config.namespaces)
                try Task.checkCancellation()
                guard config == (try store.load(AssistantConfiguration.self, name: "assistant")) else { completion(original); return }
                if enabled && result != original { presentAnswer(result, fromVoice: false) }
                completion(result)
            } catch { if !Task.isCancelled { completion(original) } }
        }
    }
}

@MainActor private struct MenuScreen: View {
    let module: AssistantModule
    @ObservedObject var voice: VoiceResults
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { AAWorkbenchScreen(model: module.workbench) } label: {
                        Label("FPS-Agent工作台", systemImage: "terminal")
                    }
                    NavigationLink { AssistantSettings(module: module) } label: {
                        Label("Cortrix 知识库与模型", systemImage: "books.vertical")
                    }
                    NavigationLink { SensorScreen(scanner: module.sensor) } label: {
                        Label("FPS-SCADA 监控", systemImage: "sensor.tag.radiowaves.forward")
                    }
                }
                NavigationLink { QuestionScreen(module: module) } label: {
                    Label("问答与语音指令", systemImage: "waveform")
                }
                if module.interaction.supported {
                    NavigationLink { InteractionScreen(interaction: module.interaction, voice: voice) } label: {
                        Label("眼镜交互", systemImage: "eyeglasses")
                    }
                }
                if Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) {
                    NavigationLink {
#if CHEATER_OTA586
                        ExperimentalOTAScreen(model: module.ota, hostScene: module.otaScene)
#else
                        ExperimentalOTAScreen(model: module.ota)
#endif
                    } label: {
                        Label("OTA 实验固件刷写", systemImage: "arrow.down.circle")
                    }
                    NavigationLink { DualCardScreen(module: module, sync: module.cardSync, probe: module.writeProbe) } label: {
                        Label("双卡同步与快照", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                if !voice.message.isEmpty {
                    Section("眼镜语音指令") { Text(verbatim: voice.message).textSelection(.enabled) }
                }
            }.navigationTitle("Turbo IO")
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}

@MainActor private struct DualCardScreen: View {
    let module: AssistantModule
    @ObservedObject var sync: DualCardSync
    @ObservedObject var probe: R3WriteProbe
    @State private var feedback = ""

    var body: some View {
        Form {
            Section("前台双栏自动同步") {
                Text(sync.state)
                if let sent = sync.lastSent {
                    LabeledContent("上次响应") { Text(sent, style: .time) }
                }
                if let code = sync.pairing {
                    Button("复制本次配对码") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": code]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                        feedback = "请在 60 秒内粘贴至双卡联调，点启动自动同步。"
                    }
                    Button("关闭并作废配对码", role: .destructive) {
                        sync.disable()
                        feedback = "已停止同步，原配对码已失效。"
                    }
                } else {
                    Button("开启本机同步") {
                        feedback = ""
                        sync.enable()
                    }
                }
                Text("仅在本机前台通过 TLS 共享 FPS-Agent 状态、近距温度、气压和采集时间。复制配对码会覆盖本机剪贴板。持码的本机应用可读取数据，请仅粘贴到双卡联调。退后台暂停，回前台恢复，退出进程后须重新配对。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            R3SourcePreview(workbench: module.workbench, sensor: module.sensor,
                            eligible: { module.canPreview }, refreshedSince: { module.refreshBoundary })
            #if R3_RADIO_CHECK
            RadioBaselineSection(sensor: module.sensor, eligible: { module.canPreview })
            #endif
            Section("R3 写入联调 · 仅手机接收") {
                Text(probe.state)
                if let receipt = probe.lastCompleted {
                    LabeledContent("最近完整接收 · 2/2") {
                        Text(receipt, format: .dateTime.hour().minute().second())
                    }
                    Button("清除上次接收记录") { probe.clearReceipt() }
                    Text("只记录本次应用运行期间最近一次成功时间。新授权需单独完成两条接收。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if probe.running {
                    if let text = probe.pairing {
                        Button("复制独立写入码") {
                            UIPasteboard.general.setItems([["public.utf8-plain-text": text]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                            feedback = "请在双卡联调粘贴写入码，点启动自动同步。"
                        }
                    }
                    Button("撤销写入授权", role: .destructive) { probe.revoke(); feedback = "" }
                } else {
                    Button("授权两条模拟数据") { feedback = ""; probe.enable() }
                }
                Text("60 秒内有效。只接收固定测试值，不修改真实读数或眼镜卡片。复制将覆盖剪贴板，退后台立即撤销。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !feedback.isEmpty { Text(feedback) }
            Section("手动快照") {
                Text("仅复制 FPS-Agent 状态、SCADA 温度和气压，以及各自的采集时间。复制会覆盖本机剪贴板，内容将在 90 秒后过期。")
                Text("FPS-Agent 取最近 90 秒内的成功查询，最近一次刷新失败时跳过。SCADA 取扫描中最近 10 秒内的近距读数。只有一项可用时，仅复制该项。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("复制双卡快照", action: copySnapshot)
        }.navigationTitle("双卡同步与快照")
    }

    private func copySnapshot() {
        let now = Date()
        guard let snapshot = module.snapshot(at: now) else {
            feedback = "没有可用数据，剪贴板未更改。请在 FPS-Agent工作台查询状态，或开启 SCADA 扫描并靠近传感器。"
            return
        }
        UIPasteboard.general.setItems([["public.utf8-plain-text": snapshot.text]],
                                      options: [.localOnly: true, .expirationDate: now.addingTimeInterval(DualCardSnapshot.lifetime)])
        feedback = "已复制 \(snapshot.sources) 快照。"
    }
}

@MainActor private struct QuestionScreen: View {
    let module: AssistantModule
    @State private var question = ""
    @State private var answer = ""
    @State private var hint = false
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                Picker("模式", selection: $hint) {
                    Text("普通问答 / FPS-Agent").tag(false)
                    Text("有问必答").tag(true)
                }.pickerStyle(.segmented).disabled(busy)
                TextField("输入问题或使用键盘听写", text: $question, axis: .vertical)
                    .lineLimit(2...6).disabled(busy)
                Button(busy ? "取消" : "发送") {
                    if busy { cancel(); return }
                    busy = true; answer = ""
                    if hint { module.proactiveHint(question, completion: finish) }
                    else { module.chat(question) { text, _ in finish(text ?? "请求失败，请检查模型或工作台配置。") } }
                }.disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text(hint ? "使用已保存的 Cortrix 配置检索，失败时保留原文。" : "普通问答会使用已保存的模型。发送前请核对听写内容，例如“查询 DSH 状态”。")
            }
            if busy { ProgressView("正在处理…") }
            if !answer.isEmpty {
                Section("结果") {
                    Text(answer).textSelection(.enabled)
                    Button("显示到已连接的镜片") { module.captions.send(String(answer.prefix(120)), from: .answer) }
                    Button("清除本次回答") { module.captions.send(nil, from: .answer) }
                }
            }
        }.navigationTitle("问答与语音指令").onDisappear { cancel() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in cancel() }
    }
    private func finish(_ value: String) { answer = value; busy = false }
    private func cancel() {
        if busy { if hint { module.cancelHint() } else { module.cancelChat() } }
        busy = false; module.captions.send(nil, from: .answer)
    }
}

@MainActor private struct AssistantSettings: View {
    let module: AssistantModule
    @State private var config = AssistantConfiguration()
    @State private var selected = ""
    @State private var status = ""
    @State private var choices: [String] = []
    var body: some View {
        Form {
            Section("自由模型") {
                TextField("API 基础地址或 chat/completions 地址", text: $config.modelAddress).keyboardType(.URL)
                TextField("模型 ID", text: $config.model)
                SecureField("模型 Key", text: $config.key)
                Toggle("关闭深度思考", isOn: Binding(get: { config.thinkingDisabled ?? true }, set: { config.thinkingDisabled = $0 }))
                if config.modelAddress.lowercased().hasPrefix("http:") { Text("HTTP 会明文传输问题与密钥，建议使用 HTTPS。").foregroundStyle(.orange) }
            }
            Section("Cortrix MCP") {
                Toggle("启用知识库", isOn: $config.mcpEnabled)
                TextField("MCP 地址", text: $config.mcpAddress).keyboardType(.URL)
                SecureField("MCP Token", text: $config.token)
                TextField("命名空间（逗号分隔，可留空）", text: $selected)
                Button("读取可用命名空间") {
                    let snapshot = config
                    Task {
                        do {
                            let names = try await Cortrix(address: snapshot.mcpAddress, token: snapshot.token).namespaces()
                            guard config == snapshot else { return }
                            choices = names; status = "已读取 \(names.count) 个命名空间"
                        } catch { if config == snapshot { status = "读取命名空间失败" } }
                    }
                }
                ForEach(choices, id: \.self) { name in
                    Button(Cortrix.parseNamespaces(selected).contains(name) ? "✓ " + name : name) {
                        var names = Cortrix.parseNamespaces(selected)
                        if names.contains(name) { names.removeAll { $0 == name } } else { names.append(name) }
                        selected = names.joined(separator: ", ")
                    }
                }
            }
            Button("保存配置") {
                config.namespaces = Cortrix.parseNamespaces(selected)
                do { try module.save(config); status = "已保存" } catch { status = "保存失败，请检查地址与模型 ID" }
            }
            if !status.isEmpty { Text(status) }
            Text("保存后可在「问答与语音指令」中提问。开启本次眼镜语音后，可说“问模型，项目排期如何”。").font(.footnote)
        }.textInputAutocapitalization(.never).autocorrectionDisabled().navigationTitle("模型与知识库")
        .onAppear { do { if let saved = try module.store.load(AssistantConfiguration.self, name: "assistant") { config = saved; selected = saved.namespaces.joined(separator: ", ") } } catch { status = "无法读取钥匙串" } }
        .onChange(of: config.modelAddress) { _ in if let saved = try? module.store.load(AssistantConfiguration.self, name: "assistant"), saved.modelAddress != config.modelAddress { config.key = "" } }
        .onChange(of: config.mcpAddress) { _ in if let saved = try? module.store.load(AssistantConfiguration.self, name: "assistant"), saved.mcpAddress != config.mcpAddress { config.token = ""; choices = [] } }
    }
}
#endif
