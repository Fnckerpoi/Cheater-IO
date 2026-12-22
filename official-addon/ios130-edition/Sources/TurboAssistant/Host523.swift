import Foundation

struct Host523Identity {
    static let projectID = "com.duriea.CheaterIO"

    static func isResearch586(_ info: [String: Any]) -> Bool {
        guard info["CFBundleIdentifier"] as? String == projectID else { return false }
        return info["CFBundleShortVersionString"] as? String == "1.1.1" && info["CFBundleVersion"] as? String == "586"
    }

    static func isProject609(_ info: [String: Any]) -> Bool {
        info["CFBundleIdentifier"] as? String == projectID &&
            info["CFBundleShortVersionString"] as? String == "1.1.5" &&
            info["CFBundleVersion"] as? String == "609"
    }

    static func supportsInteraction(_ info: [String: Any]) -> Bool {
        isProject609(info) || (matches(info) && info["CFBundleVersion"] as? String == "586")
    }

    static func matches(_ info: [String: Any]) -> Bool {
        if isResearch586(info) || isProject609(info) { return true }
        guard let bundle = info["CFBundleIdentifier"] as? String,
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return false }
        guard bundle == "com.rayneo.venus.pub" else { return false }
        return (version == "1.1.1" && build == "586") || (version == "1.0.30" && build == "523")
    }
}

@MainActor final class AnswerTurn {
    private var task: Task<Void, Never>?

    func start(original: String, generate: @escaping () async throws -> String,
               deliver: @escaping (String) -> Void) {
        cancel()
        task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let answer: String
            do { answer = try await generate() } catch { answer = original }
            guard !Task.isCancelled else { return }
            task = nil
            deliver(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? original : answer)
        }
    }

    func cancel() { task?.cancel(); task = nil }
}

@MainActor final class CaptionRoute {
    private var owner: UUID?
    private var sink: ((String?) -> Void)?
    private var visible = false
    func owns(_ id: UUID) -> Bool { owner == id }

    func bind(_ receive: @escaping (String?) -> Void) -> UUID {
        let previous = visible ? sink : nil
        let id = UUID()
        owner = id; sink = receive; visible = false
        previous?(nil)
        return id
    }

    func emit(_ text: String?) {
        guard let sink, text != nil || visible else { return }
        visible = text != nil
        sink(text)
    }

    func unbind(_ id: UUID) {
        guard id == owner else { return }
        let previous = visible ? sink : nil
        owner = nil; sink = nil; visible = false
        previous?(nil)
    }

    func close() { if let owner { unbind(owner) } }
}

#if os(iOS)
import UIKit

/// Retain this binding in the application's foreground scene. All operations run on main.
@MainActor @objc(TIOHost523) public final class Host523: NSObject {
    private let module: AssistantModule
    private let answers = AnswerTurn()
    private let captions = CaptionRoute()
    private var connected = true
    private var foreground = true
    private var active: Bool { connected && foreground }

    #if R3_DASHBOARD_PROVIDER
    private var dashboardBindings = [Bool: (id: UUID, channel: BoundDashboardChannel, adapter: DashboardWireTransport)]()

    /// A returned token permits cancellation. It is not an acknowledgement of display.
    @objc(startDashboardWithProvider:backgroundSensorOnly:reserveMS:)
    public func startDashboard(provider: any DashboardProvider, backgroundSensorOnly: Bool,
                               reserveMS: Int64) -> UUID? {
        guard canObserve, dashboardBindings[backgroundSensorOnly] == nil,
              (0..<Int64(DashboardSession.streamWindowMS)).contains(reserveMS),
              let channel = BoundDashboardChannel(provider, backgroundSensorOnly: backgroundSensorOnly)
        else { return nil }
        let id = UUID()
        let adapter = DashboardWireTransport(channel)
        dashboardBindings[backgroundSensorOnly] = (id, channel, adapter)
        do {
            if backgroundSensorOnly {
                #if R3_SENSOR_ACTIVITY
                try module.armSensorDashboard(on: adapter, reserveMS: reserveMS) { [weak channel] in
                    channel?.connection != nil
                }
                #else
                throw AssistantError.invalidConfiguration
                #endif
            } else {
                try module.startDashboard(on: adapter, reserveMS: reserveMS)
                guard [.querying, .awaitingLayout, .ready].contains(module.dashboard.state) else {
                    throw DashboardBridge.Invalid.frame
                }
            }
            guard dashboardBindings[backgroundSensorOnly]?.id == id, channel.connection != nil else {
                throw DashboardBridge.Invalid.frame
            }
            return id
        } catch {
            cancelDashboard(id)
            return nil
        }
    }

    /// Transport confirmations only. No payload or identifiers, and no assertion of rendering.
    @objc(dashboardReceipts:) public func dashboardReceipts(_ id: UUID) -> [String: Int]? {
        guard connected, UIApplication.shared.isProtectedDataAvailable,
              let binding = dashboardBindings.first(where: { $0.value.id == id }),
              binding.value.channel.connection != nil else { return nil }
        let adapter = binding.value.adapter
        if binding.key {
            #if R3_SENSOR_ACTIVITY
            return module.sensorReceipts(on: adapter)?.summary
            #else
            return nil
            #endif
        }
        return module.dashboard.receipts(on: adapter)?.summary
    }

    @objc(cancelDashboard:) public func cancelDashboard(_ id: UUID) {
        guard let entry = dashboardBindings.first(where: { $0.value.id == id }) else { return }
        releaseDashboard(background: entry.key)
    }

    private func releaseDashboard(background: Bool) {
        guard let binding = dashboardBindings.removeValue(forKey: background) else { return }
        binding.channel.invalidate()
        if background {
            #if R3_SENSOR_ACTIVITY
            module.revokeSensorDashboard()
            #endif
        } else { module.dashboard.stop() }
    }
    #endif

    private let observation = DashboardObservation()
    private var canObserve: Bool {
        active && Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) &&
            UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }

    /// Main queue only. The provider must verify pairing and assign a new link UUID on reconnect.
    @objc(beginDashboardRead:connection:)
    public func beginDashboardRead(_ request: Data, connection: NSUUID) -> NSUUID? {
        observation.begin(request: request, connection: connection as UUID, allowed: canObserve) as NSUUID?
    }

    @objc(finishDashboardRead:connection:reply:)
    public func finishDashboardRead(_ id: NSUUID, connection: NSUUID, reply: Data) -> [String: String]? {
        observation.finish(id as UUID, connection: connection as UUID, reply: reply, allowed: canObserve)
    }

    @objc public func cancelDashboardRead(_ id: NSUUID) { observation.cancel(id as UUID) }

#if CHEATER_OTA586
    @objc public static func prepareDashboardProbe() {
        if Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) { _ = DashboardLink586.sharedProbe }
    }
#endif

    @objc public static func connect() -> Host523? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard Host523Identity.matches(info) else { return nil }
        #if R3_DEVICE_CHECK
        RevocationCheck.startIfRequested()
        #endif
        let host = Host523(module: AssistantModule())
        if Host523Identity.isProject609(info) { NSLog("[TIOHost609] connected") }
        if UIApplication.shared.applicationState != .active { host.suspend() }
        return host
    }

    init(module: AssistantModule) {
        self.module = module
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(suspend),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(protectedDataUnavailable),
            name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
    }

    @objc public func menuAction(from presenter: UIViewController) -> UIAction {
        UIAction(title: "Turbo IO", image: UIImage(systemName: "eyeglasses")) { [weak self, weak presenter] _ in
            guard let self, self.active, let presenter, presenter.viewIfLoaded?.window != nil,
                  presenter.presentedViewController == nil else { return }
#if CHEATER_OTA586
            self.module.otaScene = presenter.viewIfLoaded?.window?.windowScene
#endif
            presenter.present(self.module.menuController(), animated: true)
        }
    }

    @objc public func chat(question: String, original: String, completion: @escaping (String) -> Void) {
        guard active else { completion(original); return }
        answers.start(original: original, generate: { [module] in
            try await module.configuredChat(question)
        }, deliver: completion)
    }

    @objc public func proactiveHint(_ original: String, completion: @escaping (String) -> Void) {
        guard active else { completion(original); return }
        module.proactiveHint(original, completion: completion)
    }

    @objc public func endChat() { answers.cancel() }
    @objc public func endHints() { module.cancelHint() }

    @objc public var voiceDidEnd: (() -> Void)? {
        get { module.voiceDidEnd }
        set { module.voiceDidEnd = newValue }
    }
    @objc public var voiceEnabled: Bool { connected && module.interaction.window.active }
    @objc public var voiceConsent: String {
        let options = module.interaction
        var message = "「DSH」可向绑定电脑派发任务。「问模型」和「查知识库」会将问题、检索词或证据发送给所配服务。官方也可能回答。"
        if options.questions { message += "前台普通问句也会发给自定义模型，可能误判。" }
        if options.background {
            message += "本次共 10 分钟。切到后台后仅处理明确的模型与查库口令，锁屏停止。"
        } else { message += "离开前台后关闭。" }
        return message
    }

    @objc public func startVoice() { if active { module.startVoice() } }

    @objc public func finalVoice(_ text: String, session: String) {
        guard voiceEnabled, UIApplication.shared.isProtectedDataAvailable else { return }
        switch UIApplication.shared.applicationState {
        case .active where foreground: break
        case .background where !foreground && module.interaction.window.allowsBackground(): break
        default: return
        }
        module.finalVoice(text, session: session)
    }

    @objc public func endVoice() { module.endVoice() }

    @objc public func bindCaptions(_ receive: @escaping (String?) -> Void) -> NSUUID? {
        guard active else { return nil }
        module.setCaptionHandler(nil)
        let token = captions.bind(receive)
        module.setCaptionHandler { [weak self] text in self?.captions.emit(text) }
        return token as NSUUID
    }

    @objc public func unbindCaptions(_ token: NSUUID) {
        guard captions.owns(token as UUID) else { return }
        module.setCaptionHandler(nil)
        captions.unbind(token as UUID)
    }

    @objc public var pendingSensorClearID: NSUUID? { module.pendingClearID as NSUUID? }

    @objc public func confirmSensorClear(_ requestID: NSUUID) -> Bool {
        connected && module.confirmClear(requestID as UUID)
    }

    @objc private func resume() {
        guard connected else { return }
        #if R3_DASHBOARD_PROVIDER
        if !foreground { releaseDashboard(background: true) }
        #endif
        foreground = true
        module.resume()
    }

    @objc private func suspend() {
        observation.invalidate()
        foreground = false
        #if R3_DASHBOARD_PROVIDER
        releaseDashboard(background: false)
        #endif
        endChat(); endHints()
        module.suspend(); module.setCaptionHandler(nil); captions.close()
    }

    @objc private func didEnterBackground() { module.didEnterBackground() }
    @objc private func willEnterForeground() {
        #if R3_DASHBOARD_PROVIDER
        releaseDashboard(background: true)
        #endif
        module.willEnterForeground()
    }

    @objc private func protectedDataUnavailable() {
        observation.invalidate()
        #if R3_DASHBOARD_PROVIDER
        releaseDashboard(background: false)
        releaseDashboard(background: true)
        #endif
        endVoice()
        module.protectedDataUnavailable()
    }

    @objc public func disconnect() {
        connected = false
        #if R3_DASHBOARD_PROVIDER
        releaseDashboard(background: false)
        releaseDashboard(background: true)
        #endif
        module.protectedDataUnavailable()
        endVoice()
        suspend()
        module.setCaptionHandler(nil)
        NotificationCenter.default.removeObserver(self)
    }
}
#endif
