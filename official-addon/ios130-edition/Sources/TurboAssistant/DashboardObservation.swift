import Foundation
import Darwin

/// A native host may lend one already-authorized launcher exchange. This type has no
/// transport, ownership, sensor or workbench input. No raw frame is retained.
@MainActor final class DashboardObservation {
    private let clock: () -> UInt64
    private var session = DashboardSession()
    private var pending: (id: UUID, read: DashboardSession.ReadRequest, start: UInt64)?

    init(clock: @escaping () -> UInt64 = { clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000 }) {
        self.clock = clock
    }

    func invalidate() {
        pending = nil
        session.stop()
    }

    func cancel(_ id: UUID) {
        if pending?.id == id { invalidate() }
    }

    private func expired(_ start: UInt64, _ now: UInt64) -> Bool {
        now < start || now - start >= DashboardSession.streamWindowMS
    }

    func begin(request: Data, connection: UUID, allowed: Bool) -> UUID? {
        guard allowed else { invalidate(); return nil }
        let now = clock()
        if let pending {
            guard pending.read.connection != connection || expired(pending.start, now) else { return nil }
            invalidate()
        }
        guard let sequence = try? DashboardWire.configurationSequence(request),
              let read = session.beginRead(connection: connection, sequence: sequence, at: now,
                                           date: Date(), uptime: sensorNow()) else { return nil }
        let id = UUID()
        pending = (id, read, now)
        return id
    }

    func finish(_ id: UUID, connection: UUID, reply: Data, allowed: Bool) -> [String: String]? {
        guard allowed else { invalidate(); return nil }
        guard let entry = pending, entry.id == id else { return nil }
        defer { invalidate() }
        guard entry.read.connection == connection else { return nil }
        let now = clock()
        guard !expired(entry.start, now) else { return ["status": "timed-out"] }
        guard let response = try? DashboardWire.reply(reply), response.sequence == entry.read.sequence,
              let result = session.inspectConfig(response.body, request: entry.read, connection: connection,
                                                 sequence: response.sequence, at: now) else {
            return ["status": "invalid"]
        }
        switch result {
        case .invalid: return ["status": "invalid"]
        case .timedOut: return ["status": "timed-out"]
        case .unsupportedVersion: return ["status": "unsupported-version"]
        case .notAdvertised: return ["status": "not-advertised"]
        case let .advertised(count, installed, missing):
            func layout(_ card: DashboardBridge.Card) -> String {
                guard installed.contains(card) else { return "absent" }
                return missing.contains(card) ? "unconfirmed" : "matched"
            }
            return ["status": "advertised", "rows": String(count),
                    "agent": layout(.aa), "scada": layout(.scada)]
        }
    }
}
