import Foundation
import Testing
@testable import TurboAssistant
#if os(iOS)
import UIKit
#endif

@Suite struct Host523Tests {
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

    @Test func testOnlyKnownVersionBuildPairsAreAdmitted() {
        let info = ["CFBundleIdentifier": "com.rayneo.venus.pub", "CFBundleShortVersionString": "1.0.30", "CFBundleVersion": "523"]
        #expect(Host523Identity.matches(info))
        var current = info
        current["CFBundleShortVersionString"] = "1.1.1"
        #expect(!Host523Identity.matches(current))
        current["CFBundleVersion"] = "586"
        #expect(Host523Identity.matches(current))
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
