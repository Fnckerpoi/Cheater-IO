#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct ExperimentalOTAScreen: View {
    @ObservedObject var model: ExperimentalOTA
#if CHEATER_OTA586
    weak var hostScene: UIWindowScene?
    @StateObject private var flash = OTAFlashModel()
    @StateObject private var probe = Dashboard586ProbeModel()
    @State private var foreground = false

    // UIHostingController has no SwiftUI App scene lifecycle. Observe the presenting window.
    private var hostActive: Bool {
        UIApplication.shared.applicationState == .active && hostScene?.activationState == .foregroundActive
    }

    private func setForeground(_ active: Bool) {
        foreground = active
        if active {
            flash.startPolling()
            probe.start()
        } else {
            probe.stop()
            flash.leavePage(active: false)
        }
    }
#else
    @Environment(\.scenePhase) private var scene
#endif
    @State private var picking = false
    @State private var folder = false
    @State private var confirmation = ""
    @State private var showRisk = false
    @State private var importError = false

    var body: some View {
        Form {
#if CHEATER_OTA586
            OTA586FlashSection(flash: flash, active: foreground && hostActive)
            Dashboard586ProbeSection(model: probe, active: foreground && hostActive)
            Section("离线文件比对") {
                Text("此处只比对文件，不会导入候选。要准备下载，请使用页面顶部的「导入手机中的候选 ZIP」。")
                if model.phase == .reading || model.phase == .checking { ProgressView() }
            }
#else
            Section("升级状态") {
                if !model.hasDriver {
                    Label("设备写入已锁定", systemImage: "lock.fill").foregroundStyle(.orange)
                    Text(OTAFailure.unverified.rawValue)
                }
                Text(model.message).textSelection(.enabled)
                if model.phase == .reading || model.phase == .checking { ProgressView() }
                if model.phase == .sending { ProgressView(value: model.fraction) }
                if model.phase == .needsReadback {
                    Button("重连后核对安装结果") { Task { await model.confirmResult() } }
                        .disabled(!model.hasDriver || scene != .active)
                }
            }
#endif
            Section("选择本地固件") {
                Button("选择并校验 ZIP") { folder = false; picking = true }.disabled(!model.editable)
                if let archive = model.archive {
                    LabeledContent("识别版本", value: archive.name)
                    LabeledContent("文件字节数", value: String(archive.size))
                    Text("SHA-256").font(.caption)
                    Text(archive.sha256).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    if model.package?.image == .stock {
                        Label("T10813 原厂归档 · 仅供比对", systemImage: "lock.shield")
                        Text("比对结果只说明文件内容。此处不能回刷原厂包或修复无法开机的眼镜。")
                            .font(.footnote)
                    } else if model.isReviewOnly {
                        Label("R3 候选 · 仅供本地比对", systemImage: "lock.shield")
                        Text("此比对仅验证文件内容，无法确认眼镜启动和恢复。")
                            .font(.footnote)
                    }
                    Button("核对已解压目录的 \(archive.members.count) 个成员") { folder = true; picking = true }.disabled(!model.editable)
                    if model.checkedFolder { Label("清单及所有载荷匹配", systemImage: "checkmark.shield") }
                    Button("清除本次选择") { model.reset() }.disabled(!model.editable)
                }
                if importError { Text("无法打开所选文件，请检查本地文件访问权限。").foregroundStyle(.orange) }
            }
#if !CHEATER_OTA586
            if !model.isReviewOnly {
                Section("实验固件刷写") {
                    LabeledContent("目标底座", value: OTAImage.base)
                    LabeledContent("实验版本", value: OTAImage.lab.rawValue)
                    Text("仅 R2 适用此预检流程。R3 候选和原厂包仅供比对。验包通过不代表当前眼镜兼容。")
                    Text("完整 OTA 可能更新多个部件。错包或中断可能损坏设备，无法保证恢复。")
                        .foregroundStyle(.orange)
                    Button("读取设备并预检") { Task { await model.preflight() } }
                        .disabled(!model.hasDriver || model.phase != .verified || model.package?.image != .lab || scene != .active)
                    if model.phase == .armed, let device = model.device {
                        LabeledContent("设备尾号", value: String(device.id.suffix(6)))
                        LabeledContent("眼镜电量", value: "\(device.battery)%")
                        TextField("输入 T10813-CROWN2-R2", text: $confirmation)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("确认单次刷写", role: .destructive) { showRisk = true }
                            .disabled(confirmation != OTAImage.lab.rawValue || scene != .active)
                        Button("撤销授权") { model.revoke() }
                    }
                }
            }
#endif
        }
        .navigationTitle("OTA 实验固件刷写").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: folder ? [.folder] : [.zip]) { result in
            importError = false
            switch result {
            case .success(let url):
                let isFolder = folder
                Task { await model.select(url, folder: isFolder) }
            case .failure: importError = true
            }
        }
#if !CHEATER_OTA586
        .confirmationDialog("确认刷入实验固件？开始后不能中断。", isPresented: $showRisk, titleVisibility: .visible) {
            Button("开始刷写", role: .destructive) {
                let text = confirmation
                confirmation = ""
                Task { guard scene == .active else { return }; await model.start(confirmation: text) }
            }
            Button("取消", role: .cancel) { model.revoke() }
        }
        .onChange(of: model.phase) { _ in confirmation = "" }
#endif
#if CHEATER_OTA586
        .onAppear { setForeground(hostActive) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            setForeground(hostActive)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            setForeground(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification, object: hostScene)) { _ in
            setForeground(hostActive)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification, object: hostScene)) { _ in
            setForeground(false)
        }
        .onDisappear {
            probe.stop()
            flash.leavePage(active: foreground && hostActive)
            model.revoke()
        }
#else
        .onChange(of: scene) { phase in if phase != .active { model.revoke() } }
        .onDisappear { model.revoke() }
#endif
    }
}
#endif
