import Foundation

/// A live outbound route enables only a configuration read. It grants no ownership.
@MainActor final class DashboardLink586: DashboardChannel {
    struct Snapshot {
        var device: String?
        var connected: Bool
        var sent: Int
        var received: Int
        var rejected: Int
        var downEvents: Int
        var lastError: String?
        var token: UUID? = nil
        var bidirectional = false
        var configurationObserved = false
    }

    typealias Send = (UInt32, String, UUID, @escaping @MainActor (Bool) -> Void) -> Bool
    typealias ProbeRoute = (device: String, token: UUID)
    private let probeRoute: (_ requireInbound: Bool) -> ProbeRoute?
    private var configurationObserved = false
    private let send: Send
    private let currentRoute: (String) -> UUID?
    private let blocked: () -> Bool
    private var link: UUID?
    private var observedDevice: String?
    private var sent = 0
    private var received = 0
    private var rejected = 0
    private var downEvents = 0
    private var lastError: String?

    private final class Pending {
        let transaction: UUID
        let sequence: UInt32
        let onReject: @MainActor () -> Void
        let receive: @MainActor (UUID, Data) -> Void
        var started = false
        var accepted: Bool?
        var receipt: Data?

        init(_ transaction: UUID, _ sequence: UInt32, onReject: @escaping @MainActor () -> Void,
             _ receive: @escaping @MainActor (UUID, Data) -> Void) {
            self.transaction = transaction
            self.sequence = sequence
            self.onReject = onReject
            self.receive = receive
        }
    }
    private var pending: Pending?

    var connection: UUID? {
        if let link, let observedDevice {
            if !blocked(), currentRoute(observedDevice) == link { return link }
            invalidate(route: link)
        }
        guard !blocked(), let candidate = probeRoute(true) ?? probeRoute(false),
              (1...200).contains(candidate.device.utf16.count),
              currentRoute(candidate.device) == candidate.token else { return nil }
        observedDevice = candidate.device
        link = candidate.token
        return candidate.token
    }
    var updating: Bool { blocked() }
    var ownership: DashboardOwnership? { nil }

    init(send: @escaping Send, currentRoute: @escaping (String) -> UUID?, blocked: @escaping () -> Bool,
         probeRoute: @escaping (Bool) -> ProbeRoute? = { _ in nil }) {
        self.probeRoute = probeRoute
        self.send = send
        self.currentRoute = currentRoute
        self.blocked = blocked
    }

    var snapshot: Snapshot {
        let connected = connection != nil
        return Snapshot(device: observedDevice, connected: connected, sent: sent, received: received,
                        rejected: rejected, downEvents: downEvents, lastError: lastError,
                        token: link, bidirectional: connected && probeRoute(true)?.token == link,
                        configurationObserved: configurationObserved)
    }

    func exchange(_ data: Data, connection: UUID, transaction: UUID,
                  onReject: @escaping @MainActor () -> Void = {},
                  receive: @escaping @MainActor (UUID, Data) -> Void) throws {
        guard let sequence = try? DashboardWire.configurationSequence(data) else {
            lastError = "只允许读取看板配置"
            throw DashboardBridge.Invalid.frame
        }
        guard self.connection == connection, let target = observedDevice else {
            lastError = "无有效看板连接"
            throw DashboardBridge.Invalid.frame
        }
        guard pending == nil else {
            lastError = "已有未完成事务"
            throw DashboardBridge.Invalid.frame
        }
        let request = Pending(transaction, sequence, onReject: onReject, receive)
        pending = request
        let started = send(sequence, target, connection) { [weak self, weak request] ok in
            guard let self, let request, self.pending === request, request.accepted == nil else { return }
            request.accepted = ok
            if request.started { self.finishSend(request) }
        }
        guard pending === request, self.connection == connection, started else {
            if pending === request { reject("发送未启动") }
            throw DashboardBridge.Invalid.frame
        }
        request.started = true
        if request.accepted != nil {
            finishSend(request)
            if request.accepted == false { throw DashboardBridge.Invalid.frame }
        }
    }

    private func finishSend(_ request: Pending) {
        guard let connection, pending === request else { return }
        guard request.accepted == true else { reject("宿主拒绝发送"); return }
        sent += 1
        lastError = nil
        if let receipt = request.receipt {
            recordConfiguration()
            pending = nil
            request.receive(connection, receipt)
        }
    }

    func cancel(_ transaction: UUID) {
        if pending?.transaction == transaction { pending = nil }
    }

    func ingest(device: String, route: UUID, payload: Data) {
        _ = connection // Retire a stale route before considering a newly observed receipt.
        guard (1...200).contains(device.utf16.count), !blocked(), currentRoute(device) == route,
              let reply = try? DashboardWire.reply(payload), reply.body["cmd"] as? String == "dashboard_config"
        else { return }
        if link != route {
            if let link { invalidate(route: link) }
            link = route
            observedDevice = device
        }
        guard device == observedDevice else { return }
        guard let request = pending else { recordConfiguration(); return }
        guard request.sequence == reply.sequence, request.receipt == nil else { return }
        // Only count an active reply once dispatch has succeeded and the host accepted it.
        if request.started && request.accepted == true {
            recordConfiguration()
            pending = nil
            request.receive(route, payload)
        } else {
            request.receipt = payload
        }
    }

    private func recordConfiguration() {
        configurationObserved = true
        received += 1
    }

    func invalidate(route: UUID) {
        guard link == route else { return }
        link = nil
        observedDevice = nil
        configurationObserved = false
        downEvents += 1
        reject("看板连接失效")
    }

    private func reject(_ message: String) {
        guard let request = pending else { return }
        pending = nil
        rejected += 1
        lastError = message
        request.onReject()
    }
}

#if os(iOS) && CHEATER_OTA586
/// Re-encode from a nonzero sequence. No raw frame can cross the send boundary.
@objc(TIODashboard586Query) public final class Dashboard586Query: NSObject {
    @objc(recoverySequence:) public static func recoverySequence(_ frame: Data) -> UInt32 {
        (try? DashboardWire.configurationSequence(frame)) ?? 0
    }
    @objc(recoveryReply:expected:) public static func recoveryReply(_ frame: Data, expected: UInt32) -> Int {
        DashboardWire.recoveryReply(frame, expected: expected)
    }
    @objc(frame:) public static func frame(_ sequence: UInt32) -> Data? {
        try? DashboardWire.query(sequence: sequence)
    }
}

extension DashboardLink586 {
    static let sharedProbe = live()

    private static func live() -> DashboardLink586 {
        let link = DashboardLink586(
            send: { sequence, target, route, done in
                TIODashboard586SendQuery(sequence, target, route) { ok in
                    MainActor.assumeIsolated { done(ok) }
                }
            },
            currentRoute: { TIODashboard586CurrentRoute($0) },
            blocked: { TIOOTA586DashboardBlocked() },
            probeRoute: { requireInbound in
                var device: NSString?
                guard let token = TIODashboard586ProbeRoute(requireInbound, &device), let device else { return nil }
                return (device as String, token)
            })
        TIODashboard586SetHandlers(
            { [weak link] device, route, payload in
                MainActor.assumeIsolated {
                    guard let link else { return }
                    if let shape = DashboardWire.observedConfiguration(payload),
                       TIODashboard586RecordShape(route, shape.report as [String: NSNumber]) {
                        TIOOTA586RefreshFeedReport()
                    }
                    link.ingest(device: device, route: route, payload: payload)
                }
            },
            { [weak link] route in
                MainActor.assumeIsolated {
                    link?.invalidate(route: route)
                    TIOOTA586RefreshFeedReport()
                }
            })
        return link
    }
}
#endif
