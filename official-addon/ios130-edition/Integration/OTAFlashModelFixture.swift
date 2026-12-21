#if os(macOS) && OTA_MODEL_FIXTURE
import Foundation

// Run the production view model with no device, filesystem or network I/O.
private var stage = 0, cancellations = 0
private var settingVerified: Any? = false
private var pendingTransfer: Any? = false
private var nativePreparing = false, sending = false, allowReadback = false, verifiedBoot = false
private var idleConfirmed = false, bridgeConfirmed = false
private var nativeEpoch: UInt = 1
private let authorizationCalls = DispatchSemaphore(value: 0)
private var armed = false, reconnect = false, ready = false
private var epoch: UInt = 1, probes: UInt = 1
private var device = "A"
private let completion = DispatchSemaphore(value: 0)
private var feedOverride: [String: Any]?

func TIOOTA586Status() -> NSDictionary {
    var result: [String: Any] = ["stage":stage, "capturedDevice":device,
     "probeGeneration":probes, "autoPreflightReady":armed && ready, "preflightNeedsReconnect":reconnect,
     "feedPreparing":nativePreparing, "canReadBack":allowReadback, "freshBoot":verifiedBoot,
     "transferIdleConfirmed":idleConfirmed, "r3CapabilityConfirmed":bridgeConfirmed,
     "guard":["transportHookReady":true],
     "feed":["armed":armed, "sending":sending, "preparation":epoch, "bootstrapEligible":true,
             "running":true, "healthPassed":true] as [String:Any]]
    if let feedOverride { result["feed"] = feedOverride }
    if let pendingTransfer { result["unresolvedTransfer"] = pendingTransfer }
    if let settingVerified { result["automaticUpdateDisabled"] = settingVerified }
    return result as NSDictionary
}
func TIOOTA586RuntimeHostVerified() -> Bool { true }
func TIOOTA586CandidateName() -> String { "fixture" }
func TIOOTA586PreparationEpoch() -> UInt { nativeEpoch }
func TIOOTA586StoreDirectory() -> URL { URL(fileURLWithPath: "/unused") }
func TIOOTA586RefreshFeedReport() {}
func TIOOTA586Import(_ url: URL, _ directory: URL, _ error: inout NSError?) -> Bool {
    url.lastPathComponent == "valid.zip"
}
func TIOOTA586Cancel() -> Bool {
    cancellations += 1; nativeEpoch += 1; epoch += 1; probes += 1; armed = false; stage = 0
    return true
}
func TIOOTA586SendProbe(_ type: UInt, _ device: String) -> Bool { false }
func TIOOTA586Release(_ device: String, _ now: TimeInterval, _ error: inout NSError?) -> Bool { false }
private func delayedFailure() -> Bool {
    precondition(completion.wait(timeout: .now() + 5) == .success)

    return false
}
func TIOOTA586PrepareIfCurrent(_ epoch: UInt, _ error: inout NSError?) -> Bool { delayedFailure() }
func TIOOTA586Authorize(_ word: String, _ device: String, _ epoch: UInt, _ generation: UInt,
                        _ error: inout NSError?) -> Bool {
    authorizationCalls.signal()
    return delayedFailure()
}

@main struct OTAFlashModelFixture {
    @MainActor static func settle(_ model: OTAFlashModel) async throws {
        for _ in 0..<500 {
            if !model.busy { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        fatalError("model operation did not finish")
    }

    @MainActor static func main() async throws {
        let model = OTAFlashModel()
        model.refresh()
        precondition(!model.canPrepare && !model.canAuthorize)
        precondition(model.recoveryStep == .officialApp)
        for fields: [String: Any] in [["armed": 0, "sending": false], ["armed": false, "sending": 0], [:]] {
            feedOverride = fields; model.refresh(); precondition(model.recoveryStep == .hold)
        }
        feedOverride = nil
        // An in-progress offer, an unknown result, and a fresh readback are distinct.
        nativePreparing = true; model.refresh(); precondition(model.recoveryStep == .hold)
        nativePreparing = false; sending = true; model.refresh(); precondition(model.recoveryStep == .hold)
        sending = false; armed = true; model.refresh(); precondition(model.recoveryStep == .withdraw)
        stage = 1; model.refresh(); precondition(model.recoveryStep == .withdraw)
        let initialCancels = cancellations
        for (value, expected) in [(4, OTAFlashModel.RecoveryStep.waiting), (3, .hold), (2, .waiting)] {
            stage = value; model.refresh(); model.cancel()
            precondition(model.recoveryStep == expected && cancellations == initialCancels)
        }
        allowReadback = true; model.refresh(); precondition(model.recoveryStep == .readBack)
        allowReadback = false; idleConfirmed = true; model.refresh()
        precondition(model.recoveryStep == .checkCapability)
        verifiedBoot = true; model.refresh(); precondition(model.recoveryStep == .checkCapability)
        bridgeConfirmed = true; model.refresh(); precondition(model.recoveryStep == .release)
        device = ""; model.refresh(); precondition(model.recoveryStep == .waiting)
        device = "A"; verifiedBoot = false; armed = false; stage = 0
        idleConfirmed = false; bridgeConfirmed = false
        for pending in [nil, true, 0, "false"] as [Any?] {
            pendingTransfer = pending; model.refresh(); precondition(model.recoveryStep == .hold)
        }
        pendingTransfer = false; model.refresh(); precondition(model.recoveryStep == .officialApp)
        precondition(model.autoUpdateText == "未能核实")
        settingVerified = true; model.refresh()
        precondition(model.autoUpdateText == "已关闭")
        let valid = URL(fileURLWithPath: "/unused/valid.zip")
        model.select(.success(valid)); try await settle(model)
        precondition(model.canPrepare)
        model.select(.failure(CocoaError(.userCancelled)))
        precondition(model.canPrepare && model.lastError.isEmpty)
        model.select(.success(URL(fileURLWithPath: "/unused/bad.zip")))
        try await settle(model)
        precondition(!model.canPrepare && model.stagedName.isEmpty && !model.lastError.isEmpty)
        model.select(.success(valid)); try await settle(model)
        let preparation = model.prepareDownload()!
        precondition(model.preparing)
        model.leavePage(active: true)
        completion.signal()
        await preparation.value
        precondition(!model.busy && model.lastError.isEmpty && !model.feedArmed)
        armed = true; model.refresh()
        precondition(model.canPreflight)
        reconnect = true; model.refresh()
        precondition(!model.canPreflight)
        model.preflight(); precondition(model.lastError.isEmpty)
        reconnect = false; ready = true; model.refresh()
        precondition(!model.canPreflight)
        let old = model.confirmationContext!
        device = "B"; model.authorize("fixture", for: old)
        precondition(!model.authorizing && !model.lastError.isEmpty)
        device = "A"; probes += 1; model.refresh()
        precondition(model.confirmationContext != old)
        let second = model.confirmationContext!
        epoch += 1; model.authorize("fixture", for: second)
        precondition(!model.authorizing)
        let submission = model.authorize("fixture", for: model.confirmationContext)!
        precondition(model.authorizing)
        model.leavePage(active: true)
        completion.signal()
        await submission.value
        precondition(!model.busy && model.lastError.isEmpty && !model.feedArmed)
        for value in [0, 1] {
            stage = value; armed = true; model.refresh()
            precondition(model.retainForOfficialPage(model.offeredHandoff!))
            model.leavePage(active: true); precondition(armed && stage == value)
            model.leavePage(active: true); precondition(!armed && stage == 0)
            armed = true; stage = value; model.refresh()
            precondition(model.retainForOfficialPage(model.offeredHandoff!))
            model.leavePage(active: false); model.startPolling(); model.stopPolling()
            if value == 0 {
                precondition(model.feedArmed && model.stage == 0,
                             "inactive page exit retains a stage-0 download handoff")
                model.leavePage(active: true)
                precondition(!model.feedArmed && model.stage == 0)
            } else {
                precondition(!model.feedArmed && model.stage == 0,
                             "inactive page exit revokes an authorization handoff")
            }
        }
        precondition(cancellations == 6)
        armed = true; stage = 0; ready = false; settingVerified = false; model.refresh()
        precondition(model.retainForOfficialPage(model.offeredHandoff!))
        probes += 1
        model.leavePage(active: true)
        precondition(armed, "query generation must not cancel a download-only handoff")
        ready = true; model.refresh()
        precondition(!model.canAuthorize && model.confirmationContext == nil)
        let download = model.offeredHandoff!
        stage = 1; settingVerified = true
        precondition(!model.retainForOfficialPage(download), "download cannot retain authorization")
        let authorization = model.offeredHandoff!
        stage = 0
        precondition(!model.retainForOfficialPage(authorization), "expired authorization must stay on screen")
        epoch += 1; precondition(!model.retainForOfficialPage(download))
        for change in 0..<5 {
            stage = 1; armed = true; device = "A"; settingVerified = true; model.refresh()
            precondition(model.retainForOfficialPage(model.offeredHandoff!))
            switch change {
            case 0: stage = 0
            case 1: device = "B"
            case 2: probes += 1
            case 3: epoch += 1
            default: settingVerified = false
            }
            model.leavePage(active: true)
            precondition(!armed && stage == 0)
        }
        precondition(authorizationCalls.wait(timeout: .now()) == .success)
        stage = 0; device = "A"; armed = true; ready = true; settingVerified = true; model.refresh()
        let goodFeed = model.status["feed"] as! [String: Any]
        for key in ["bootstrapEligible", "running", "healthPassed", "armed"] {
            var malformed = goodFeed
            malformed[key] = NSNumber(value: 1)
            feedOverride = malformed; model.refresh()
            precondition(!model.feedReady && !model.canAuthorize && model.offeredHandoff == nil,
                         "numeric feed flags cannot authorize or hand off")
        }
        feedOverride = nil; model.refresh()
        precondition(model.feedReady && model.canAuthorize)
        // Keep the displayed confirmation. Only authorize() may refresh after the fault.
        let faults: [(Any?, Any?)] = [(nil, true), (true, true), (NSNull(), true),
                                     (0, true), ("false", true), (false, nil), (false, 1)]
        for (pending, setting) in faults {
            pendingTransfer = false; settingVerified = true; model.refresh()
            let context = model.confirmationContext!
            pendingTransfer = pending; settingVerified = setting
            precondition(model.authorize("fixture", for: context) == nil, "stale confirmation started a task")
            precondition(!model.authorizing && !model.canAuthorize && model.confirmationContext == nil,
                         "unknown or conflicting flags exposed authorization")
        }
        pendingTransfer = false; settingVerified = nil; model.refresh()
        let nextDownload = model.offeredHandoff!
        probes += 1; device = "B"
        precondition(model.retainForOfficialPage(nextDownload))
        model.leavePage(active: true)
        precondition(armed && model.confirmationContext == nil)
        precondition(model.retainForOfficialPage(model.offeredHandoff!))
        nativeEpoch += 1; model.leavePage(active: true)
        precondition(!armed)
        armed = true; settingVerified = true; stage = 1; model.refresh()
        let authorized = model.offeredHandoff!
        device = "A"; precondition(!model.retainForOfficialPage(authorized))
        precondition(model.retainForOfficialPage(model.offeredHandoff!))
        let beforeTransfer = cancellations
        stage = 2; model.leavePage(active: true)
        precondition(cancellations == beforeTransfer && model.stage == 2)
        precondition(authorizationCalls.wait(timeout: .now()) == .timedOut)
        print("PASS: import, stale confirmation, async cancellation, handoff, inactive and return")
    }
}
#endif
