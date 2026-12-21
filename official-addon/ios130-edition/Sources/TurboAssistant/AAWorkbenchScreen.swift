import SwiftUI
#if os(iOS)
import AuthenticationServices

@MainActor private final class AABrowser: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private weak var window: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? ASPresentationAnchor()
    }

    func login(_ model: AAWorkbenchModel) {
        guard session == nil, let url = model.beginLogin() else { return }
        window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        let browser = ASWebAuthenticationSession(url: url, callbackURLScheme: "agents-anywhere") { [weak self] callback, _ in
            Task { @MainActor in
                self?.session = nil
                await model.finishLogin(callback)
            }
        }
        browser.presentationContextProvider = self
        session = browser
        if !browser.start() {
            session = nil
            Task { await model.finishLogin(nil) }
        }
    }
}
#endif

@MainActor struct AAWorkbenchScreen: View {
    @ObservedObject var model: AAWorkbenchModel
    @State private var draft = AASelection()
    @State private var task = ""
    @State private var editing = false
    @State private var confirmRelease = false
    #if os(iOS)
    @StateObject private var browser = AABrowser()
    #endif

    var body: some View {
        Form {
            Section("Agents Anywhere") {
                if model.storageLocked {
                    Button("重试读取钥匙串") {
                        model.restore()
                        draft = model.account.current?.selection ?? AASelection()
                        if model.loggedIn { Task { await model.refresh(draft) } }
                    }
                } else if model.loggedIn {
                    LabeledContent("已登录", value: model.account.user)
                    Button("退出登录", role: .destructive) { model.logout(); draft = AASelection(); task = "" }
                        .disabled(model.account.locked || model.busy)
                } else {
                    #if os(iOS)
                    Button("通过官方页面登录") { browser.login(model) }.disabled(model.busy || model.storageLocked)
                    #endif
                }
                if model.busy { ProgressView() }
                if !model.notice.isEmpty { Text(verbatim: model.notice).font(.callout).foregroundStyle(.secondary) }
            }
            if model.loggedIn {
                Group {
                    if model.account.locked { protection }
                    else { bindings; configuration }
                    if let current = model.account.current { conversation(current) }
                    options
                }.disabled(model.busy)
            }
        }
        .navigationTitle("FPS-Agent工作台")
        .task {
            draft = model.account.current?.selection ?? AASelection()
            editing = model.account.current == nil
            if model.loggedIn { await model.refresh(draft) }
        }
        .onChange(of: model.account.current) { current in
            task = ""
            if !editing { draft = current?.selection ?? AASelection() }
        }
        .onChange(of: model.loggedIn) { if $0 { editing = true } }
    }

    private var protection: some View {
        Section("提交待核对") {
            Text("请在电脑端核对任务记录。核对前禁止重发、换绑或退出。")
            if let current = model.account.current {
                Text(current.message).font(.caption).textSelection(.enabled)
                Button("已核对，解除保护", role: .destructive) { confirmRelease = true }
                    .confirmationDialog("确认已在电脑核对？解除保护不会重发或取消远端任务。", isPresented: $confirmRelease, titleVisibility: .visible) {
                        Button("解除保护", role: .destructive) { _ = model.end(current, releasePending: true) }
                    }
            }
        }
    }

    @ViewBuilder private var bindings: some View {
        if !model.account.bindings.isEmpty {
            Section("已保存的目标") {
                ForEach(model.account.bindings) { binding in
                    Button {
                        draft = binding.selection
                        editing = true
                        Task { await model.refresh(binding.selection) }
                    } label: {
                        Label(binding.label, systemImage: model.account.active == binding.id ? "checkmark.circle.fill" : "desktopcomputer")
                    }
                    .swipeActions { Button("移除", role: .destructive) { model.remove(binding) } }
                }
            }
        }
    }

    private var configuration: some View {
        Section {
            DisclosureGroup("调度配置", isExpanded: $editing) {
                Button("刷新目录") { Task { await model.refresh(draft) } }
                picker("电脑设备", \.connector, model.directory.connectors)
                picker("项目", \.project, model.directory.projects)
                picker("DSH 运行时", \.runtime, model.directory.runtimes)
                picker("会话", \.session, model.directory.sessions)
                picker("模型与推理", \.model, model.directory.models)
                picker("执行权限", \.permission, model.directory.permissions)
                TextField("语音别名，如办公室电脑", text: $draft.alias)
                Text("新建会话将在下次发送时创建，已有会话沿用原模型与权限。每个运行时可保存一个目标，填写别名可保留多个目标。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("核验并保存绑定") {
                    let target = draft
                    Task {
                        await model.refresh(target, bind: true)
                        if model.account.current?.selection == target { editing = false }
                    }
                }
            }
        }
    }

    private func picker(_ title: String, _ field: WritableKeyPath<AASelection, String>, _ rows: [AAOption]) -> some View {
        let selection = Binding(get: { draft[keyPath: field] }, set: { value in
            guard draft[keyPath: field] != value else { return }
            if field == \.connector { draft = AASelection() }
            if field == \.runtime { draft.model = ""; draft.permission = ""; draft.alias = "" }
            draft[keyPath: field] = value
            if field == \.connector || field == \.runtime || field == \.project {
                draft.session = ""
                let target = draft
                Task { await model.refresh(target) }
            }
        })
        return Picker(title, selection: selection) {
            Text(field == \.session ? "新建会话" : "请选择").tag("")
            if !selection.wrappedValue.isEmpty && !rows.contains(where: { $0.id == selection.wrappedValue }) {
                Text("待核验 · " + selection.wrappedValue).tag(selection.wrappedValue)
            }
            ForEach(rows) { row in
                Text(row.title + (row.available ? "" : "（不可用）")).tag(row.id).disabled(!row.available)
            }
        }
    }

    @ViewBuilder private func conversation(_ binding: AABinding) -> some View {
        Section(binding.label + " · " + model.result.status.rawValue) {
            Text(binding.selection.session.isEmpty ? "下次发送时创建会话" : binding.selection.session).font(.caption)
            if !binding.pending {
                TextField("发送给当前 DSH", text: $task, axis: .vertical).lineLimit(1...4)
                Button("派发任务") {
                    let text = task
                    Task { _ = await model.dispatch(text, to: binding) }
                }.disabled(task.isEmpty || editing || draft != binding.selection)
                if editing || draft != binding.selection {
                    Text("请先核验并保存调度配置，或放弃修改后向当前目标发送。").font(.caption)
                    Button("放弃修改") { draft = binding.selection; editing = false }
                }
            }
            if !binding.selection.session.isEmpty {
                Button("查询状态和历史") { Task { _ = await model.query(binding) } }
                if !binding.pending {
                    if !model.refreshFailed, let issue = model.result.historyIssue {
                        Text("已更新运行状态，历史暂不可用。\(issue) 前台将自动重试。")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let issue = model.refreshIssue {
                        Text(verbatim: issue).foregroundStyle(.orange)
                        Text(model.lastRefresh == nil ? "暂无成功查询，前台将自动重试。" : "当前显示上次结果，前台将自动重试。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let updated = model.lastRefresh {
                        LabeledContent("上次更新") { Text(updated, style: .time) }
                    }
                    Text("前台持续刷新，离开本页仍有效。结束跟踪不会停止远端任务。").font(.caption)
                    Button("结束本地跟踪") { _ = model.end(binding) }
                }
            }
        }
        if !model.result.history.isEmpty {
            Section("最近消息") {
                ForEach(Array(model.result.history.enumerated()), id: \.offset) { pair in
                    Text(verbatim: pair.element).textSelection(.enabled)
                }
            }
        }
    }

    private func preference(_ key: WritableKeyPath<AAAccount, Bool>) -> Binding<Bool> {
        Binding(get: { model.account[keyPath: key] }, set: { model.preference(key, $0) })
    }

    private var options: some View {
        Section("语音和镜片") {
            Toggle("启用语音派发", isOn: preference(\.voice))
            Text("试说“DSH，检查项目”“查询 DSH 状态”或“结束 DSH 会话”。多个别名时请点名，如“继续办公室电脑，检查项目”。").font(.caption)
            Toggle("镜片显示 FPS-Agent 卡片", isOn: preference(\.showCard))
            if model.account.showCard {
                Toggle("显示完成摘要", isOn: preference(\.showSummary))
                Text(verbatim: model.card).font(.callout.monospaced())
            }
        }
    }
}
