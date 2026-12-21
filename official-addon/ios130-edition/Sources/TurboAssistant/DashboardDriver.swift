import Darwin
import Foundation

/// Local references supplied by a trusted host, never inferred from the dashboard rows.
/// The adapter keeps these stable only for the lifetime of the corresponding installation.
struct DashboardOwnership: Equatable {
    struct Installation: Hashable {
        let device: UUID
        let card: DashboardBridge.Card
        let instance: UUID
    }

    struct Observation {
        let connection: UUID
        let installation: Installation
    }

    let connection: UUID
    private let installations: Set<Installation>
    var cards: Set<DashboardBridge.Card> { Set(installations.map { $0.card }) }

    init?(device: UUID, connection: UUID, approved: Set<Installation>, observed: [Observation]) {
        guard !observed.isEmpty, observed.count <= DashboardBridge.Card.allCases.count else { return nil }
        var cards = Set<DashboardBridge.Card>()
        var instances = Set<UUID>()
        var verified = Set<Installation>()
        for item in observed {
            let record = item.installation
            guard item.connection == connection, record.device == device, approved.contains(record),
                  !approved.contains(where: { $0.device == device && $0.card == record.card && $0 != record }),
                  cards.insert(record.card).inserted, instances.insert(record.instance).inserted else { return nil }
            verified.insert(record)
        }
        self.connection = connection
        installations = verified
    }
}

/// The adapter owns authenticated delivery and the lifetime of each paired connection.
/// A new connection (also to the same glasses) must receive a new UUID.
@MainActor protocol DashboardTransport: AnyObject {
    var connection: UUID? { get }
    var updating: Bool { get }
    var ownership: DashboardOwnership? { get }
    func readConfiguration(_ request: DashboardSession.ReadRequest,
                           completion: @escaping @MainActor (UUID, UInt32, Object) -> Void) throws
    func sendUpdate(_ packet: DashboardSession.Packet, on connection: UUID,
                    completion: @escaping @MainActor (UUID, UInt32, Object) -> Void) throws
    func cancelPending()
}

/// Shared adapters can scope cancellation to a particular configuration read and its updates.
@MainActor protocol DashboardScopedTransport: DashboardTransport {
    func cancelPending(for query: UUID)
}

// The last reference can be released off the main actor. Capture only the resource and
// its identifier so deferred cleanup cannot follow a later handoff.
func dashboardCleanup(_ cancel: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated { cancel() } }
    else { Task { @MainActor in cancel() } }
}

/// A connected host may opt in to foreground scheduling. Tests may drive ticks manually.
@MainActor final class DashboardDriver {
    // Legacy transports expose only a global cancel. Keep those exclusive for the grant.
    private static var exclusiveAdapters = Set<ObjectIdentifier>()
    typealias Source = () -> (AATimeline, AAAccount, Bool, SensorMonitor?)
    typealias Clock = () -> (ms: UInt64, date: Date, uptime: TimeInterval)
    private let allowed: () -> Bool
    private let sample: Source
    private let requiredCard: DashboardBridge.Card?
    private let clock: Clock
    private var session: DashboardSession
    private(set) var inspection: DashboardSession.Inspection?
    private(set) var inspectionFailure: String?
    private var transport: DashboardTransport?
    private var link: UUID?
    private var grant: UUID?
    private var query: UUID?
    private var changedDuringRead = false
    private var ownership: DashboardOwnership?
    private var reserveMS: Int64 = 0
    private var layoutWaitSince: UInt64?
    private var layoutReads = 0
    private var heartbeat: Task<Void, Never>?
    var state: DashboardSession.State { session.state }
    var metrics: DashboardSession.Metrics? { session.metrics }

    init(allowed: @escaping () -> Bool, sample: @escaping Source, clock: @escaping Clock = {
        (clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000, Date(), sensorNow())
    }, requiredCard: DashboardBridge.Card? = nil, sequences: DashboardSequence = DashboardSequence()) {
        self.session = DashboardSession(outbound: sequences)
        self.allowed = allowed
        self.requiredCard = requiredCard
        self.sample = sample
        self.clock = clock
    }

    // A diagnostic read cannot send a frame or renew a lease. Check expiry even if the
    // app has not been able to run its scheduled tick.
    func receipts(on adapter: DashboardTransport) -> DashboardSession.Receipts? {
        guard transport === adapter, let id = grant, current(id) != nil, session.state == .ready else { return nil }
        session.expire(at: clock().ms)
        guard session.state == .ready else { detach(); return nil }
        return session.receipts
    }

    func stop() {
        inspection = nil
        inspectionFailure = nil
        session.stop()
        detach()
    }

    private func detach() {
        heartbeat?.cancel()
        heartbeat = nil
        let old = transport
        let oldQuery = query
        grant = nil
        query = nil
        changedDuringRead = false
        transport = nil
        link = nil
        layoutWaitSince = nil
        layoutReads = 0
        ownership = nil
        if let old { Self.cancel(old, query: oldQuery) }
    }

    private static func cancel(_ adapter: DashboardTransport, query: UUID?) {
        if let scoped = adapter as? DashboardScopedTransport {
            if let query { scoped.cancelPending(for: query) }
        } else if exclusiveAdapters.remove(ObjectIdentifier(adapter)) != nil {
            adapter.cancelPending()
        }
    }

    private func current(_ id: UUID) -> DashboardTransport? {
        guard id == grant else { return nil }
        guard let transport, let link, transport.connection == link, !transport.updating,
              allowed(), transport.ownership == ownership else { stop(); return nil }
        return transport
    }

    // Diagnostic reads never interrupt a running publisher and never retain a sending grant.
    func inspectOnce(on adapter: DashboardTransport, expectedConnection: UUID? = nil) throws {
        guard grant == nil else { throw DashboardBridge.Invalid.frame }
        try begin(on: adapter, reserveMS: 0, inspectOnly: true, expectedConnection: expectedConnection)
        guard let id = grant else { return }
        heartbeat = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(DashboardSession.streamWindowMS)) } catch { return }
            guard let self, self.current(id) != nil else { return }
            self.stop()
            self.inspection = .timedOut
        }
    }

    func start(on adapter: DashboardTransport?, reserveMS: Int64) throws {
        try begin(on: adapter, reserveMS: reserveMS, inspectOnly: false)
    }

    private func begin(on adapter: DashboardTransport?, reserveMS: Int64, inspectOnly: Bool,
                       expectedConnection: UUID? = nil) throws {
        stop()
        guard allowed(), let adapter, let connection = adapter.connection, !adapter.updating,
              (0..<Int64(DashboardSession.streamWindowMS)).contains(reserveMS) else {
            if expectedConnection != nil { throw DashboardBridge.Invalid.frame }
            return
        }
        if let expectedConnection, connection != expectedConnection { throw DashboardBridge.Invalid.frame }
        let evidence = adapter.ownership
        guard evidence == nil || evidence?.connection == connection else { return }
        guard adapter is DashboardScopedTransport || Self.exclusiveAdapters.insert(ObjectIdentifier(adapter)).inserted
        else { throw DashboardBridge.Invalid.frame }
        self.reserveMS = reserveMS
        let id = UUID()
        grant = id
        transport = adapter
        link = connection
        ownership = evidence
        try readConfiguration(on: adapter, connection: connection, id: id, now: clock(), inspectOnly: inspectOnly)
    }

    private func readConfiguration(on adapter: DashboardTransport, connection: UUID, id: UUID,
                                   now: (ms: UInt64, date: Date, uptime: TimeInterval), inspectOnly: Bool = false) throws {
        let prior = session.layoutEvidence
        guard let read = session.beginRead(connection: connection, at: now.ms,
                                           date: now.date, uptime: now.uptime) else { stop(); return }
        query = read.token
        layoutWaitSince = nil
        do {
            try adapter.readConfiguration(read) { [weak self] source, seq, reply in
                guard let self, self.query == read.token, self.current(id) != nil,
                      self.session.state == .querying else { return }
                let received = self.clock().ms
                if inspectOnly {
                    guard let result = self.session.inspectConfig(reply, request: read, connection: source,
                                                                  sequence: seq, at: received) else { return }
                    self.stop()
                    self.inspection = result
                    if result == .invalid { self.inspectionFailure = DashboardSession.ConfigShape(reply).rejection }
                    return
                }
                _ = self.session.receiveConfig(reply, request: read, connection: source,
                    sequence: seq, verified: self.ownership?.cards ?? [], at: received, prior: prior)
                switch self.session.state {
                case .awaitingLayout:
                    if self.layoutReads < 3 {
                        self.layoutWaitSince = received
                    } else {
                        self.session.endLayoutWait()
                        self.detach()
                    }
                case .ready:
                    if let required = self.requiredCard, !self.session.includes(required) { self.stop(); return }
                    if self.changedDuringRead {
                        self.changedDuringRead = false
                        do { try self.tick(changed: true) } catch { self.stop() }
                    }
                case .querying: break
                default: self.detach()
                }
            }
        } catch { stop(); throw error }
    }

    /// Schedule only for an explicit foreground grant. No BLE or network service is started here.
    func startForeground(on adapter: DashboardTransport?, reserveMS: Int64,
                         wait: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }) throws {
        try start(on: adapter, reserveMS: reserveMS)
        guard let id = grant else { return }
        var previous = clock().ms
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await wait()
                    guard !Task.isCancelled, let self, self.grant == id else { return }
                    let now = self.clock().ms
                    // A delayed wake cannot revive a session that went silent for a full stream window.
                    guard now >= previous, now - previous < DashboardSession.streamWindowMS else { self.stop(); return }
                    previous = now
                    try self.tick()
                    if self.grant != id { return }
                } catch {
                    if let self, self.grant == id { self.stop() }
                    return
                }
            }
        }
    }

    deinit {
        heartbeat?.cancel()
        if let transport { dashboardCleanup { [query] in Self.cancel(transport, query: query) } }
    }

    func tick(changed: Bool = false) throws {
        guard let id = grant, let adapter = current(id), let connection = link else { return }
        let now = clock()
        session.expire(at: now.ms)
        if session.state == .timedOut { detach(); return }
        if changed && (session.state == .querying || session.state == .awaitingLayout) {
            changedDuringRead = true
        }
        if session.state == .querying { return }
        if session.state == .awaitingLayout {
            guard let since = layoutWaitSince, now.ms >= since, now.ms - since < DashboardSession.streamWindowMS else { stop(); return }
            guard now.ms - since >= 2000 else { return }
            layoutReads += 1
            try readConfiguration(on: adapter, connection: connection, id: id, now: now)
            return
        }
        guard let query else { return }
        session.tick(for: query, at: now.ms, active: true, protectedDataAvailable: true,
                     connected: true, updating: false)
        guard session.state == .ready else { detach(); return }
        if changed { session.requestUpdate(for: query) }
        guard session.canDrain else { return }
        let values = sample()
        guard current(id) != nil else { return }
        let sampled = clock()
        guard sampled.ms >= now.ms else { stop(); return }
        do {
            guard let packet = try session.next(at: sampled.ms, date: sampled.date, uptime: sampled.uptime,
                                                reserveMS: reserveMS, sample: { values }) else {
                if session.state != .ready { detach() }
                return
            }
            try send(packet, via: adapter, connection: connection, grant: id)
        } catch { stop(); throw error }
    }

    #if R3_RELAY_TEST
    // Compile only in the local fixture executable. Never use an rApp receipt as a device ack.
    func offerFixture(_ raw: String) throws {
        guard let id = grant, let adapter = current(id), let connection = link, let query,
              session.state == .ready else { return }
        let now = clock()
        guard let ms = Int64(exactly: (now.date.timeIntervalSince1970 * 1000).rounded(.down)) else { return }
        do {
            guard let packet = try session.nextSnapshot(raw, for: query, at: now.ms, nowMS: ms) else {
                if session.state != .ready { detach() }
                return
            }
            try send(packet, via: adapter, connection: connection, grant: id)
        } catch { stop(); throw error }
    }
    #endif

    private func send(_ packet: DashboardSession.Packet, via adapter: DashboardTransport,
                      connection: UUID, grant id: UUID) throws {
        let expected = packet.sequence, token = packet.query
        try adapter.sendUpdate(packet, on: connection) { [weak self] source, seq, reply in
            guard let self, self.current(id) != nil, source == connection, seq == expected else { return }
            self.session.acknowledge(reply, for: token, sequence: seq, at: self.clock().ms)
            guard self.session.state == .ready else { self.detach(); return }
            // Radio events can stop immediately after an exit. Flush a pending change only
            // after a matched acknowledgement, sampling the latest gate rather than old bytes.
            if self.requiredCard == .scada && self.session.canDrain {
                do { try self.tick() } catch { self.stop() }
            }
        }
    }
}
