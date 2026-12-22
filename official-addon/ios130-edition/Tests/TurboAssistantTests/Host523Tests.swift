import Foundation
import Testing
@testable import TurboAssistant
#if os(iOS)
import UIKit
#endif

@Suite struct Host523Tests {
    @Test func questionsRequireOptInAndAvoidDeviceCommands() {
        var gate = VoiceCommands()
        let question = "项目排期如何"
        #expect(gate.accept(question, session: "q", aliases: []) == nil)
        #expect(gate.accept(question, session: "q", aliases: [], questions: true) == .model(question))
        #expect(gate.accept(question, session: "q", aliases: [], questions: true) == nil)
        for text in ["打电话给我吗", "怎么打开导航", "DSH 是什么", "查知识库状态？", "办公室的任务是什么",
                     "验证码是多少", "问模型", "帮我拍照", "发消息给谁？", "普通陈述"] {
            #expect(gate.accept(text, session: "r", aliases: ["办公室"], questions: true) == nil)
        }
        #expect(gate.accept("DSH，检查项目", session: "t", aliases: [], questions: true) == .workbench("DSH，检查项目"))
        #expect(gate.accept("查询知识库，进度如何", session: "t", aliases: [], questions: true) == .knowledge("进度如何"))
    }

    @Test func onlyExplicitReadOnlyRequestsInBackground() {
        var gate = VoiceCommands()
        for text in ["项目排期如何？", "DSH，检查项目", "查询 DSH 状态", "继续办公室，检查代码", "结束 DSH 会话"] {
            #expect(gate.accept(text, session: "z", aliases: ["办公室"], questions: true, background: true) == nil)
        }
        #expect(gate.accept("问模型，项目排期如何", session: "z", aliases: [], background: true) == .model("项目排期如何"))
        #expect(gate.accept("查知识库，资料", session: "z", aliases: [], background: true) == .knowledge("资料"))
        #expect(gate.accept("查知识库，资料", session: "z", aliases: []) == nil)
        #expect(gate.accept("问模型，项目排期如何", session: " ", aliases: [], background: true) == nil)
    }

    @Test func voiceDeadlineIsAbsolute() {
        let start = ContinuousClock.now
        var window = VoiceWindow()
        #expect(!window.started && !window.allowsBackground())
        window.start(background: false, now: start)
        #expect(window.started && !window.allowsBackground(at: start))
        window.start(background: true, now: start)
        #expect(window.allowsBackground(at: start.advanced(by: .seconds(599))))
        #expect(!window.allowsBackground(at: start.advanced(by: .seconds(600))))
        #expect(!window.allowsBackground(at: start.advanced(by: .seconds(999))))
    }

    @Test func answerCaptionIsOptionalAndBounded() {
        #expect(answerCaption(String(repeating: "语", count: 345), display: true)?.count == 120)
        #expect(answerCaption("内容", display: false) == nil)
        #expect(answerCaption("  ", display: true) == nil)
        #expect(answerCaption(" 内容 ", display: true) == "内容")
    }

    @Test func explicitVoiceCommandsOnly() {
        var gate = VoiceCommands()
        #expect(gate.accept("今天天气如何", session: "one", aliases: []) == nil)
        #expect(gate.accept("查询知识库状态", session: "one", aliases: []) == nil)
        #expect(gate.accept("查知识库，排班", session: "one", aliases: []) == .knowledge("排班"))
        #expect(gate.accept("DSH，查看进度", session: "", aliases: []) == nil)
        let command = "继续办公室，检查项目"
        #expect(gate.accept(command, session: "two", aliases: ["办公室"]) == .workbench(command))
        #expect(gate.accept(command, session: "two", aliases: ["办公室"]) == nil)
        #expect(gate.accept(command, session: "new", aliases: []) == nil)
    }

    @Test func standard609RequiresExactProjectIdentityAndExcludesExperimentalFeatures() {
        let info = ["CFBundleIdentifier": Host523Identity.projectID,
                    "CFBundleShortVersionString": "1.1.5", "CFBundleVersion": "609"]
        #expect(Host523Identity.matches(info))
        #expect(Host523Identity.supportsInteraction(info))
        #expect(!Host523Identity.isResearch586(info))
        for (key, value) in [("CFBundleIdentifier", "com.rayneo.venus.pub"),
                             ("CFBundleIdentifier", Host523Identity.projectID + ".widget"),
                             ("CFBundleShortVersionString", "1.1.1"), ("CFBundleVersion", "586")] {
            var wrong = info
            wrong[key] = value
            #expect(!Host523Identity.matches(wrong))
            #expect(!Host523Identity.supportsInteraction(wrong))
        }
    }

    @Test func testOnlyKnownVersionBuildPairsAreAdmitted() {
        let info = ["CFBundleIdentifier": "com.rayneo.venus.pub", "CFBundleShortVersionString": "1.0.30", "CFBundleVersion": "523"]
        #expect(Host523Identity.matches(info))
        #expect(!Host523Identity.supportsInteraction(info))
        var current = info
        current["CFBundleShortVersionString"] = "1.1.1"
        #expect(!Host523Identity.matches(current))
        current["CFBundleVersion"] = "586"
        #expect(Host523Identity.matches(current))
        #expect(Host523Identity.supportsInteraction(current))
        #expect(!Host523Identity.isResearch586(info))
        #expect(!Host523Identity.isResearch586(current))
        var research = current
        research["CFBundleIdentifier"] = "com.duriea.CheaterIO"
        #expect(Host523Identity.matches(research))
        #expect(Host523Identity.isResearch586(research))
        for invalid in ["com.duriea.cheaterio", "com.duriea.CheaterIO.ScanLab", "com.duriea.CheaterIO.widget",
                        "com.duriea.cheaterio.research", "com.duriea.turboio.research"] {
            research["CFBundleIdentifier"] = invalid
            #expect(!Host523Identity.matches(research))
            #expect(!Host523Identity.isResearch586(research))
        }
        var older = info
        older["CFBundleIdentifier"] = "com.duriea.CheaterIO"
        #expect(!Host523Identity.matches(older))
        #expect(!Host523Identity.isResearch586(older))
        current["CFBundleShortVersionString"] = "1.0.30"
        #expect(!Host523Identity.matches(current))
        for key in info.keys {
            var wrong = info
            wrong[key] = "other"
            #expect(!Host523Identity.matches(wrong))
        }
    }

    @Test @MainActor func testCaptionDisconnectClearsOnlyItsOwnSession() {
        let route = CaptionRoute()
        var first: [String?] = [], second: [String?] = []
        let old = route.bind { first.append($0) }
        route.emit("23.45 °C")
        let current = route.bind { second.append($0) }
        route.unbind(old)
        route.emit("23.60 °C")
        route.unbind(current); route.close(); route.emit("late")
        #expect(first == ["23.45 °C", nil])
        #expect(second == ["23.60 °C", nil])
    }

    @Test @MainActor func testSupersededTurnCannotDeliverAndFailureReturnsOriginal() async {
        let turn = AnswerTurn()
        var resumed = false
        var continuation: CheckedContinuation<String, Never>?
        var outputs: [String] = []
        turn.start(original: "first", generate: {
            let value = await withCheckedContinuation { continuation = $0 }
            resumed = true; return value
        }, deliver: { outputs.append($0) })
        let deadline = ContinuousClock.now + .seconds(3)
        while continuation == nil && .now < deadline { await Task.yield() }
        #expect(continuation != nil)
        turn.start(original: "原厂回复", generate: { throw AssistantError.timeout }, deliver: {
            outputs.append($0)
        })
        continuation?.resume(returning: "expired reply")
        while (!resumed || outputs.isEmpty) && .now < deadline { await Task.yield() }
        #expect(resumed)
        #expect(outputs == ["原厂回复"])
    }


    @Test @MainActor func captionSourceIsolation() {
        let captions = ModuleCaptions()
        var outputs: [String?] = []
        captions.receive = { outputs.append($0) }
        captions.send("AA", from: .workbench)
        captions.send("BMP280", from: .scada)
        captions.send(nil, from: .workbench)
        captions.send("late", from: .answer)
        captions.send(nil, from: .scada)
        captions.send("QA", from: .answer)
        captions.send(nil, from: .scada)
        captions.reset(); captions.reset()
        #expect(outputs == ["AA", "BMP280", nil, "QA", nil])
    }

    @Test @MainActor func legacySettingsAndConversationIsolation() throws {
        let old = #"{"modelAddress":"https://model.test/v1","model":"model","key":"","mcpEnabled":true,"mcpAddress":"https://kb.test/mcp","token":"","namespaces":[]}"#
        var config = try JSONDecoder().decode(AssistantConfiguration.self, from: Data(old.utf8))
        let clients = AssistantClients()
        let original = try clients.client(for: config)
        #expect(original.thinkingDisabled)
        let same = try clients.client(for: config)
        #expect(same.state === original.state)
        config.namespaces = ["other"]
        let other = try clients.client(for: config)
        #expect(other.state !== original.state)
        clients.reset()
        let restored = try clients.client(for: config)
        #expect(restored.state !== other.state)
        config.modelAddress = ""; config.model = ""
        let kbOnly = try config.client()
        #expect(kbOnly.knowledge != nil)
        #expect(kbOnly.endpoint == nil)
    }

    #if os(iOS)
    @Test @MainActor func interactiveVoiceLifetime() {
        var info = ["CFBundleIdentifier": "com.rayneo.venus.pub", "CFBundleShortVersionString": "1.1.1", "CFBundleVersion": "586"]
        let settings = GlassesInteraction(info: info)
        #expect(settings.supported)
        #expect(!settings.questions && !settings.background && !settings.phoneDisplay)
        let module = AssistantModule(interaction: settings)
        let host = Host523(module: module)
        var endings = 0
        host.voiceDidEnd = { endings += 1 }
        host.startVoice()
        #expect(host.voiceEnabled)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(!host.voiceEnabled && endings == 1)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        settings.background = true
        host.startVoice()
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(host.voiceEnabled && settings.window.allowsBackground())
        module.finalVoice("DSH，检查项目", session: "s")
        #expect(module.voice.task == nil)
        NotificationCenter.default.post(name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        #expect(!host.voiceEnabled && endings == 2)
        host.disconnect()
        #expect(endings == 2)
        info["CFBundleShortVersionString"] = "1.0.30"
        info["CFBundleVersion"] = "523"
        #expect(!GlassesInteraction(info: info).supported)
    }

    @Test @MainActor func testUIKitBindingDisconnectionAndMenu() {
        let binding = Host523(module: AssistantModule())
        let action = binding.menuAction(from: UIViewController())
        #expect(action.title == "Turbo IO")
        #expect(binding.bindCaptions { _ in } != nil)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(binding.bindCaptions { _ in } == nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(binding.bindCaptions { _ in } != nil)
        binding.disconnect()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(binding.bindCaptions { _ in } == nil)
        var deliveries = [String]()
        binding.chat(question: "Q", original: "original") { deliveries.append($0) }
        binding.proactiveHint("hint") { deliveries.append($0) }
        #expect(deliveries == ["original", "hint"])
    }
    #endif
}
