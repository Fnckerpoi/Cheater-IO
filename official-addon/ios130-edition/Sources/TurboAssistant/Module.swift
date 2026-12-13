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

#if os(iOS)
import UIKit
import SwiftUI

@MainActor @objc(TIOAssistantModule) public final class AssistantModule: NSObject {
    @objc public static let shared = AssistantModule()
    fileprivate let store = ProtectedStore()
    fileprivate let sensor = SensorScanner()
    fileprivate let workbench = AAWorkbenchModel()
    fileprivate let captions = ModuleCaptions()
    private let clients = AssistantClients()
    private var chatTask: Task<Void, Never>?, hintTask: Task<Void, Never>?
    private var enabled = true
    let voice = VoiceResults()

    func finalVoice(_ text: String, session: String) {
        let aliases = workbench.account.bindings.map { $0.selection.alias }.filter { !$0.isEmpty }
        guard enabled, let action = voice.commands.accept(text, session: session, aliases: aliases) else { return }
        guard voice.task == nil else { voice.message = "上一条指令处理中，本条未执行。"; return }
        voice.message = "正在处理语音指令…"
        voice.task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let output: String
            switch action {
            case .workbench(let phrase):
                output = await workbench.handleVoice(phrase) ?? "未识别此 AA 指令。"
            case .knowledge(let question):
                do {
                    guard let config = try store.load(AssistantConfiguration.self, name: "assistant"), config.mcpEnabled else {
                        throw AssistantError.invalidConfiguration
                    }
                    let result = try await clients.client(for: config).proactiveHint(
                        question: question, original: "知识库暂时不可用", namespaces: config.namespaces)
                    output = result
                    if !Task.isCancelled { captions.send(String(result.prefix(120)), from: .answer) }
                } catch { output = "查库失败，请检查 Cortrix 配置。" }
            }
            if !Task.isCancelled { voice.message = output; voice.task = nil }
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
        cancelChat(); cancelHint(); voice.stop(); clients.reset()
    }

    func suspend() {
        enabled = false
        voice.stop()
        cancelChat(); cancelHint()
        sensor.stop(); workbench.stop(); captions.reset()
    }

    func resume() { enabled = true }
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
                        Label("AA 工作台", systemImage: "terminal")
                    }
                    NavigationLink { AssistantSettings(module: module) } label: {
                        Label("Cortrix 知识库与模型", systemImage: "books.vertical")
                    }
                    NavigationLink { SensorScreen(scanner: module.sensor) } label: {
                        Label("SCADA 监控", systemImage: "sensor.tag.radiowaves.forward")
                    }
                }
                NavigationLink { QuestionScreen(module: module) } label: {
                    Label("问答与语音指令", systemImage: "waveform")
                }
                if !voice.message.isEmpty {
                    Section("眼镜语音指令") { Text(verbatim: voice.message).textSelection(.enabled) }
                }
            }.navigationTitle("Turbo IO")
                .toolbar { Button("完成") { dismiss() } }
        }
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
                    Text("普通问答 / AA").tag(false)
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
    @State private var question = ""
    @State private var response = ""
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
            Section("用已保存配置测试问答") {
                TextField("问题", text: $question)
                Button("提问") { response = "等待回答…"; module.chat(question) { text, _ in response = text ?? "请求失败" } }.disabled(question.isEmpty)
                if !response.isEmpty { Text(response) }
            }
        }.textInputAutocapitalization(.never).autocorrectionDisabled().navigationTitle("模型与知识库")
        .onAppear { do { if let saved = try module.store.load(AssistantConfiguration.self, name: "assistant") { config = saved; selected = saved.namespaces.joined(separator: ", ") } } catch { status = "无法读取钥匙串" } }
        .onChange(of: config.modelAddress) { _ in if let saved = try? module.store.load(AssistantConfiguration.self, name: "assistant"), saved.modelAddress != config.modelAddress { config.key = "" } }
        .onChange(of: config.mcpAddress) { _ in if let saved = try? module.store.load(AssistantConfiguration.self, name: "assistant"), saved.mcpAddress != config.mcpAddress { config.token = ""; choices = [] } }
    }
}
#endif
