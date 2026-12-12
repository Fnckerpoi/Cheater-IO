import Foundation

struct AssistantConfiguration: Codable, Equatable {
    var modelAddress = "", model = "", key = ""
    var mcpEnabled = false, mcpAddress = "", token = "", namespaces: [String] = []

    func client() throws -> Assistant {
        let kb = mcpEnabled ? try Cortrix(address: mcpAddress, token: token) : nil
        return try Assistant(address: modelAddress, model: model, key: key, knowledge: kb)
    }
}

#if os(iOS)
import UIKit
import SwiftUI
import WebKit

@MainActor @objc(TIOAssistantModule) public final class AssistantModule: NSObject {
    @objc public static let shared = AssistantModule()
    fileprivate let store = ProtectedStore()
    fileprivate let sensor = SensorScanner()
    private var chatTask: Task<Void, Never>?, hintTask: Task<Void, Never>?

    @objc public func menuController() -> UIViewController {
        UIHostingController(rootView: MenuScreen(module: self))
    }

    @objc public func setCaptionHandler(_ handler: ((String?) -> Void)?) { sensor.onCaption = handler }
    @objc public func cancelChat() { chatTask?.cancel(); chatTask = nil }
    @objc public func cancelHint() { hintTask?.cancel(); hintTask = nil }

    fileprivate func save(_ config: AssistantConfiguration) throws {
        _ = try config.client()
        try store.save(config, name: "assistant")
        cancelChat(); cancelHint()
    }

    func stopSensor() { sensor.stop() }

    func configuredChat(_ question: String) async throws -> String {
        guard let config = try store.load(AssistantConfiguration.self, name: "assistant") else { throw AssistantError.invalidConfiguration }
        let answer = try await config.client().chat(question: question, namespaces: config.namespaces)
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
                guard let config = try store.load(AssistantConfiguration.self, name: "assistant"), config.mcpEnabled else { completion(original); return }
                let json = original.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                var envelope = json ? try jsonObject(Data(original.utf8)) : [:]
                let question = json ? envelope["question"] as? String ?? "" : original
                guard !question.isEmpty else { completion(original); return }
                let candidate = envelope["answer"] as? String ?? original
                let answer = try await config.client().proactiveHint(question: question, original: candidate, namespaces: config.namespaces)
                try Task.checkCancellation()
                if answer == candidate { completion(original) }
                else if json {
                    envelope["answer"] = answer
                    completion(String(decoding: try JSONSerialization.data(withJSONObject: envelope), as: UTF8.self))
                } else { completion(answer) }
            } catch { if !Task.isCancelled { completion(original) } }
        }
    }
}

@MainActor private struct MenuScreen: View {
    let module: AssistantModule
    var body: some View {
        NavigationStack {
            List {
                NavigationLink("雷鸟 AI 与 Cortrix") { AssistantSettings(module: module) }
                NavigationLink("AA 工作台") { Workbench().navigationTitle("AA 工作台").navigationBarTitleDisplayMode(.inline) }
                NavigationLink("SCADA") { SensorScreen(scanner: module.sensor) }
            }.navigationTitle("Turbo IO")
        }
    }
}

private struct Workbench: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: URL(string: "https://web.agents-anywhere.com")!))
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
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
            }
            Section("Cortrix MCP") {
                Toggle("启用知识库", isOn: $config.mcpEnabled)
                TextField("MCP 地址", text: $config.mcpAddress).keyboardType(.URL)
                SecureField("MCP Token", text: $config.token)
                TextField("命名空间（逗号分隔，可留空）", text: $selected)
                Button("读取可用命名空间") {
                    Task { do { choices = try await Cortrix(address: config.mcpAddress, token: config.token).namespaces(); status = "已读取 \(choices.count) 个命名空间" }
                           catch { status = "读取命名空间失败" } }
                }
                ForEach(choices, id: \.self) { name in
                    Button(name) {
                        var names = selected.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        if names.contains(name) { names.removeAll { $0 == name } } else { names.append(name) }
                        selected = names.joined(separator: ", ")
                    }
                }
            }
            Button("保存配置") {
                config.namespaces = selected.replacingOccurrences(of: "，", with: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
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

@MainActor private struct SensorScreen: View {
    @ObservedObject var scanner: SensorScanner
    @Environment(\.scenePhase) private var scene
    @State private var key = ""
    @State private var prefix = ""
    @State private var sensorMessage = ""
    func bytes(_ value: String, count: Int) throws -> Data {
        guard value.utf8.count == count * 2, value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { throw AssistantError.invalidConfiguration }
        var result = Data(), i = value.startIndex
        while i != value.endIndex { let next = value.index(i, offsetBy: 2); result.append(UInt8(value[i..<next], radix: 16)!); i = next }
        return result
    }
    var body: some View {
        Form {
            Section("ESP32-C3 / BMP280") {
                SecureField("AES 密钥（32 位十六进制）", text: $key)
                SecureField("设备前缀（16 位十六进制）", text: $prefix)
                Button("保存传感器配置") {
                    do { try scanner.configure(key: bytes(key, count: 16), prefix: bytes(prefix, count: 8)); key = ""; prefix = ""; sensorMessage = "配置已保存" }
                    catch { sensorMessage = "保存失败，请检查密钥与前缀" }
                }
            }
            Section("BLE 遥测") {
                Button(scanner.active ? "停止扫描" : "开始扫描") {
                    do { sensorMessage = ""; if scanner.active { scanner.stop() } else { try scanner.start() } }
                    catch { sensorMessage = "无法读取传感器配置或防重放计数" }
                }
                Text(scanner.status)
                if let sample = scanner.reading { Text(sample.caption) }
                if !sensorMessage.isEmpty { Text(sensorMessage) }
            }
        }.textInputAutocapitalization(.never).autocorrectionDisabled().navigationTitle("SCADA")
        .onDisappear { scanner.stop() }.onChange(of: scene) { if $0 != .active { scanner.stop() } }
    }
}
#endif
