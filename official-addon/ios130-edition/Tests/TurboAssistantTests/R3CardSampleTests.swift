import Foundation
import Testing
@testable import TurboAssistant

struct R3CardSampleTests {
    private let now = Date(timeIntervalSince1970: 1800000000)
    private var account: AAAccount {
        let target = AASelection(runtime: "r1", session: "s1")
        return AAAccount(token: "test-credential", bindings: [AABinding(selection: target, computer: "work")],
                         active: "r1", showCard: true, showSummary: true)
    }
    private var completed: AATimeline {
        AATimeline(status: .idle, stateReceivedAt: now,
                   homeTurn: .init(session: "s1", input: "检查温度", summary: "读数正常", status: .completed))
    }
    private var near: SensorMonitor {
        var monitor = SensorMonitor()
        for i in 1...3 {
            let reading = SensorReading(counter: UInt32(i), centiCelsius: 2565, pascals: 101915)
            let sample = SensorSample(reading: reading, rssi: -55, captured: Double(i))
            monitor.receive(.valid(sample), now: Double(i))
        }
        return monitor
    }

    @Test func sameTurnAndReadOnlySeparation() {
        var value = completed
        let preview = R3CardSample(value, account: account, refreshFailed: false, monitor: near, now: now, uptime: 3)
        #expect(preview.input == "问 检查温度" && preview.summary == "答 读数正常")
        #expect(preview.snapshot?.text == "C586/1|1800000000000|completed|1800000000000|2565|101915")
        #expect(preview.reading?.pressure == "101.92 kPa")
        value.homeTurn?.status = .running
        value.homeTurn?.input = "下一条"
        let active = R3CardSample(value, account: account, refreshFailed: false, monitor: nil, now: now, uptime: 3)
        #expect(active.status == .running && active.input == "问 下一条" && active.summary.isEmpty)
        #expect(active.reading == nil)
    }

    @Test func independentExpiryAndResume() {
        let expired = R3CardSample(completed, account: account, refreshFailed: false, monitor: near,
                                   now: now.addingTimeInterval(90), uptime: 3)
        #expect(expired.reading != nil && expired.status == nil && expired.input.isEmpty && expired.summary.isEmpty)
        let stale = R3CardSample(completed, account: account, refreshFailed: false, monitor: near, now: now, uptime: 13)
        #expect(stale.reading == nil && stale.status == .completed)
        let fence = now.addingTimeInterval(1)
        let before = R3CardSample(completed, account: account, refreshFailed: false, monitor: nil,
                                  now: fence, uptime: 4, refreshedSince: fence)
        #expect(before.snapshot == nil && before.input.isEmpty && before.summary.isEmpty)
        var value = completed
        value.stateReceivedAt = fence
        let fresh = R3CardSample(value, account: account, refreshFailed: false, monitor: nil,
                                 now: fence, uptime: 4, refreshedSince: fence)
        #expect(fresh.status == .completed && fresh.summary == "答 读数正常")
    }

    @Test func readOnlySnapshotRequiresNewRefreshAfterResume() {
        let resume = now.addingTimeInterval(1)
        func capture(_ refreshed: Date?, _ sensor: SensorMonitor? = nil) -> DualCardSnapshot? {
            DualCardSnapshot(status: .completed, lastRefresh: refreshed, refreshFailed: false,
                             activeMonitor: sensor, now: resume, uptime: 3, refreshedSince: resume)
        }
        #expect(capture(now) == nil)
        #expect(capture(nil) == nil)
        #expect(capture(now, near)?.text == "C586/1|0|none|1800000001000|2565|101915")
        #expect(capture(resume, near)?.text == "C586/1|1800000001000|completed|1800000001000|2565|101915")
        #expect(capture(resume.addingTimeInterval(1)) == nil)
    }

    @Test func privacyAndSessionMismatch() {
        var preferences = account
        func read(_ value: AATimeline, failed: Bool = false) -> R3CardSample {
            R3CardSample(value, account: preferences, refreshFailed: failed, monitor: near, now: now, uptime: 3)
        }
        preferences.showSummary = false
        #expect(read(completed).summary.isEmpty && !read(completed).input.isEmpty)
        preferences.showCard = false
        #expect(read(completed).input.isEmpty && read(completed).summary.isEmpty)
        preferences = account
        var hidden = completed
        hidden.homeTurn?.input = account.token
        #expect(read(hidden).input.isEmpty && read(hidden).summary.isEmpty)
        #expect(read(completed, failed: true).status == nil)
        preferences.bindings[0].selection.session = "s2"
        let other = read(completed)
        #expect(other.status == nil && other.input.isEmpty && other.summary.isEmpty && other.reading != nil)
    }
}
