import Foundation
import Testing
@testable import TurboAssistant

private let testModel = "dsh:model:" + Data(#"["provider","model","high"]"#.utf8).aaBase64
private let testPermission = "dsh:permission:" + Data("read-only".utf8).aaBase64
private let selection = AASelection(connector: "pc", project: "project", runtime: "r1", model: testModel,
                                    permission: testPermission, alias: "办公室电脑")

private final class AAStub {
    var saved = AAAccount(user: "user", token: "test-only-token")
    var requests = [URLRequest]()
    var handler: (URLRequest) throws -> Object = { _ in throw AAError.invalidResponse }
    var failSave = false

    @MainActor func model() -> AAWorkbenchModel {
        let client = AAClient { request in
            self.requests.append(request)
            #expect(request.url?.host == "web.agents-anywhere.com")
            #expect(request.url?.scheme == "https")
            switch request.url?.path {
            case "/api/v2/connectors": return ["connectors": [["id": "pc", "name": "工作站"]]]
            case "/api/v2/projects": return ["projects": [["id": "project", "connectorId": "pc"]]]
            case "/api/v2/connectors/pc/runtimes":
                let runtime: Object = ["runtimeId": "r1", "runtimeType": "dsh", "available": true,
                                       "status": "running", "active": true, "configured": true]
                return ["connectorId": "pc", "runtimes": [runtime]]
            case "/api/v2/connectors/pc/runtimes/r1/catalogs/model":
                let model: Object = ["displayName": "M", "reasoningItems": [["selectionId": testModel, "displayName": "high"]]]
                return ["catalog": ["runtime": "dsh", "models": [model]]]
            case "/api/v2/connectors/pc/runtimes/r1/catalogs/permission":
                let permission: Object = ["displayName": "只读", "id": testPermission, "metadata": ["enabled": true]]
                return ["catalog": ["runtime": "dsh", "permissions": [permission]]]
            case "/api/v2/sessions/list":
                let session: Object = ["id": "s1", "projectId": "project", "connectorId": "pc", "runtimeId": "r1",
                                       "runtimeType": "dsh", "archived": false, "status": "idle"]
                return ["sessions": [session]]
            default: return try self.handler(request)
            }
        }
        return AAWorkbenchModel(client: client, load: { self.saved }, save: {
            if self.failSave { throw AAError.storage }
            self.saved = $0
        })
    }
}

@Suite @MainActor struct AATests {
    @Test func renamedWorkbenchKeepsPreviousCommands() {
        for label in ["FPS-Agent工作台", "FPS-Agent", "FPS Agent", "AA工作台", "AA", "DSH"] {
            #expect(AAVoice.parse("查询" + label + "状态", aliases: []) == .status(nil))
            #expect(AAVoice.parse(label + "，检查项目", aliases: []) == .send("检查项目", nil))
            #expect(AAVoice.parse(label + " 是什么", aliases: []) == nil)
        }
        #expect(AAStatus.running.card(target: "Mac", summary: nil).hasPrefix("FPS-Agent工作台"))
    }

    @Test func authorization() async throws {
        var oauth = AAOAuth()
        #expect(oauth.url.absoluteString.contains("code_challenge_method=S256"))
        #expect(!oauth.url.absoluteString.contains(oauth.verifier))
        let good = try #require(URL(string: AAOAuth.redirect + "?code=demo&state=" + oauth.state))
        let bad = try #require(URL(string: good.absoluteString + "&code=other"))
        #expect(throws: AAError.self) { try oauth.consume(bad) }
        let expired = oauth.started.addingTimeInterval(301)
        #expect(throws: AAError.self) { try oauth.consume(good, now: expired) }
        let form = try oauth.consume(good)
        #expect(throws: AAError.self) { try oauth.consume(good) }
        let stub = AAStub()
        stub.saved = AAAccount()
        stub.handler = { req in
            if req.url?.path == "/api/v2/oauth/token" {
                #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
                #expect(req.httpBody == form)
                return ["access_token": "test-only", "token_type": "Bearer"]
            }
            #expect(req.url?.path == "/api/v2/auth/me")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
            return ["userId": "fixture"]
        }
        let client = AAClient(send: { try stub.handler($0) })
        let account = try await client.authenticate(form)
        #expect(account.user == "fixture")
    }

    @Test func browserSuspensionPreservesAuthorization() async throws {
        let stub = AAStub()
        stub.saved = AAAccount()
        stub.handler = { request in
            if request.url?.path == "/api/v2/oauth/token" { return ["access_token": "test-only", "token_type": "Bearer"] }
            return ["userId": "demo-user"]
        }
        let model = stub.model()
        let login = try #require(model.beginLogin())
        let state = try #require(login.absoluteString.components(separatedBy: "&state=").last)
        model.stop()
        let callback = try #require(URL(string: AAOAuth.redirect + "?code=demo&state=" + state))
        await model.finishLogin(callback)
        #expect(stub.saved.user == "demo-user")
        await model.finishLogin(callback)
        #expect(stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    }

    @Test func rejectsForeignAndArchivedSessions() throws {
        let good: Object = ["id": "s1", "projectId": "project", "connectorId": "pc", "runtimeId": "r1",
                            "runtime": "dsh", "archived": false, "status": "idle"]
        let changes: [Object] = [["runtimeId": "r2"], ["projectId": "other"], ["archived": true], ["archived": 0],
                                 ["id": "../test"], ["id": "s1?x"], ["status": "deleted"], ["runtime": "other"]]
        let bad = changes.map { good.merging($0) { _, new in new } }
        #expect(AADirectory.sessions(bad, for: selection).isEmpty)
        #expect(AADirectory.sessions([good, good], for: selection).count == 1)
        #expect(!AADirectory.validSelection(testModel, model: false))
        #expect(!AADirectory.validSelection(testPermission + "=", model: false))
    }

    @Test func voiceRouting() async throws {
        let stub = AAStub()
        try stub.saved.bind(selection, computer: "one")
        var other = selection
        other.runtime = "r2"
        #expect(throws: AAError.self) { try stub.saved.bind(other, computer: "two") }
        other.alias = "家里电脑"
        try stub.saved.bind(other, computer: "two")
        let model = stub.model()
        #expect(await model.handleVoice("不要让 DSH 去检查") == nil)
        #expect(await model.handleVoice("DSH 是什么") == nil)
        #expect(await model.handleVoice("DSH 的原理是什么") == nil)
        #expect(AAVoice.parse("让 DSH 检查项目", aliases: []) == .send("检查项目", nil))
        #expect(AAVoice.parse("让DSH检查项目", aliases: []) == .send("检查项目", nil))
        #expect(await model.handleVoice("普通问题") == nil)
        #expect(await model.handleVoice("DSH，检查项目")?.contains("指定电脑") == true)
        #expect(await model.handleVoice("继续办公室电脑，检查 sk-example")?.contains("密钥") == true)
        #expect(stub.requests.isEmpty)
    }

    @Test func createContinueAndEnd() async throws {
        let stub = AAStub(), model = stub.model()
        defer { model.stop() }
        await model.refresh(selection, bind: true)
        #expect(model.directory.models.first?.title == "M · high")
        var ids = [String]()
        stub.handler = { request in
            let body = try jsonObject(#require(request.httpBody))
            let message = try #require(body["clientMessageId"] as? String)
            #expect(stub.saved.current?.pending == true)
            #expect(stub.saved.current?.message == message)
            #expect(message.hasPrefix("msg_"))
            ids.append(message)
            if ids.count == 1 {
                #expect(request.url?.path == "/api/v2/sessions/create-and-start")
                #expect(body["selections"] as? [String: String] == ["model": testModel, "permission": testPermission])
                return ["data": ["session": ["id": "s1"]]]
            }
            #expect(request.url?.path == "/api/v2/sessions/s1/runtime/messages")
            #expect(body.count == 2)
            return [:]
        }
        _ = await model.handleVoice("继续办公室电脑，检查项目")
        #expect(stub.saved.current?.selection.session == "s1")
        _ = await model.handleVoice("DSH，再检查一次")
        #expect(Set(ids).count == 2)
        #expect(model.result.status == .submitted)
        _ = await model.handleVoice("结束 DSH 会话")
        #expect(stub.saved.current?.selection.session == "")
        #expect(stub.requests.filter { $0.httpMethod == "POST" }.count == 2)
    }

    @Test func lockedKeychainCannotOverwritePendingAccount() throws {
        var locked = true, account = AAAccount(user: "demo", token: "fixture")
        try account.bind(selection, computer: "one")
        account.bindings[0].pending = true
        let model = AAWorkbenchModel(client: AAClient(send: { _ in throw AAError.invalidResponse }), load: {
            if locked { throw AAError.storage }
            return account
        }, save: { _ in Issue.record("unexpected write") })
        #expect(model.storageLocked)
        #expect(model.beginLogin() == nil)
        locked = false
        model.restore()
        #expect(!model.storageLocked)
        #expect(model.account.locked)
        #expect(model.result.status == .pending)
    }

    @Test func uncertainDeliverySurvivesRestart() async throws {
        let stub = AAStub()
        try stub.saved.bind(selection, computer: "one")
        stub.handler = { _ in throw URLError(.timedOut) }
        let model = stub.model()
        _ = await model.handleVoice("DSH，检查代码")
        #expect(stub.saved.locked)
        let restored = stub.model()
        restored.logout()
        _ = await restored.handleVoice("结束 DSH 会话")
        _ = await restored.handleVoice("DSH，检查代码")
        #expect(stub.saved.locked)
        #expect(stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
        _ = restored.end(try #require(stub.saved.current), releasePending: true)
        #expect(!stub.saved.locked)
        stub.failSave = true
        _ = await restored.handleVoice("DSH，检查代码")
        #expect(stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    }

    @Test func takeoverOnlyOnExplicitConflict() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        let model = stub.model()
        defer { model.stop() }
        var messages = [String]()
        stub.handler = { request in
            if request.url?.path == "/api/v2/sessions/s1/takeover" { return [:] }
            let body = try jsonObject(#require(request.httpBody))
            messages.append(body.aaText("clientMessageId"))
            if messages.count == 1 { throw AAError.http(409, "takeover_required") }
            return [:]
        }
        _ = await model.handleVoice("DSH，检查项目")
        #expect(messages.count == 2)
        #expect(Set(messages).count == 1)
        #expect(!stub.saved.locked)
        stub.handler = { _ in throw AAError.http(409, "running") }
        _ = await model.handleVoice("DSH，继续检查")
        #expect(!stub.saved.locked)
        #expect(stub.saved.current?.message == messages.first)
        #expect(stub.requests.filter { $0.httpMethod == "POST" }.count == 4)
    }

    @Test func stopRejectsLateResponse() async throws {
        var account = AAAccount(user: "user", token: "fixture")
        var target = selection
        target.session = "s1"
        try account.bind(target, computer: "one")
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (responses, release) = AsyncStream<Void>.makeStream()
        let client = AAClient { _ in
            signal.yield(())
            for await _ in responses { break }
            return ["state": ["sessionId": "s1", "runtimeId": "r1"]]
        }
        let model = AAWorkbenchModel(client: client, load: { account }, save: { _ in })
        let query = Task { await model.handleVoice("查询 DSH 状态") }
        for await _ in started { break }
        model.stop()
        release.yield(())
        let result = await query.value
        #expect(result == "操作已停止")
        #expect(!model.busy)
        #expect(model.result.status == .selected)
    }

    @Test func snapshotRequiresSuccessfulRecentRefreshAndKnownStatus() {
        let time = Date(timeIntervalSince1970: 1_700_000_000.125)
        func encode(_ status: AAStatus, age: TimeInterval = 0, failed: Bool = false) -> String? {
            DualCardSnapshot(status: status, lastRefresh: time, refreshFailed: failed, activeMonitor: nil,
                             now: time.addingTimeInterval(age), uptime: 100)?.text
        }
        let codes: [(AAStatus, String)] = [(.selected, "selected"), (.submitted, "submitted"), (.running, "running"),
                                           (.approval, "approval"), (.completed, "completed"), (.failed, "failed"),
                                           (.idle, "idle"), (.unknown, "unknown")]
        for (status, code) in codes {
            #expect(encode(status, age: 89.999) == "C586/1|1700000000125|\(code)|0|0|0")
        }
        for status in [AAStatus.unconfigured, .ready, .pending] { #expect(encode(status) == nil) }
        #expect(encode(.running, age: 90) == nil)
        #expect(encode(.running, age: -1) == nil)
        #expect(encode(.running, failed: true) == nil)
        #expect(DualCardSnapshot(status: .submitted, lastRefresh: nil, refreshFailed: false, activeMonitor: nil,
                                 now: time, uptime: 100) == nil)
    }

    @Test func queryAndCaption() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        stub.saved.bindings[0].message = "msg_1"
        stub.saved.bindings[0].pending = true
        stub.saved.showCard = true
        stub.handler = { req in
            if req.url?.path.hasSuffix("/runtime/state") == true {
                return ["state": ["sessionId": "s1", "status": "idle", "runtimeId": "r1"]]
            }
            #expect(req.url?.query == "mode=latest&limit=200")
            let user: Object = ["type": "message", "role": "user", "source": ["clientMessageId": "msg_1"]]
            let reply: Object = ["type": "message", "role": "assistant", "status": "done", "content": "仅手机可见"]
            return ["sessionId": "s1", "items": [user, reply]]
        }
        let model = stub.model()
        var caption: String?
        model.onCaption = { caption = $0 }
        _ = await model.handleVoice("查询 DSH 状态")
        #expect(!stub.saved.locked)
        #expect(caption?.contains("已完成") == true)
        #expect(caption?.contains("仅手机可见") == false)
        model.preference(\.showSummary, true)
        #expect(caption?.contains("仅手机可见") == true)
        let last = try #require(model.lastRefresh)
        func snapshot() -> String? {
            DualCardSnapshot(status: model.result.status, lastRefresh: model.lastRefresh, refreshFailed: model.refreshFailed,
                             activeMonitor: nil, now: Date(), uptime: 100)?.text
        }
        let at = Int64(last.timeIntervalSince1970 * 1000)
        #expect(snapshot() == "C586/1|\(at)|completed|0|0|0")
        let success = stub.handler
        stub.handler = { _ in throw URLError(.timedOut) }
        _ = await model.handleVoice("查询 DSH 状态")
        #expect(model.refreshFailed && model.lastRefresh == last)
        #expect(model.refreshIssue?.contains("运行状态失败。请求超时") == true)
        #expect(snapshot() == nil)
        stub.handler = success
        _ = await model.handleVoice("查询 DSH 状态")
        #expect(!model.refreshFailed && snapshot() != nil)
        model.stop()
        #expect(caption == nil)
    }

    @Test func largeHistoryRetriesOnlyReadAndPreservesAttribution() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        stub.saved.bindings[0].message = "not-in-window"
        let binding = try #require(stub.saved.current)
        var pages = [String]()
        stub.handler = { req in
            #expect(req.httpMethod == "GET")
            if req.url?.path.hasSuffix("/runtime/state") == true {
                return ["state": ["sessionId": "s1", "runtimeId": "r1", "status": "idle"]]
            }
            let page = req.url?.query ?? ""
            pages.append(page)
            guard page == "mode=latest&limit=10" else { throw AAError.responseTooLarge }
            return ["sessionId": "s1", "items": [["type": "message", "role": "assistant", "content": "其他回复"]]]
        }
        let model = stub.model()
        defer { model.stop() }
        _ = await model.query(binding)
        #expect(pages == [200, 50, 10].map { "mode=latest&limit=\($0)" })
        #expect(model.result.status == .unknown && model.result.answer.isEmpty)
        #expect(!model.refreshFailed && model.lastRefresh != nil)
    }

    @Test func historyErrorsAreBoundedAndRedacted() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        let binding = try #require(stub.saved.current)
        var pages = 0
        var failure: AAError = .http(403, "private detail")
        stub.handler = { req in
            if req.url?.path.hasSuffix("/runtime/state") == true { return ["state": ["sessionId": "s1", "runtimeId": "r1"]] }
            pages += 1
            throw failure
        }
        let model = stub.model()
        defer { model.stop() }
        let denied = await model.query(binding)
        #expect(pages == 1 && denied.contains("会话历史失败") && denied.contains("403"))
        #expect(!denied.contains("private detail") && model.lastRefresh == nil)
        failure = .responseTooLarge
        _ = await model.query(binding)
        #expect(pages == 5 && model.refreshIssue?.contains("过大") == true)
        stub.handler = { req in
            if req.url?.path.hasSuffix("/runtime/state") == true {
                return ["state": ["sessionId": "s1", "runtimeId": "r1", "status": "running"]]
            }
            return ["sessionId": "wrong", "items": [Object]()]
        }
        _ = await model.query(binding)
        #expect(model.refreshIssue?.contains("会话校验失败") == true)
        #expect(model.lastRefresh == nil)
    }

    @Test func selectedSessionKeepsVerifiedStatusWhenHistoryIsMalformed() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        let binding = try #require(stub.saved.current)
        let model = stub.model()
        defer { model.stop() }
        var state: Object = ["sessionId": "s1", "runtimeId": "r1", "runtime": "dsh", "status": "running"]
        var timeline: Object = ["sessionId": "s1", "items": ["wrong type"]]
        var failure: AAError?
        stub.handler = { request in
            #expect(request.httpMethod == "GET")
            if request.url?.path.hasSuffix("/runtime/state") == true { return ["state": state] }
            if let failure { throw failure }
            return timeline
        }
        for issue in [nil, AAError.invalidJSON, .responseTooLarge] {
            failure = issue
            _ = await model.query(binding)
            #expect(!model.refreshFailed && model.result.status == .running)
            #expect(model.result.historyIssue != nil && model.result.answer.isEmpty && model.result.history.isEmpty)
            let stamp = try #require(model.lastRefresh)
            let snap = DualCardSnapshot(status: model.result.status, lastRefresh: stamp, refreshFailed: model.refreshFailed,
                                        activeMonitor: nil, now: stamp, uptime: 10)
            #expect(snap?.text.contains("|running|") == true)
        }
        let last = model.lastRefresh
        for issue in [AAError.http(401, "private"), .http(403, "private"), .http(404, "private")] {
            failure = issue
            _ = await model.query(binding)
            #expect(model.refreshFailed && model.lastRefresh == last && !model.notice.contains("private"))
        }
        failure = nil
        state["runtimeId"] = "other"
        _ = await model.query(binding)
        #expect(model.refreshFailed && model.lastRefresh == last)
        state["runtimeId"] = "r1"
        state["status"] = "idle"
        timeline = ["sessionId": "s1", "items": [["type": "message", "role": "assistant", "content": "仅历史"]]]
        _ = await model.query(binding)
        #expect(!model.refreshFailed && model.result.status == .idle && model.result.historyIssue == nil)
        #expect(model.result.answer.isEmpty && model.result.history.count == 1)
    }

    @Test func homePreviewTracksCurrentTurnWithoutClaimingVoiceReply() throws {
        var target = selection
        target.session = "s1"
        var binding = AABinding(selection: target, computer: "one")
        let first: Object = ["type": "message", "role": "user", "content": "旧问题",
                             "source": ["clientMessageId": "local"], "turnId": "a"]
        let old: Object = ["type": "message", "role": "assistant", "status": "done", "content": "旧答案", "turnId": "a"]
        let question: Object = ["type": "message", "role": "user", "turnId": "b", "content": ["text": "新问题"]]
        let reply: Object = ["type": "message", "role": "assistant", "turnId": "b", "status": "done",
                             "content": ["text": "新答案", "reasoning": "隐藏推理"]]
        func read(_ rows: [Object], _ status: String = "idle") throws -> AATimeline {
            let state: Object = ["sessionId": "s1", "runtimeId": "r1", "status": status]
            return try AATimeline.evaluate(binding, state: ["state": state], timeline: ["sessionId": "s1", "items": rows])
        }
        let selected = try read([first, old])
        #expect(!selected.matched && selected.answer.isEmpty && selected.homeTurn?.summary == "旧答案")
        binding.message = "local"
        let rows = [first, old, question]
        let fresh = try read(rows + [old])
        #expect(fresh.homeTurn?.input == "新问题" && fresh.homeTurn?.summary == "")
        let completed = try read(rows + [reply])
        #expect(completed.answer.isEmpty && completed.homeTurn?.summary == "新答案")
        #expect(completed.homeTurn?.status == .completed)
        for status in ["running", "pending", "waiting_approval", "failed", "stopping", "unknown"] {
            let working = try read(rows + [reply], status)
            #expect(working.homeTurn?.input == "新问题" && working.homeTurn?.summary == "")
        }
        let failed = try read(rows + [reply, ["type": "turn.end", "turnId": "b", "status": "cancelled"]])
        #expect(failed.homeTurn?.status == .failed && failed.homeTurn?.summary == "")
        let stale = try read([question, reply])
        #expect(stale.homeTurn == nil)
        binding.message = ""
        #expect(try read([reply]).homeTurn == nil)
    }

    @Test func malformedHistoryCannotConfirmDispatch() async throws {
        for pending in [true, false] {
            let stub = AAStub()
            var target = selection
            target.session = "s1"
            try stub.saved.bind(target, computer: "one")
            stub.saved.bindings[0].message = "msg_1"
            stub.saved.bindings[0].pending = pending
            stub.handler = { req in
                if req.url?.path.hasSuffix("/runtime/state") == true {
                    return ["state": ["sessionId": "s1", "runtimeId": "r1", "status": "running"]]
                }
                return ["sessionId": "s1"]
            }
            let model = stub.model()
            defer { model.stop() }
            let current = try #require(stub.saved.current)
            _ = await model.query(current)
            #expect(model.refreshFailed && model.lastRefresh == nil && stub.saved.locked == pending)
            #expect(!model.result.matched && model.result.answer.isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1))) func foregroundRefreshContinuesAfterThirtyRounds() async throws {
        var account = AAAccount(user: "demo", token: "fixture")
        var target = selection
        target.session = "s1"
        try account.bind(target, computer: "one")
        account.bindings[0].message = "msg_1"
        let (events, signal) = AsyncStream<Duration>.makeStream()
        var waits = events.makeAsyncIterator()
        var rounds = 0
        let client = AAClient { request in
            #expect(request.httpMethod == "GET")
            if request.url?.path.hasSuffix("/runtime/state") == true {
                rounds += 1
                if rounds == 32 { throw URLError(.timedOut) }
                return ["state": ["sessionId": "s1", "runtimeId": "r1", "status": rounds >= 34 ? "idle" : "running"]]
            }
            let user: Object = ["type": "message", "role": "user", "source": ["clientMessageId": "msg_1"]]
            let reply: Object = ["type": "message", "role": "assistant", "status": "done", "content": "回复 \(rounds)"]
            return ["sessionId": "s1", "items": [user, reply]]
        }
        let model = AAWorkbenchModel(client: client, sleep: { delay in
            signal.yield(delay)
            if rounds >= 35 { try await Task.sleep(for: .seconds(60)) }
        }, load: { account }, save: { account = $0 })
        defer { model.stop() }
        for index in 1...35 {
            let interval = await waits.next()
            #expect(interval == (index < 34 ? .seconds(5) : .seconds(30)))
        }
        #expect(rounds == 35 && !model.busy && !model.refreshFailed)
        #expect(model.result.status == .completed && model.result.answer == "回复 35")
        model.stop()
        model.stop()
        await Task.yield()
        #expect(rounds == 35)
        model.resume()
        model.resume()
        let resumed = await waits.next()
        #expect(resumed == .seconds(30))
        #expect(rounds == 36 && model.result.answer == "回复 36")
        _ = model.end(try #require(account.current))
        model.stop()
        model.resume()
        await Task.yield()
        #expect(rounds == 36 && model.result.status == .ready)
    }

    @Test func pendingSessionNeverAutoRetries() async throws {
        let stub = AAStub()
        var target = selection
        target.session = "s1"
        try stub.saved.bind(target, computer: "one")
        stub.saved.bindings[0].pending = true
        stub.saved.bindings[0].message = "unknown"
        let model = stub.model()
        model.stop()
        model.resume()
        await Task.yield()
        #expect(stub.requests.isEmpty && model.account.locked)
    }

    @Test func turnAttributionAndPrivacy() throws {
        var binding = AABinding(selection: selection, computer: "one", message: "msg_1")
        binding.selection.session = "s1"
        let state: Object = ["state": ["sessionId": "s1", "status": "idle", "runtimeId": "r1"]]
        let user: Object = ["type": "message", "role": "user", "source": ["clientMessageId": "msg_1"]]
        let reply: Object = ["type": "message", "role": "assistant", "status": "done", "turnId": "t", "content": [["text": "任务完成"]]]
        func evaluate(_ items: [Object]) throws -> AATimeline {
            try AATimeline.evaluate(binding, state: state, timeline: ["sessionId": "s1", "items": items, "hasMore": true])
        }
        #expect(try evaluate([reply]).status == .unknown)
        #expect(try evaluate([user]).status == .idle)
        #expect(try evaluate([user, reply, user]).status == .unknown)
        #expect(try evaluate([user, reply, ["type": "turn.end", "turnId": "t", "status": "cancelled"]]).status == .failed)
        let value = try evaluate([["item": user], ["item": reply]])
        #expect(value.status == .completed)
        #expect(value.answer == "任务完成")
        #expect(!value.status.card(target: "测试", summary: nil).contains(value.answer))
        #expect(value.status.card(target: "测试", summary: value.answer).contains(value.answer))
        #expect(!AAStatus.running.card(target: "测试", summary: value.answer).contains(value.answer))
    }
}
