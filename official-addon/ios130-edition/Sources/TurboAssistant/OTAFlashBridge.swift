#if (os(iOS) && CHEATER_OTA586) || (os(macOS) && OTA_MODEL_FIXTURE)
import Foundation
import CoreFoundation
import Combine

// Swift front end for the 586 experimental OTA gate (ExperimentalOTAFlash586).
// The official host drives all business-9 transfer frames; this model only
// stages the verified candidate, runs version/battery/idle probes, authorizes
// the byte-exact gate once, and releases after a verified fresh boot.
@MainActor final class OTAFlashModel: ObservableObject {
    @Published private(set) var status: [String: Any] = [:]
    @Published private(set) var lastError = ""
    @Published private(set) var stagedName = ""
    @Published private(set) var preparing = false
    @Published private(set) var canceling = false
    @Published private(set) var importing = false
    @Published private(set) var authorizing = false
    private var operation = UUID()
    private var timer: Timer?


    nonisolated static func snapshot() -> [String: Any] {
        (TIOOTA586Status() as NSDictionary?) as? [String: Any] ?? [:]
    }

    var stage: Int { status["stage"] as? Int ?? 0 }
    var capturedDevice: String { status["capturedDevice"] as? String ?? "" }
    var observedVersion: String { status["observedVersion"] as? String ?? "" }
    var preflightReady: Bool { verifiedFlag("autoPreflightReady") == true }
    var hostMatches: Bool { TIOOTA586RuntimeHostVerified() }
    var feedHealthy: Bool {
        guard let feed = status["feed"] as? [String: Any] else { return false }
        return verifiedFlag("bootstrapEligible", in: feed) == true
            && verifiedFlag("running", in: feed) == true
            && verifiedFlag("healthPassed", in: feed) == true
    }
    private var offerActive: Bool? {
        guard let feed = status["feed"] as? [String: Any] else { return nil }
        return verifiedFlag("armed", in: feed)
    }
    var feedArmed: Bool { offerActive == true }
    var remaining: Int {
        let feed = status["feed"] as? [String: Any]
        return (feed?["remainingSeconds"] as? NSNumber)?.intValue ?? 0
    }
    var feedReady: Bool { feedHealthy && feedArmed }
    // Foundation may bridge numeric 0/1 to Bool. Only native Boolean flags are evidence.
    private func verifiedFlag(_ key: String, in fields: [String: Any]? = nil) -> Bool? {
        guard let value = (fields ?? status)[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
    var autoUpdateDisabled: Bool { verifiedFlag("automaticUpdateDisabled") == true }
    private var autoUpdateEvidence: [String: Any] { status["automaticUpdateEvidence"] as? [String: Any] ?? [:] }
    var autoUpdateText: String {
        if autoUpdateDisabled {
            if autoUpdateEvidence.isEmpty { return "已关闭" }
            return autoUpdateEvidence["source"] as? String == "preferences" ? "已关闭（本地设置）"
                : "已关闭（官方页面记录 \(max(0, (autoUpdateEvidence["logAgeSeconds"] as? NSNumber)?.intValue ?? 0)) 秒前）"
        }
        guard autoUpdateEvidence["logFound"] as? Bool == true else { return "未能核实" }
        return autoUpdateEvidence["logValue"] as? String == "true" ? "官方页面显示为开启" : "官方页面记录已过期"
    }
    var canImport: Bool { !busy && !unresolved && stage == 0 && offerActive == false }
    var transportReady: Bool {
        guard let guardStatus = status["guard"] as? [String: Any] else { return false }
        return verifiedFlag("transportHookReady", in: guardStatus) == true
    }
    var failure: String { status["failure"] as? String ?? "" }
    var freshBoot: Bool { verifiedFlag("freshBoot") == true }
    var slices: Int { status["validatedSlices"] as? Int ?? 0 }
    var bytes: Int { status["validatedSliceBytes"] as? Int ?? 0 }
    var totalBytes: Int { status["payloadBytes"] as? Int ?? 0 }
    var canReadBack: Bool { verifiedFlag("canReadBack") == true }
    struct Confirmation: Equatable, Sendable {
        let device: String
        let preparation: UInt
        let probes: UInt
    }
    var candidateName: String { TIOOTA586CandidateName() }
    var confirmationContext: Confirmation? {
        guard canAuthorize, let feed = status["feed"] as? [String: Any],
              let preparation = feed["preparation"] as? UInt, let probes = status["probeGeneration"] as? UInt else { return nil }
        return Confirmation(device: capturedDevice, preparation: preparation, probes: probes)
    }
    var busy: Bool { importing || preparing || authorizing || canceling }
    var unresolved: Bool { verifiedFlag("unresolvedTransfer") != false }
    var canPrepare: Bool { canImport && !stagedName.isEmpty }
    var canAuthorize: Bool {
        stage == 0 && !busy && !unresolved && hostMatches && transportReady && feedReady
            && autoUpdateDisabled && preflightReady && !capturedDevice.isEmpty
    }
    enum RecoveryStep {
        case officialApp, withdraw, waiting, readBack, checkCapability, release, hold
    }

    // Cancelling the local offer does not change the experimental host’s update route.
    var recoveryStep: RecoveryStep {
        guard let number = status["stage"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let phase = number as? Int else { return .hold }
        switch phase {
        case 0:
            if importing || canceling { return .waiting }
            if preparing || authorizing || feedArmed { return .withdraw }
            guard !unresolved, hostMatches, transportReady,
                  let feed = status["feed"] as? [String: Any],
                  verifiedFlag("armed", in: feed) == false, verifiedFlag("sending", in: feed) == false,
                  verifiedFlag("feedPreparing") == false else { return .hold }
            return .officialApp
        case 1: return .withdraw
        case 2:
            guard !capturedDevice.isEmpty else { return .waiting }
            if verifiedFlag("transferIdleConfirmed") == true {
                return freshBoot && verifiedFlag("r3CapabilityConfirmed") == true ? .release : .checkCapability
            }
            return verifiedFlag("canReadBack") == true ? .readBack : .waiting
        case 4: return .waiting
        default: return .hold
        }
    }

    var stageDescription: String {
        switch stage {
        case 0: return "未授权"
        case 1: return "已授权，等待实验版固件页开始"
        case 2: return "传输已开始（官方宿主驱动）"
        case 3: return "结果待核对，已停止发送"
        case 4: return "等待宿主确认启动"
        default: return "未知"
        }
    }

    func startPolling() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        status = Self.snapshot()
    }

    func select(_ result: Result<URL, Error>) {
        refresh()
        guard canImport else { return }
        let url: URL
        do { url = try result.get() } catch {
            if (error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == NSUserCancelledError { return }
            stagedName = ""
            lastError = "无法读取所选文件，请重新选择。"
            return
        }
        stagedName = ""
        lastError = ""
        importing = true
        let id = UUID()
        operation = id
        let scoped = url.startAccessingSecurityScopedResource()
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                var error: NSError?
                let ok = TIOOTA586Import(url, TIOOTA586StoreDirectory(), &error)
                TIOOTA586RefreshFeedReport()
                return ok ? nil : (error?.localizedDescription ?? "导入失败，请重新选择。")
            }.value
            guard operation == id else { return }
            importing = false
            lastError = failure ?? ""
            stagedName = failure == nil ? candidateName : ""
            refresh()
        }
    }

    @discardableResult
    func prepareDownload() -> Task<Void, Never>? {
        guard canPrepare else { return nil }
        let id = UUID()
        operation = id
        let epoch = TIOOTA586PreparationEpoch()
        preparing = true
        lastError = ""
        return Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (Bool, String) in
                var error: NSError?
                let ok = TIOOTA586PrepareIfCurrent(epoch, &error)
                return (ok, error?.localizedDescription ?? "只下载准备失败")
            }.value
            guard operation == id else { return }
            preparing = false
            lastError = result.0 ? "" : result.1
            refresh()
        }
    }

    var retrySeconds: Int { status["retrySeconds"] as? Int ?? 0 }
    var preflightNeedsReconnect: Bool { verifiedFlag("preflightNeedsReconnect") != false }
    var canPreflight: Bool {
        !busy && !unresolved && stage == 0 && feedReady && !capturedDevice.isEmpty
            && !preflightReady && retrySeconds == 0 && !preflightNeedsReconnect
    }
    enum Handoff: Equatable {
        case download(UInt)
        case authorized(Confirmation)
    }
    // Compare the button that was rendered with a fresh snapshot on tap and on exit.
    var offeredHandoff: Handoff? {
        guard !busy, !unresolved, feedReady, let feed = status["feed"] as? [String: Any],
              let preparation = feed["preparation"] as? UInt, preparation > 0 else { return nil }
        if stage == 0 { return .download(preparation) }
        guard stage == 1, autoUpdateDisabled, hostMatches, transportReady, !capturedDevice.isEmpty,
              let probes = status["probeGeneration"] as? UInt else { return nil }
        return .authorized(Confirmation(device: capturedDevice, preparation: preparation, probes: probes))
    }
    private var handoff: (offer: Handoff, epoch: UInt)?

    func retainForOfficialPage(_ offered: Handoff) -> Bool {
        handoff = nil
        refresh()
        guard offeredHandoff == offered else {
            lastError = "准备或授权状态已变化，未返回。请重新核对当前状态。"
            return false
        }
        lastError = ""
        handoff = (offered, TIOOTA586PreparationEpoch())
        return true
    }

    func leavePage(active: Bool) {
        defer { handoff = nil; stopPolling() }
        refresh()
        if active, let handoff, handoff.offer == offeredHandoff,
           handoff.epoch == TIOOTA586PreparationEpoch() { return }
        // A stage-0, download-only feed is deliberately retained while the
        // user leaves this page to reconnect the paired glasses in Settings.
        // Preparing, authorization, transfer, and every later stage still
        // revoke immediately. The native lifecycle observer applies the same
        // narrow rule when the app resigns active.
        let keepPreparedDownload = !active && stage == 0 && !preparing &&
            !authorizing && feedArmed
        if keepPreparedDownload { return }
        if preparing || authorizing || feedArmed || stage == 1 { cancel() }
    }

    func preflight() {
        refresh()
        guard canPreflight else { return }
        let device = capturedDevice
        guard !device.isEmpty else { lastError = "尚未捕获眼镜设备号；请先打开实验版固件页查询一次版本。"; return }
        let sent = [UInt(1), 2, 11].allSatisfy { TIOOTA586SendProbe($0, device) }
        lastError = sent ? "" : "预检探针未全部发出，请重新查询。"
        refresh()
    }

    func readBack() {
        guard stage == 2, canReadBack, !capturedDevice.isEmpty else { return }
        let sent = TIOOTA586SendProbe(1, capturedDevice) && TIOOTA586SendProbe(11, capturedDevice)
        lastError = sent ? "" : "回读请求未发出，请确认眼镜连接。"
        refresh()
    }

    @discardableResult
    func authorize(_ word: String, for context: Confirmation?) -> Task<Void, Never>? {
        refresh()
        guard let context, word == candidateName, confirmationContext == context else {
            lastError = "未授权，请重新核对候选和设备。"
            return nil
        }
        let id = UUID()
        operation = id
        authorizing = true
        return Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                var error: NSError?
                let ok = TIOOTA586Authorize(word, context.device, context.preparation, context.probes, &error)
                return ok ? nil : (error?.localizedDescription ?? "授权失败")
            }.value
            guard operation == id else { return }
            authorizing = false
            lastError = failure ?? ""
            refresh()
        }
    }

    func cancel() {
        guard !canceling, !importing, stage < 2 else { return }
        operation = UUID()
        preparing = false
        authorizing = false
        canceling = true
        let ok = TIOOTA586Cancel()
        canceling = false
        lastError = ok ? "" : "传输已开始，不能撤销当前会话。"
        refresh()
    }

    func release() {
        var err: NSError?
        let device = capturedDevice
        let ok = !device.isEmpty && TIOOTA586Release(device, ProcessInfo.processInfo.systemUptime, &err)
        lastError = ok ? "" : (err?.localizedDescription ?? "未满足释放条件")
        refresh()
    }
}
#endif
