import Foundation

struct Host523Identity {
    static func matches(_ info: [String: Any]) -> Bool {
        guard info["CFBundleIdentifier"] as? String == "com.rayneo.venus.pub",
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return false }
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

    @objc public static func connect() -> Host523? {
        guard Host523Identity.matches(Bundle.main.infoDictionary ?? [:]) else { return nil }
        return Host523(module: AssistantModule())
    }

    init(module: AssistantModule) {
        self.module = module
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(suspend),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc public func menuAction(from presenter: UIViewController) -> UIAction {
        UIAction(title: "Turbo IO", image: UIImage(systemName: "eyeglasses")) { [weak self, weak presenter] _ in
            guard let self, self.active, let presenter, presenter.viewIfLoaded?.window != nil,
                  presenter.presentedViewController == nil else { return }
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

    @objc public func finalVoice(_ text: String, session: String) {
        if active { module.finalVoice(text, session: session) }
    }

    @objc public func endVoice() { module.voice.stop() }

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
        foreground = true
        module.resume()
    }

    @objc private func suspend() {
        foreground = false
        endChat(); endHints()
        module.suspend(); module.setCaptionHandler(nil); captions.close()
    }

    @objc public func disconnect() {
        connected = false
        suspend()
        module.setCaptionHandler(nil)
        NotificationCenter.default.removeObserver(self)
    }
}
#endif
