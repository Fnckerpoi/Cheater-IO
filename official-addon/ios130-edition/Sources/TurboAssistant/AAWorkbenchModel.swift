import Foundation
import Combine

@MainActor final class AAWorkbenchModel: ObservableObject {
    @Published private(set) var account = AAAccount()
    @Published private(set) var directory = AADirectory()
    @Published private(set) var result = AATimeline(status: .unconfigured)
    @Published private(set) var notice = ""
    @Published private(set) var busy = false
    @Published private(set) var storageLocked = false
    var onCaption: ((String?) -> Void)? {
        didSet { if account.showCard { onCaption?(card) } }
    }
    var loggedIn: Bool { !account.token.isEmpty }
    var card: String {
        result.status.card(target: account.current?.label ?? "未绑定电脑", summary: account.showSummary ? result.answer : nil)
    }
    private let client: AAClient
    private let load: () throws -> AAAccount?
    private let save: (AAAccount) throws -> Void
    private var generation = 0
    private var polling: Task<Void, Never>?
    private var oauth: AAOAuth?
    private var exchangingCode = false

    init(client: AAClient = AAClient(),
         load: @escaping () throws -> AAAccount? = { try ProtectedStore().load(AAAccount.self, name: "aa.workbench.v1") },
         save: @escaping (AAAccount) throws -> Void = { try ProtectedStore().save($0, name: "aa.workbench.v1") }) {
        self.client = client
        self.load = load
        self.save = save
        restore()
    }

    func restore() {
        guard storageLocked || (!loggedIn && !busy) else { return }
        do {
            account = try load() ?? AAAccount()
            storageLocked = false
            notice = ""
            result = AATimeline(status: account.current?.initial ?? .unconfigured)
            if account.showCard { onCaption?(card) }
        } catch {
            storageLocked = true
            notice = "无法读取 AA 记录，请解锁设备后重试。"
        }
    }

    func stop() {
        // Presenting ASWebAuthenticationSession can suspend the host. The one-shot PKCE
        // challenge remains valid for five minutes, including the return to the app.
        if !exchangingCode {
            generation += 1
            busy = false
        }
        polling?.cancel()
        polling = nil
        if account.showCard { onCaption?(nil) }
    }

    private func check(_ ticket: Int) throws {
        try Task.checkCancellation()
        if ticket != generation { throw CancellationError() }
    }

    private func commit(_ next: AAAccount) throws {
        do { try save(next) } catch { throw AAError.storage }
        let changed = next.current != account.current
        let hide = account.showCard && !next.showCard
        account = next
        if changed {
            polling?.cancel()
            result = AATimeline(status: next.current?.initial ?? .unconfigured)
        }
        if hide { onCaption?(nil) }
        if next.showCard { onCaption?(card) }
    }

    private func run(_ operation: (Int) async throws -> String) async -> String {
        guard !storageLocked else { return notice }
        guard !busy else { return "AA 正在处理上一项操作，请稍后再试。" }
        busy = true
        let ticket = generation
        defer { if generation == ticket { busy = false } }
        do {
            let message = try await operation(ticket)
            try check(ticket)
            notice = message
        } catch {
            guard ticket == generation else { return "操作已停止" }
            notice = account.locked ? AAStatus.pending.detail : (error as? AAError)?.errorDescription ?? "AA 请求中断，请稍后重试。"
        }
        return notice
    }

    func beginLogin() -> URL? {
        guard !busy, !account.locked, !storageLocked, !loggedIn else { return nil }
        oauth = AAOAuth()
        return oauth?.url
    }

    func finishLogin(_ callback: URL?) async {
        guard var challenge = oauth else { return }
        oauth = nil
        exchangingCode = true
        _ = await run { ticket in
            guard let callback else { throw AAError.authorization }
            let next = try await client.authenticate(challenge.consume(callback))
            try check(ticket)
            try commit(next)
            return "登录成功，请选择目标。"
        }
        exchangingCode = false
        if loggedIn { await refresh(AASelection()) }
    }

    func logout() {
        guard !account.locked, !storageLocked, !exchangingCode else { return }
        oauth = nil
        stop()
        do {
            try commit(AAAccount())
            directory = AADirectory()
            notice = "已退出登录，远端任务不受影响。"
        } catch { notice = error.localizedDescription }
    }

    func preference(_ key: WritableKeyPath<AAAccount, Bool>, _ value: Bool) {
        guard !busy, loggedIn, !storageLocked else { return }
        var next = account
        next[keyPath: key] = value
        do { try commit(next) } catch { notice = error.localizedDescription }
    }

    func refresh(_ draft: AASelection, bind: Bool = false) async {
        guard loggedIn, !account.locked else { return }
        _ = await run { ticket in
            let choices = try await client.directory(draft, token: account.token)
            try check(ticket)
            directory = choices
            guard bind else { return "目录已刷新" }
            try choices.validate(draft)
            var next = account
            let name = choices.connectors.first { $0.id == draft.connector }?.title ?? draft.connector
            try next.bind(draft, computer: name)
            try commit(next)
            return "已绑定 " + (next.current?.label ?? name)
        }
    }

    func remove(_ binding: AABinding) {
        guard !busy, !account.locked, !storageLocked else { return }
        var next = account
        next.bindings.removeAll { $0.id == binding.id }
        if next.active == binding.id { next.active = "" }
        do { try commit(next); notice = "已移除本地绑定" } catch { notice = error.localizedDescription }
    }

    func end(_ binding: AABinding, releasePending: Bool = false) -> String {
        guard !busy, !storageLocked, let i = account.bindings.firstIndex(of: binding),
              !account.locked || (binding.pending && releasePending) else { return "请先在 AA 核对提交结果。" }
        var next = account
        next.bindings[i].pending = false
        next.bindings[i].message = ""
        if !releasePending { next.bindings[i].selection.session = "" }
        do {
            try commit(next)
            notice = releasePending ? "已解除提交保护，未重发任务。" : "已结束本地跟踪，远端任务不受影响。"
        } catch { notice = error.localizedDescription }
        return notice
    }

    func handleVoice(_ text: String) async -> String? {
        let aliases = account.bindings.map { $0.selection.alias }.filter { !$0.isEmpty }
        guard let command = AAVoice.parse(text, aliases: aliases) else { return nil }
        guard account.voice else { return "AA 语音派发已关闭。" }
        func target(_ name: String?) -> AABinding? {
            guard let name else { return account.current }
            return account.bindings.first { AAVoice.key($0.selection.alias) == AAVoice.key(name) }
        }
        let missing = "请先在 AA 工作台登录并绑定电脑。"
        switch command {
        case .send(let task, let name):
            if aliases.count >= 2 && name == nil { return "请明确指定电脑别名，例如继续办公室电脑，检查项目。" }
            guard let binding = target(name) else { return missing }
            return await dispatch(task, to: binding)
        case .status(let name):
            guard let binding = target(name) else { return missing }
            return await query(binding)
        case .end(let name):
            guard let binding = target(name) else { return missing }
            return end(binding)
        }
    }

    func dispatch(_ text: String, to binding: AABinding) async -> String {
        let task = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.locked else { return AAStatus.pending.detail }
        return await run { ticket in
            guard loggedIn, let i = account.bindings.firstIndex(of: binding) else { throw AAError.invalidTarget }
            guard (2...500).contains(task.utf16.count), task.rangeOfCharacter(from: .controlCharacters) == nil,
                  !task.contains(account.token), !task.lowercased().contains("sk-"), !task.lowercased().contains("bearer ")
            else { throw AAError.invalidTask }
            let target = binding.selection, token = account.token
            let choices = try await client.directory(target, token: token)
            try check(ticket)
            try choices.validate(target)
            let id = "msg_" + UUID().uuidString
            let path = "sessions/" + (target.session.isEmpty ? "create-and-start" : target.session + "/runtime/messages")
            let body = target.message(task, id: id)
            // Persist before sending. An interrupted write or a lost response must never trigger a retry.
            var next = account
            next.active = binding.id
            next.bindings[i].message = id
            next.bindings[i].pending = true
            try commit(next)
            let response: Object
            do {
                do {
                    response = try await client.request(path, token: token, body: body)
                } catch AAError.http(409, let code) where !target.session.isEmpty && code.lowercased().contains("takeover") {
                    try check(ticket)
                    _ = try await client.request("sessions/" + target.session + "/takeover", token: token, body: [:])
                    try check(ticket)
                    response = try await client.request(path, token: token, body: body)
                }
            } catch AAError.http(let status, let code) {
                try check(ticket)
                if [401, 403, 422].contains(status) || (!target.session.isEmpty && [404, 409, 410].contains(status)) {
                    next.bindings[i] = binding
                    try commit(next)
                }
                throw AAError.http(status, code)
            }
            try check(ticket)
            if target.session.isEmpty {
                let direct = response.aaText("sessionId", "id")
                let nested = (response["session"] as? Object)?.aaText("id", "sessionId") ?? ""
                let session = direct.isEmpty ? nested : direct
                guard AASelection.safeID(session) else { throw AAError.invalidResponse }
                next.bindings[i].selection.session = session
            }
            next.bindings[i].pending = false
            try commit(next)
            result = AATimeline(status: .submitted)
            if account.showCard { onCaption?(card) }
            poll(next.bindings[i])
            return "已提交给 " + binding.label + "，可查询 DSH 状态。"
        }
    }

    func query(_ binding: AABinding) async -> String {
        guard !account.locked || binding.pending else { return AAStatus.pending.detail }
        let session = binding.selection.session
        guard AASelection.safeID(session) else { return binding.pending ? AAStatus.pending.detail : "当前没有可查询的会话。" }
        return await run { ticket in
            guard loggedIn, let i = account.bindings.firstIndex(of: binding) else { throw AAError.invalidTarget }
            let path = "sessions/" + session, token = account.token
            let state = try await client.request(path + "/runtime/state", token: token)
            try check(ticket)
            let timeline = try await client.request(path + "/timeline?mode=latest&limit=200", token: token)
            try check(ticket)
            let value = try AATimeline.evaluate(binding, state: state, timeline: timeline)
            if binding.pending && !value.matched { return AAStatus.pending.detail }
            if binding.pending || account.active != binding.id {
                var next = account
                next.active = binding.id
                next.bindings[i].pending = false
                try commit(next)
            }
            result = value
            if account.showCard { onCaption?(card) }
            if value.status == .approval { return AAStatus.approval.detail }
            return value.status.rawValue + (value.answer.isEmpty ? "" : "。" + value.answer)
        }
    }

    private func poll(_ binding: AABinding) {
        polling?.cancel()
        polling = Task { [weak self] in
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, self.account.current == binding,
                      [.submitted, .running, .unknown, .approval].contains(self.result.status) else { return }
                if !self.busy { _ = await self.query(binding) }
            }
        }
    }
}
