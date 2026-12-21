import Foundation
import Testing
@testable import TurboAssistant

@MainActor private final class Dashboard586Fixture {
    var device = "A"
    var route = UUID()
    var captured: DashboardLink586.ProbeRoute?
    var inbound = false
    var blocked = false
    var started = true
    var inline: Bool?
    var sequences = [UInt32]()
    var callbacks = [@MainActor (Bool) -> Void]()
    lazy var link = DashboardLink586(send: { [unowned self] sequence, device, route, callback in
        #expect(device == self.device && route == self.route && !self.blocked)
        self.sequences.append(sequence)
        self.callbacks.append(callback)
        if let inline = self.inline { callback(inline) }
        return self.started
    }, currentRoute: { [unowned self] in $0 == self.device ? self.route : nil },
    blocked: { [unowned self] in self.blocked },
    probeRoute: { [unowned self] required in required && !self.inbound ? nil : self.captured })

    func ingest(_ sequence: UInt8, device: String? = nil, route: UUID? = nil, command: String = "dashboard_config") {
        let json = Data(#"{"cmd":"\#(command)","payload":{"value":0,"version":1,"data":{}}}"#.utf8)
        let bytes = Data([48, 2, 40, sequence, 16, 19, 8, 1, 26, UInt8(json.count)]) + json
        link.ingest(device: device ?? self.device, route: route ?? self.route, payload: bytes)
    }

    var deliveries = [UUID]()
    func query(_ sequence: UInt32 = 2, id: UUID = UUID()) throws {
        try link.exchange(DashboardWire.query(sequence: sequence), connection: route, transaction: id) { [weak self] source, _ in
            self?.deliveries.append(source)
        }
    }
}

@MainActor @Suite struct DashboardLink586Tests {
    @Test func onlyTheDisplayedRouteMayStartTheDiagnostic() throws {
        let f = Dashboard586Fixture()
        f.captured = (f.device, f.route)
        let displayed = try #require(f.link.snapshot.token)
        let driver = DashboardDriver(allowed: { true }, sample: {
            Issue.record("Read-only query sampled live data")
            return (AATimeline(status: .idle), AAAccount(), false, nil)
        })
        let transport = DashboardWireTransport(f.link)
        f.blocked = true
        #expect(throws: DashboardBridge.Invalid.frame) {
            try driver.inspectOnce(on: transport, expectedConnection: displayed)
        }
        f.blocked = false
        f.route = UUID()
        f.captured = (f.device, f.route)
        #expect(throws: DashboardBridge.Invalid.frame) {
            try driver.inspectOnce(on: transport, expectedConnection: displayed)
        }
        #expect(f.sequences.isEmpty)
        try driver.inspectOnce(on: transport, expectedConnection: f.route)
        #expect(f.sequences == [1])
        f.ingest(1)
        #expect(driver.inspection == nil)
        #expect(!f.link.snapshot.configurationObserved && f.link.snapshot.received == 0)
        f.callbacks[0](true)
        #expect(f.link.snapshot.configurationObserved && f.link.snapshot.received == 1)
        #expect(driver.inspection == .notAdvertised && driver.state == .stopped)
        #expect(f.link.ownership == nil && f.sequences == [1])
    }

    @Test func firstReadNeedsOnlyLiveBusinessRoute() throws {
        let f = Dashboard586Fixture()
        f.captured = (f.device, UUID())
        #expect(f.link.connection == nil)
        f.captured = (f.device, f.route)
        let initial = f.link.snapshot
        #expect(initial.connected && !initial.bidirectional && !initial.configurationObserved)
        #expect(f.sequences.isEmpty && f.link.ownership == nil)
        f.inbound = true
        f.link.ingest(device: f.device, route: f.route, payload: Data([0]))
        #expect(f.link.snapshot.bidirectional && !f.link.snapshot.configurationObserved)
        let write = try DashboardBridge.frame(["cmd": "dashboard_config", "payload": ["value": 1, "version": 1]], sequence: 2)
        #expect(throws: DashboardBridge.Invalid.frame) {
            try f.link.exchange(write, connection: f.route, transaction: UUID()) { _, _ in }
        }
        try f.query()
        #expect(throws: DashboardBridge.Invalid.frame) { try f.query(3) }
        #expect(f.sequences == [2])
        f.ingest(3)
        f.callbacks[0](true)
        #expect(f.deliveries.isEmpty && !f.link.snapshot.configurationObserved)
        f.ingest(2)
        #expect(f.deliveries == [f.route] && f.link.snapshot.configurationObserved)
        #expect(f.link.ownership == nil)
    }

    @Test func outboundOnlyReadCannotCompleteOnReplacementRoute() throws {
        let f = Dashboard586Fixture()
        f.captured = (f.device, f.route)
        try f.query()
        f.ingest(2)
        f.route = UUID()
        f.captured = (f.device, f.route)
        f.callbacks[0](true)
        #expect(f.link.connection == f.route && !f.link.snapshot.configurationObserved)
        #expect(f.link.snapshot.sent == 0 && f.deliveries.isEmpty)
        f.blocked = true
        #expect(f.link.connection == nil)
        #expect(throws: DashboardBridge.Invalid.frame) { try f.query() }
        #expect(f.sequences == [2])
    }

    @Test func configurationBeforeOpeningProbeSurvivesWithoutGrantingOwnership() throws {
        let f = Dashboard586Fixture()
        f.ingest(1, command: "glass_preview")
        #expect(f.link.snapshot.received == 0)
        f.ingest(2)
        let screen = f.link.snapshot
        #expect(screen.connected && screen.sent == 0 && screen.received == 1)
        #expect(f.link.ownership == nil)
        f.route = UUID()
        #expect(!f.link.snapshot.connected)
        #expect(f.sequences.isEmpty)
    }

    @Test func requiresBoundRouteAndConfigurationReceipt() throws {
        let f = Dashboard586Fixture()
        #expect(throws: DashboardBridge.Invalid.frame) { try f.query() }
        f.ingest(1, device: "B")
        f.ingest(1, route: UUID())
        f.ingest(1, command: "other")
        f.link.ingest(device: "A", route: f.route, payload: Data(count: 8193))
        #expect(f.link.connection == nil)
        #expect(f.sequences.isEmpty)
        f.ingest(1)
        #expect(f.link.connection == f.route)
        #expect(f.link.snapshot.device == "A")
        #expect(f.link.snapshot.received == 1)
        #expect(f.link.ownership == nil)
    }

    @Test func onlyConfigurationReadsReachHost() throws {
        let f = Dashboard586Fixture()
        f.ingest(1)
        let update = try DashboardBridge.frame(["cmd": DashboardBridge.capabilities], sequence: 2)
        let write = try DashboardBridge.frame(["cmd": "dashboard_config", "payload": ["version": 1, "value": 1]], sequence: 2)
        for data in [Data(), Data([1]), Data(count: 8193), update, write] {
            #expect(throws: DashboardBridge.Invalid.frame) {
                try f.link.exchange(data, connection: f.route, transaction: UUID()) { _, _ in }
            }
        }
        try f.query(.max)
        #expect(throws: DashboardBridge.Invalid.frame) { try f.query() }
        #expect(f.sequences == [.max])
    }

    @Test func requiresBothHostAcceptanceAndMatchedReceiptInEitherOrder() throws {
        for early in [true, false] {
            let f = Dashboard586Fixture()
            f.ingest(1)
            try f.query()
            #expect(f.link.snapshot.sent == 0)
            f.ingest(2, device: "B")
            f.ingest(2, route: UUID())
            f.ingest(3)
            f.ingest(2, command: "other")
            if early { f.ingest(2) }
            #expect(f.deliveries.isEmpty)
            f.callbacks[0](true)
            if !early {
                #expect(f.deliveries.isEmpty)
                f.ingest(2)
            }
            f.callbacks[0](false)
            f.ingest(2)
            #expect(f.deliveries == [f.route])
            #expect(f.link.snapshot.sent == 1)
            #expect(f.link.snapshot.rejected == 0)
        }
    }

    @Test func asynchronousRejectionDropsBufferedReceiptAndNeverCountsSuccess() throws {
        let f = Dashboard586Fixture()
        f.ingest(1)
        let wire = DashboardWireTransport(f.link)
        var session = DashboardSession()
        let pending = session.beginRead(connection: f.route, at: 0, date: Date(), uptime: 0)
        let read = try #require(pending)
        var completed = false
        try wire.readConfiguration(read) { _, _, _ in completed = true }
        f.ingest(UInt8(read.sequence))
        f.callbacks[0](false)
        f.callbacks[0](true)
        f.ingest(UInt8(read.sequence))
        #expect(!completed)
        #expect(f.link.snapshot.sent == 0)
        #expect(f.link.snapshot.rejected == 1)
        #expect(f.link.snapshot.lastError != nil)
        let next = session.beginRead(connection: f.route, at: 1, date: Date(), uptime: 1)
        let retry = try #require(next)
        var replies = [UInt32]()
        try wire.readConfiguration(retry) { _, sequence, _ in replies.append(sequence) }
        try #require(f.callbacks.count == 2)
        f.callbacks[0](false)
        f.callbacks[1](true)
        f.ingest(UInt8(read.sequence))
        #expect(replies.isEmpty)
        f.ingest(UInt8(retry.sequence))
        #expect(!completed && replies == [retry.sequence])
        #expect(f.link.snapshot.sent == 1 && f.link.snapshot.rejected == 1)
    }

    @Test func failedStartAndInlineRejectionAreTerminal() {
        for started in [false, true] {
            let f = Dashboard586Fixture()
            f.ingest(1)
            f.started = started
            f.inline = !started
            #expect(throws: DashboardBridge.Invalid.frame) { try f.query() }
            f.ingest(2)
            #expect(f.link.snapshot.rejected == 1)
            #expect(f.link.snapshot.sent == 0)
            #expect(f.deliveries.isEmpty)
        }
    }

    @Test func disconnectSwitchAndSameDeviceRebindRetireOldRequests() throws {
        let f = Dashboard586Fixture()
        f.ingest(1)
        let first = f.route
        try f.query()
        f.route = UUID()
        #expect(f.link.connection == nil)
        f.ingest(2, route: first)
        #expect(!f.link.snapshot.connected)
        f.ingest(1)
        f.link.invalidate(route: first)
        #expect(f.link.connection == f.route)
        try f.query(3)
        f.callbacks[0](true)
        f.ingest(3)
        f.device = "B"
        f.route = UUID()
        f.ingest(1)
        f.callbacks[1](true)
        #expect(f.link.snapshot.device == "B")
        #expect(f.link.snapshot.sent == 0)
        #expect(f.deliveries.isEmpty)
        f.link.invalidate(route: f.route)
        #expect(f.link.connection == nil)
        #expect(f.link.snapshot.downEvents == 3)
    }

    @Test func otaBlocksAndEpochChangeRequiresFreshObservation() throws {
        let f = Dashboard586Fixture()
        f.ingest(1)
        try f.query()
        f.ingest(2)
        f.blocked = true
        #expect(f.link.updating)
        f.callbacks[0](true)
        #expect(f.deliveries.isEmpty)
        #expect(f.link.snapshot.sent == 0)
        f.ingest(1)
        #expect(throws: DashboardBridge.Invalid.frame) { try f.query() }
        f.blocked = false
        f.route = UUID()
        #expect(f.link.connection == nil)
        f.ingest(1)
        try f.query()
        f.route = UUID() // An entire OTA cycle elapsed between observations.
        f.callbacks[1](true)
        #expect(f.link.connection == nil)
        #expect(f.link.snapshot.sent == 0)
    }

    @Test func cancelledCallbackCannotAffectReusedTransaction() throws {
        let f = Dashboard586Fixture()
        f.ingest(1)
        let id = UUID()
        try f.query(id: id)
        f.ingest(2)
        f.link.cancel(id)
        try f.query(3, id: id)
        f.link.cancel(UUID())
        f.callbacks[0](false)
        f.callbacks[1](true)
        f.ingest(2)
        #expect(f.deliveries.isEmpty)
        f.ingest(3)
        #expect(f.deliveries == [f.route])
        #expect(f.link.snapshot.rejected == 0)
    }
}
