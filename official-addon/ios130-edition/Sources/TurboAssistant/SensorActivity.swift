import Foundation

/// A foreground-created, revocable lease. Only the timestamp is exposed to the extension.
@MainActor protocol SensorActivity: AnyObject {
    var usable: Bool { get }
    func publish(at date: Date)
    func end()
}

struct SensorActivityStats: Equatable {
    enum Outcome: String {
        case running = "计时中"
        case interrupted = "提前停止或活动中断"
        case repeated = "多次切入后台"
        case timing = "未满足 20 / 80 / 20 秒"
        case noReference = "缺少前台近距样本"
        case noRecovery = "返回后未恢复近距"
        case stale = "近距静默或数据年龄达到 10 秒"
        case lostProximity = "后台近距曾中断"
        case passed = "近距时效通过"
    }

    static let duration: TimeInterval = 120
    let started: TimeInterval
    private(set) var authenticated = 0
    private(set) var nearby = 0
    private(set) var longestGap: TimeInterval = 0
    private(set) var maxAge: TimeInterval = 0
    // Outside the gate and expired while waiting are mutually exclusive. Only count background time.
    private(set) var unavailableNear: TimeInterval = 0
    private(set) var unavailableAge: TimeInterval = 0
    private var availableUntil: TimeInterval?
    var availableDuration: TimeInterval { max(0, backgroundDuration - unavailableNear - unavailableAge) }
    private(set) var elapsed: TimeInterval = 0
    private(set) var backgroundDuration: TimeInterval = 0
    private(set) var recovery: TimeInterval?
    private(set) var outcome = Outcome.running
    private var initialDuration: TimeInterval?
    private var entered: TimeInterval?
    private var returned: TimeInterval?
    private var lastDelivery: TimeInterval?
    private var lastCapture: TimeInterval?
    private var reference = false
    private var repeated = false

    init(started: TimeInterval = 0) { self.started = started }

    var beforeDuration: TimeInterval { initialDuration ?? elapsed }
    var afterDuration: TimeInterval { max(0, elapsed - beforeDuration - backgroundDuration) }

    mutating func transition(background: Bool, at time: TimeInterval, nearAtEntry: Bool = true) {
        guard outcome == .running, time >= started + elapsed else { return }
        advance(to: time)
        if background {
            guard entered == nil else { return }
            if initialDuration != nil { repeated = true }
            initialDuration = initialDuration ?? elapsed
            entered = time
            if !nearAtEntry { availableUntil = nil }
            lastDelivery = time
            returned = nil
            recovery = nil
        } else if entered != nil {
            entered = nil
            lastDelivery = nil
            returned = time
        }
    }

    mutating func advance(to time: TimeInterval) {
        guard outcome == .running, time.isFinite else { return }
        let next = min(Self.duration, time - started)
        guard next >= elapsed else { return }
        if let lastDelivery {
            let interval = next - elapsed
            backgroundDuration += interval
            let end = min(time, started + Self.duration)
            if let availableUntil {
                unavailableAge += min(interval, max(0, end - availableUntil))
            } else {
                unavailableNear += interval
            }
            longestGap = max(longestGap, end - lastDelivery)
            if let lastCapture { maxAge = max(maxAge, end - lastCapture) }
        }
        elapsed = next
    }

    // Age runs from BLE capture, not from completion of decryption or main-queue delivery.
    mutating func received(near: Bool, at time: TimeInterval, captured: TimeInterval? = nil) {
        let stamp = captured ?? time
        guard outcome == .running, stamp >= started, stamp <= time, stamp >= (lastCapture ?? started),
              time >= started + elapsed, time < started + Self.duration, time - stamp < Proximity.staleAfter else { return }
        advance(to: time)
        if let entered {
            // A queued pre-entry packet cannot refresh the reference. A weak packet can
            // still close the live proximity gate when it reaches the main queue.
            guard stamp >= entered else {
                if !near { availableUntil = nil }
                return
            }
            authenticated += 1
            availableUntil = near ? stamp + Proximity.staleAfter : nil
            if near {
                nearby += 1
                lastDelivery = time
                lastCapture = stamp
            }
        } else if initialDuration == nil && !near {
            availableUntil = nil
        } else if near {
            if initialDuration == nil {
                reference = true
                lastCapture = stamp
                availableUntil = stamp + Proximity.staleAfter
            } else if let returned, stamp >= returned, recovery == nil {
                recovery = time - returned
                if let lastCapture { maxAge = max(maxAge, time - lastCapture) }
            }
        }
    }

    mutating func finish(at time: TimeInterval, completed: Bool) {
        guard outcome == .running else { return }
        advance(to: time)
        guard completed, elapsed == Self.duration else { outcome = .interrupted; return }
        guard !repeated else { outcome = .repeated; return }
        guard abs(beforeDuration - 20) <= 5, abs(backgroundDuration - 80) <= 5,
              abs(afterDuration - 20) <= 5 else { outcome = .timing; return }
        guard reference else { outcome = .noReference; return }
        guard recovery != nil else { outcome = .noRecovery; return }
        if nearby == 0 || max(longestGap, maxAge) >= Proximity.staleAfter || unavailableAge > 0 {
            outcome = .stale
        } else {
            outcome = unavailableNear > 0 ? .lostProximity : .passed
        }
    }
}

#if os(iOS) && R3_SENSOR_ACTIVITY
import ActivityKit
import UIKit

@available(iOS 26.0, *)
@MainActor final class LiveSensorActivity: SensorActivity {
    static var installed: Bool {
        let bundle = Bundle.main
        guard Host523Identity.isResearch586(bundle.infoDictionary ?? [:]),
              bundle.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true,
              let modes = bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String],
              modes.contains("bluetooth-central"), let plugins = bundle.builtInPlugInsURL,
              let widget = Bundle(url: plugins.appendingPathComponent("ScanWidget.appex")) else { return false }
        return widget.bundleIdentifier == "com.duriea.CheaterIO.SCADAActivity"
    }

    private let activity: Activity<ScanAttributes>
    private var observer: Task<Void, Never>?
    private var update: Task<Void, Never>?
    private var lastUpdate: TimeInterval?
    private var ended = false

    var usable: Bool {
        !ended && UIApplication.shared.isProtectedDataAvailable && ActivityAuthorizationInfo().areActivitiesEnabled &&
        (activity.activityState == .active || activity.activityState == .stale)
    }

    init(onEnd: @escaping @MainActor () -> Void) throws {
        guard Self.installed, UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, ActivityAuthorizationInfo().areActivitiesEnabled,
              Activity<ScanAttributes>.activities.isEmpty else { throw AssistantError.invalidConfiguration }
        activity = try Activity.request(attributes: ScanAttributes(),
            content: ActivityContent(state: ScanState(), staleDate: nil), pushType: nil)
        observer = Task { [weak self, activity] in
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled, let self, !self.ended else { return }
                if state == .dismissed || state == .ended { onEnd(); return }
            }
        }
    }

    func publish(at date: Date) {
        let now = sensorNow()
        guard usable, update == nil, now - (lastUpdate ?? -3) >= 3 else { return }
        lastUpdate = now
        update = Task { [weak self, activity] in
            guard !Task.isCancelled, self?.usable == true else { return }
            await activity.update(ActivityContent(state: ScanState(observedAt: date),
                                                  staleDate: date.addingTimeInterval(ScanState.lifetime)))
            self?.update = nil
        }
    }

    func end() {
        guard !ended else { return }
        ended = true
        observer?.cancel()
        update?.cancel()
        Task { [activity] in await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
