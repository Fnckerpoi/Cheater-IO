import Foundation
import Testing
@testable import TurboAssistant

@MainActor private final class LabChannel: DashboardChannel {
    var connection: UUID? = UUID()
    var updating = false
    var ownership: DashboardOwnership?
    init() {
        guard let connection else { return }
        let card = DashboardOwnership.Installation(device: UUID(), card: .scada, instance: UUID())
        ownership = DashboardOwnership(device: card.device, connection: connection, approved: [card],
            observed: [.init(connection: connection, installation: card)])
    }
    var ids = [UUID]()
    var rejections = [@MainActor () -> Void]()
    var frames = [Data]()
    var callbacks = [@MainActor (UUID, Data) -> Void]()
    var cancelled = [UUID]()
    var fail = false
    var immediate: Data?

    func exchange(_ data: Data, connection: UUID, transaction: UUID,
                  onReject: @escaping @MainActor () -> Void,
                  receive: @escaping @MainActor (UUID, Data) -> Void) throws {
        ids.append(transaction)
        rejections.append(onReject)
        frames.append(data)
        callbacks.append(receive)
        if fail { throw DashboardBridge.Invalid.frame }
        if let immediate { receive(connection, immediate) }
    }

    func cancel(_ transaction: UUID) { cancelled.append(transaction) }
}

// Construct independently of DashboardBridge.frame. Reordered fields and an empty
// optional field 4 are valid according to Turbo CardEnvelope.reply.
private func reply(_ raw: String, seq: UInt8 = 1) -> Data {
    let n = raw.utf8.count
    let length: [UInt8] = n < 128 ? [UInt8(n)] : [UInt8(n % 128) | 128, UInt8(n / 128)]
    return Data([48, 2, 40, seq, 16, 19, 8, 1, 34, 0, 26] + length) + Data(raw.utf8)
}

private func configuration(quoted: Bool, ordinary: Bool = false) throws -> Data {
    let row = ["name": "FPS-SCADA", "type": "a2ui", "cheater_layout": "scada-1", "id": "turbo_ui_card_c586_scada"]
    let config: Object = ordinary ? ["widgets": [2]] : ["cheater_cards_v2": "1", "widgets_v2": [row]]
    let data: Any = quoted ? String(decoding: try DashboardBridge.json(config), as: UTF8.self) : config
    let body: Object = ["cmd": "dashboard_config", "payload": ["data": data, "version": 1, "value": 0] as Object]
    return reply(String(decoding: try DashboardBridge.json(body), as: UTF8.self))
}

@MainActor private final class TestDashboardProvider: NSObject, DashboardProvider {
    let device = UUID(), link = UUID(), instance = UUID()
    var foreground: UUID? = UUID()
    var background: UUID?
    lazy var approved: DashboardInstallations? = installs()
    lazy var actual: DashboardInstallations? = installs()
    var frames = [Data]()
    var pending = [UUID]()
    var cancelled = [UUID]()
    var callbacks = [@MainActor (UUID, UUID, Data) -> Void]()
    var inline: Data?
    var inlinePrefix = [Data]()
    var accept = true

    func installs(device: UUID? = nil, link: UUID? = nil, instance: UUID? = nil) -> DashboardInstallations {
        DashboardInstallations(device: device ?? self.device, connection: link ?? self.link,
                               agent: nil, scada: instance ?? self.instance)
    }
    func dashboardGrant(backgroundSensorOnly: Bool) -> UUID? { backgroundSensorOnly ? background : foreground }
    func approvedInstallations(for grant: UUID) -> DashboardInstallations? { approved }
    func observedInstallations(on connection: UUID) -> DashboardInstallations? { actual }
    func submitDashboardFrame(_ frame: Data, connection: UUID, grant: UUID, transaction: UUID,
                              reply: @escaping @MainActor (UUID, UUID, Data) -> Void) -> Bool {
        guard connection == link, grant == foreground || grant == background else { return false }
        frames.append(frame)
        pending.append(transaction)
        callbacks.append(reply)
        for bytes in inlinePrefix { reply(link, transaction, bytes) }
        if let inline { reply(link, transaction, inline) }
        return accept
    }
    func cancelDashboardTransaction(_ transaction: UUID) { cancelled.append(transaction) }
}

@Suite @MainActor struct DashboardWireTests {
    @Test func recoveryRequiresMatchedR3Configuration() throws {
        for quoted in [false, true] {
            let valid = try configuration(quoted: quoted)
            #expect(DashboardWire.recoveryReply(valid, expected: 1) == 1)
            #expect(DashboardWire.recoveryReply(valid, expected: 2) == 0)
            #expect(DashboardWire.recoveryReply(valid, expected: 0) == 0)
            let stock = try configuration(quoted: quoted, ordinary: true)
            #expect(DashboardWire.recoveryReply(stock, expected: 1) == -1)
        }
        let unsupported = reply(#"{"cmd":"dashboard_config","payload":{"value":0,"version":1,"data":{"cheater_cards_v2":"1","widgets_v2":[{}]}}}"#)
        #expect(DashboardWire.recoveryReply(unsupported, expected: 1) == -1)
        let query = try DashboardWire.query(sequence: 1)
        #expect(DashboardWire.recoveryReply(query, expected: 1) == 0)
    }

    @Test func busyAdapterRejectsSecondDriverWithoutCancellingFirst() throws {
        let channel = LabChannel()
        let link = try #require(channel.connection)
        let adapter = DashboardWireTransport(channel)
        func makeDriver() -> DashboardDriver {
            DashboardDriver(allowed: { true }, sample: { (AATimeline(status: .idle), AAAccount(), true, nil) })
        }
        let first = makeDriver()
        try first.start(on: adapter, reserveMS: 0)
        let other = makeDriver()
        #expect(throws: DashboardBridge.Invalid.self) { try other.start(on: adapter, reserveMS: 0) }
        #expect(channel.cancelled.isEmpty && other.state == .stopped)
        channel.callbacks[0](link, try configuration(quoted: false))
        try #require(first.state == .ready)
        try other.start(on: adapter, reserveMS: 0)
        #expect(throws: DashboardBridge.Invalid.self) { try first.tick() }
        #expect(channel.cancelled == [channel.ids[0]])
        other.stop()
        #expect(channel.cancelled == channel.ids)
    }

    @Test func releasingDriverCancelsOnlyItsOwnExchange() throws {
        let channel = LabChannel()
        let link = try #require(channel.connection)
        let adapter = DashboardWireTransport(channel)
        func makeDriver() -> DashboardDriver {
            DashboardDriver(allowed: { true }, sample: { (AATimeline(status: .idle), AAAccount(), true, nil) })
        }
        var first: DashboardDriver? = makeDriver()
        try first?.start(on: adapter, reserveMS: 0)
        channel.callbacks[0](link, try configuration(quoted: false))
        var other: DashboardDriver? = makeDriver()
        try other?.start(on: adapter, reserveMS: 0)
        first = nil
        #expect(channel.cancelled == [channel.ids[0]])
        other = nil
        #expect(channel.cancelled == channel.ids)
    }

    @Test func releasingTransportOrChannelCancelsExactTransactionOnce() throws {
        let provider = TestDashboardProvider()
        var bound = BoundDashboardChannel(provider, backgroundSensorOnly: false)
        let transaction = UUID()
        try bound?.exchange(DashboardWire.query(sequence: 1), connection: provider.link, transaction: transaction) { _, _ in
            Issue.record("Released channel forwarded a callback")
        }
        bound = nil
        #expect(provider.cancelled == [transaction])
        let channel = LabChannel()
        let link = try #require(channel.connection)
        var wire: DashboardWireTransport? = DashboardWireTransport(channel)
        var session = DashboardSession()
        let request = session.beginRead(connection: link, at: 0, date: Date(), uptime: 0)
        try wire?.readConfiguration(#require(request)) { _, _, _ in Issue.record("Released wire forwarded a callback") }
        wire = nil
        #expect(channel.ids.count == 1 && channel.cancelled == channel.ids)
    }

    @Test func inlineBacklogIsBoundedAndCannotBlockLaterAsyncReply() throws {
        let p = TestDashboardProvider()
        let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
        let transaction = UUID()
        p.inlinePrefix = Array(repeating: reply("{}", seq: 1), count: 100)
        var delivered = 0
        try channel.exchange(DashboardWire.query(sequence: 1), connection: p.link, transaction: transaction) { _, _ in
            delivered += 1
        }
        #expect(delivered == 8)
        p.callbacks[0](p.link, transaction, try configuration(quoted: false))
        #expect(delivered == 9)
        channel.cancel(transaction)
    }

    @Test func ninthInlineReceiptSurvivesEightWrongSequences() throws {
        let p = TestDashboardProvider()
        let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
        p.inlinePrefix = (2...9).map { reply("{}", seq: UInt8($0)) }
        let valid = try configuration(quoted: true)
        p.inline = valid
        var received = [Data]()
        try channel.exchange(DashboardWire.query(sequence: 1), connection: p.link, transaction: UUID()) { _, bytes in
            received.append(bytes)
        }
        #expect(received == [valid])
    }

    @Test func wrongInlineSequenceDoesNotHideMatchingConfigurationOrUpdate() throws {
        let p = TestDashboardProvider()
        let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
        let adapter = DashboardWireTransport(channel)
        let driver = DashboardDriver(allowed: { true }, sample: { (AATimeline(status: .idle), AAAccount(), true, nil) })
        p.inlinePrefix = [Data(), reply("{}", seq: 3)]
        p.inline = try configuration(quoted: true)
        try driver.start(on: adapter, reserveMS: 0)
        try #require(driver.state == .ready)
        p.inline = reply(#"{"code":0}"#, seq: 2)
        try driver.tick()
        #expect(driver.metrics != nil && p.cancelled == p.pending && p.frames.count == 2)
    }

    @Test func hostRequiresMatchingApprovalAndObservation() {
        let p = TestDashboardProvider()
        #expect(BoundDashboardChannel(p, backgroundSensorOnly: true) == nil)
        #expect(BoundDashboardChannel(p, backgroundSensorOnly: false) != nil)
        p.background = UUID()
        #expect(BoundDashboardChannel(p, backgroundSensorOnly: true) != nil)
        for actual in [p.installs(device: UUID()), p.installs(link: UUID()), p.installs(instance: UUID()), nil] {
            p.actual = actual
            #expect(BoundDashboardChannel(p, backgroundSensorOnly: false) == nil)
        }
        p.actual = p.installs()
        p.approved = nil
        #expect(BoundDashboardChannel(p, backgroundSensorOnly: false) == nil)
        p.approved = DashboardInstallations(device: p.device, connection: p.link, agent: p.instance, scada: nil)
        p.actual = p.approved
        #expect(BoundDashboardChannel(p, backgroundSensorOnly: true) == nil)
        #expect(p.frames.isEmpty)
    }

    @Test func hostBindsBothCallbackIdentifiersAndInvalidatesOnReinstall() throws {
        let p = TestDashboardProvider()
        let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
        let adapter = DashboardWireTransport(channel)
        let driver = DashboardDriver(allowed: { true }, sample: {
            (AATimeline(status: .unconfigured), AAAccount(), true, nil)
        })
        try driver.start(on: adapter, reserveMS: 0)
        try #require(p.frames.count == 1)
        let cfg = try configuration(quoted: true)
        p.callbacks[0](p.link, UUID(), cfg)
        p.callbacks[0](UUID(), p.pending[0], cfg)
        #expect(driver.state == .querying && p.cancelled.isEmpty)
        p.callbacks[0](p.link, p.pending[0], cfg)
        #expect(driver.state == .ready && p.cancelled == [p.pending[0]])
        try driver.tick()
        try #require(p.frames.count == 2)
        let ack = reply(#"{"code":0}"#, seq: 2)
        p.callbacks[0](p.link, p.pending[0], ack)
        #expect(driver.metrics == nil)
        p.callbacks[1](p.link, p.pending[1], ack)
        #expect(driver.metrics != nil && p.cancelled == p.pending)
        try driver.tick(changed: true)
        try #require(p.frames.count == 3)
        p.actual = p.installs(instance: UUID())
        p.callbacks[2](p.link, p.pending[2], reply(#"{"code":0}"#, seq: 3))
        p.actual = p.installs()
        try driver.tick(changed: true)
        #expect(driver.state == .stopped && driver.metrics == nil && p.frames.count == 3)
        #expect(p.pending == p.cancelled && channel.connection == nil)
    }

    @Test func hostGrantReplacementOrExplicitCancellationIsFinal() throws {
        for revoke in [true, false] {
            let p = TestDashboardProvider()
            let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
            let id = UUID(), grant = p.foreground
            try channel.exchange(DashboardWire.query(sequence: 1), connection: p.link, transaction: id) { _, _ in
                Issue.record("Late callback accepted")
            }
            if revoke { channel.invalidate() } else { p.foreground = UUID() }
            p.callbacks[0](p.link, id, try configuration(quoted: false))
            p.foreground = grant
            channel.invalidate()
            #expect(channel.connection == nil && p.cancelled == [id])
        }
    }

    @Test func hostDoesNotDeliverAnInlineCallbackIfSubmissionWasRejected() throws {
        for accept in [false, true] {
            let p = TestDashboardProvider()
            let channel = try #require(BoundDashboardChannel(p, backgroundSensorOnly: false))
            let id = UUID()
            p.inline = try configuration(quoted: false)
            p.accept = accept
            var delivered = 0
            do {
                try channel.exchange(DashboardWire.query(sequence: 1), connection: p.link, transaction: id) { _, _ in
                    delivered += 1
                }
                #expect(accept)
            } catch { #expect(!accept) }
            #expect(delivered == (accept ? 1 : 0))
            channel.invalidate()
            #expect(p.cancelled == [id])
        }
    }

    @Test func observeOnlyExactConfigurationRequests() throws {
        let observer = DashboardObservation(), link = UUID()
        let read = try DashboardWire.query(sequence: .max)
        #expect(try DashboardWire.configurationSequence(read) == .max)
        #expect(observer.begin(request: read, connection: link, allowed: false) == nil)
        let requests: [Object] = [
            ["cmd": "widget_install"], ["cmd": "dashboard_update"], ["cmd": "cheater_cards_v2"],
            ["cmd": "dashboard_config", "payload": ["version": 1, "value": 1]],
            ["cmd": "dashboard_config", "payload": ["version": 1, "value": false] as Object],
            ["cmd": "dashboard_config", "payload": ["version": 1, "value": 0, "data": 1]],
            ["cmd": "dashboard_config", "payload": ["version": 1, "value": 0], "extra": 1]
        ]
        for object in requests {
            let bytes = try DashboardBridge.frame(object, sequence: 1)
            #expect(observer.begin(request: bytes, connection: link, allowed: true) == nil)
        }
        let response = try configuration(quoted: true)
        #expect(observer.begin(request: response, connection: link, allowed: true) == nil)
        #expect(observer.begin(request: read, connection: link, allowed: true) != nil)
    }

    @Test func observationMinimizesAndConsumesHostResponses() throws {
        let observer = DashboardObservation(), link = UUID()
        let request = try DashboardWire.query(sequence: 1)
        for quoted in [true, false] {
            for ordinary in [true, false] {
                let id = try #require(observer.begin(request: request, connection: link, allowed: true))
                #expect(observer.begin(request: request, connection: link, allowed: true) == nil)
                let response = try configuration(quoted: quoted, ordinary: ordinary)
                let result = observer.finish(id, connection: link, reply: response, allowed: true)
                let expected = ordinary ? ["status": "not-advertised"] :
                    ["status": "advertised", "rows": "1", "agent": "absent", "scada": "matched"]
                #expect(result == expected)
                #expect(observer.finish(id, connection: link, reply: response, allowed: true) == nil)
            }
        }
        let privateRow = ["id": "2", "type": "todo", "name": "private", "extras": "no-export"]
        let agent = ["id": "turbo_ui_card_c586_aa", "type": "a2ui", "name": "FPS-Agent工作台"]
        let config: Object = ["widgets_v2": [privateRow, agent], "cheater_cards_v2": "1"]
        let body: Object = ["cmd": "dashboard_config", "payload": ["value": 0, "version": 1, "data": config] as Object]
        let response = reply(String(decoding: try DashboardBridge.json(body), as: UTF8.self))
        let id = try #require(observer.begin(request: request, connection: link, allowed: true))
        #expect(observer.finish(id, connection: link, reply: response, allowed: true) ==
                ["status": "advertised", "rows": "2", "agent": "unconfirmed", "scada": "absent"])
    }

    @Test func observationRefusesExpiredReplacedAndCancelledTransactions() throws {
        var now: UInt64 = 100
        let observer = DashboardObservation(clock: { now })
        let first = UUID(), next = UUID()
        let request = try DashboardWire.query(sequence: 1), valid = try configuration(quoted: false)
        let old = try #require(observer.begin(request: request, connection: first, allowed: true))
        let current = try #require(observer.begin(request: request, connection: next, allowed: true))
        observer.cancel(old)
        #expect(observer.finish(old, connection: first, reply: valid, allowed: true) == nil)
        now += 5999
        #expect(observer.finish(current, connection: next, reply: valid, allowed: true)?["status"] == "advertised")
        for reason in 0..<7 {
            let token = try #require(observer.begin(request: request, connection: next, allowed: true))
            switch reason {
            case 0: observer.cancel(token)
            case 1: observer.invalidate()
            case 2: now += 6000
            case 3: now -= 1
            default: break
            }
            var frame = valid
            if reason == 4 { frame[3] = 2 }
            let result = observer.finish(token, connection: reason == 5 ? first : next, reply: frame, allowed: reason != 6)
            if reason == 2 || reason == 3 { #expect(result == ["status": "timed-out"]) }
            else if reason == 4 { #expect(result == ["status": "invalid"]) }
            else { #expect(result == nil) }
            #expect(observer.finish(token, connection: next, reply: valid, allowed: true) == nil)
        }
    }

    @Test func diagnosticWireQueryWithoutOwnershipCannotEnableSending() throws {
        for quoted in [true, false] {
            for ordinary in [true, false] {
                let channel = LabChannel()
                channel.ownership = nil
                channel.immediate = try configuration(quoted: quoted, ordinary: ordinary)
                let driver = DashboardDriver(allowed: { true }, sample: {
                    Issue.record("No data in diagnostic mode")
                    return (AATimeline(status: .idle), AAAccount(), false, nil)
                })
                let adapter = DashboardWireTransport(channel)
                try driver.inspectOnce(on: adapter)
                try driver.tick(changed: true)
                let expected: DashboardSession.Inspection = ordinary ? .notAdvertised :
                    .advertised(rows: 1, installed: [.scada], missingLayout: [])
                #expect(driver.inspection == expected && driver.state == .stopped)
                let read = try DashboardWire.query(sequence: 1)
                #expect(channel.frames == [read] && channel.cancelled == channel.ids)
                if !ordinary {
                    channel.immediate = nil
                    try driver.start(on: adapter, reserveMS: 0)
                    let link = try #require(channel.connection)
                    let response = try configuration(quoted: quoted)
                    var second = response
                    second[3] = 2
                    channel.callbacks[1](link, second)
                    try driver.tick(changed: true)
                    #expect(driver.inspection == nil && driver.state == .invalid && channel.frames.count == 2)
                }
            }
        }
    }

    @Test func matchedReplyDistinguishesMetadataFromSequenceFailure() throws {
        let channel = LabChannel()
        let driver = DashboardDriver(allowed: { true }, sample: {
            Issue.record("No samples during inspection")
            return (AATimeline(status: .idle), AAAccount(), false, nil)
        })
        let adapter = DashboardWireTransport(channel)
        let raw = #"{"cmd":"dashboard_config","payload":{"data":{"widgets":[2],"private":"not-logged"}}}"#
        let passive = reply(raw, seq: 0)
        let shape = try #require(DashboardWire.observedConfiguration(passive))
        #expect(shape.report == ["code": 1, "version": 1, "value": 1, "payload": 1,
                                 "data": 1, "flag": 0, "widgets": 1, "rows": 0])
        #expect(throws: DashboardBridge.Invalid.self) { try DashboardWire.reply(passive) }
        #expect(DashboardWire.observedConfiguration(reply(#"{"cmd":"other"}"#)) == nil)
        #expect(DashboardWire.observedConfiguration(reply(#"{"cmd":"dashboard_config","cmd":"dashboard_config"}"#)) == nil)
        channel.immediate = reply(raw, seq: 2)
        try driver.inspectOnce(on: adapter)
        #expect(driver.inspection == nil && driver.inspectionFailure == nil)
        let id = try #require(channel.connection)
        channel.callbacks[0](id, reply(raw))
        #expect(driver.inspection == .invalid && driver.inspectionFailure == "version 缺失、value 缺失")
        #expect(driver.state == .stopped && channel.frames.count == 1)
        driver.stop()
        #expect(driver.inspectionFailure == nil)
        channel.immediate = reply(#"{"cmd":"dashboard_config","code":false,"payload":{"version":"1","value":0,"data":{}}}"#, seq: 2)
        try driver.inspectOnce(on: adapter)
        #expect(driver.inspection == .invalid && driver.inspectionFailure == "code 不符、version 是字符串")
        channel.immediate = reply(raw, seq: 3)
        try driver.start(on: adapter, reserveMS: 0)
        #expect(driver.state == .invalid && driver.inspection == nil && driver.inspectionFailure == nil)
    }

    @Test func unversionedStockReplyIsInspectionOnly() throws {
        let stock: Object = ["widgets": [2]]
        let quoted = String(decoding: try DashboardBridge.json(stock), as: UTF8.self)
        let cases: [(Object, Any?, Bool)] = [
            (["value": 0, "data": stock], nil, true),
            (["value": 0, "data": quoted], nil, true),
            (["value": 0, "data": stock, "version": NSNull()], nil, false),
            (["value": 0, "data": stock, "version": "1"], nil, false),
            (["value": 0, "data": stock, "version": 2], nil, false),
            (["value": false, "data": stock], nil, false),
            (["value": 0, "data": stock], 3, false),
            (["value": 0, "data": ["widgets": "2"]], nil, false),
            (["value": 0, "data": ["widgets": [2], "widgets_v2": []]], nil, false),
            (["value": 0, "data": ["widgets": [2], "cheater_cards_v2": "1"] as Object], nil, false)
        ]
        for (payload, code, ordinary) in cases {
            var body: Object = ["cmd": "dashboard_config", "payload": payload]
            body["code"] = code
            let json = String(decoding: try DashboardBridge.json(body), as: UTF8.self)
            let channel = LabChannel()
            let transport = DashboardWireTransport(channel)
            let driver = DashboardDriver(allowed: { true }, sample: {
                Issue.record("An unversioned reply cannot grant publication")
                return (AATimeline(status: .idle), AAAccount(), false, nil)
            })
            channel.immediate = reply(json)
            try driver.inspectOnce(on: transport)
            #expect(driver.inspection == (ordinary ? .notAdvertised : .invalid))
            #expect(driver.state == .stopped && channel.frames.count == 1)
            channel.immediate = reply(json, seq: 2)
            try driver.start(on: transport, reserveMS: 0)
            try driver.tick(changed: true)
            #expect(driver.state == .invalid && channel.frames.count == 2)
        }
    }

    @Test func malformedNestedDataIsObservedOnlyAsMissing() throws {
        let frame = reply(#"{"cmd":"dashboard_config","payload":{"data":"{bad"}}"#)
        #expect(DashboardWire.observedConfiguration(frame)?.hasData == false)
        #expect(throws: (any Error).self) { try DashboardWire.reply(frame) }
    }

    @Test func diagnosticRejectsInvalidVersionOrMalformedRegistry() throws {
        let cases: [(String, DashboardSession.Inspection)] = [
            (#"{"cheater_cards_v2":1,"widgets_v2":[]}"#, .unsupportedVersion),
            (#"{"cheater_cards_v2":"1"}"#, .invalid),
            (#"{"cheater_cards_v2":"1","widgets_v2":[{}]}"#, .invalid),
            (#"{"cheater_cards_v2":"1","widgets_v2":[]}"#, .advertised(rows: 0, installed: [], missingLayout: []))
        ]
        for (config, expected) in cases {
            let channel = LabChannel()
            channel.immediate = reply(#"{"cmd":"dashboard_config","payload":{"value":0,"version":1,"data":"# + config + "}}")
            let driver = DashboardDriver(allowed: { true }, sample: {
                Issue.record("Diagnostic attempts cannot sample")
                return (AATimeline(status: .idle), AAAccount(), false, nil)
            })
            try driver.inspectOnce(on: DashboardWireTransport(channel))
            #expect(driver.inspection == expected && driver.state == .stopped && channel.frames.count == 1)
        }
    }

    @Test func wireRefusesPriorConnectionAndSameNameReinstall() throws {
        let channel = LabChannel()
        let adapter = DashboardWireTransport(channel)
        let driver = DashboardDriver(allowed: { true }, sample: {
            Issue.record("Invalid installation must not be sampled")
            return (AATimeline(status: .idle), AAAccount(), false, nil)
        })
        let old = try #require(channel.connection)
        channel.connection = UUID()
        try driver.start(on: adapter, reserveMS: 0)
        #expect(driver.state == .stopped && channel.frames.isEmpty)
        channel.connection = old
        try driver.start(on: adapter, reserveMS: 0)
        let card = DashboardOwnership.Installation(device: UUID(), card: .scada, instance: UUID())
        channel.ownership = DashboardOwnership(device: card.device, connection: old, approved: [card],
            observed: [.init(connection: old, installation: card)])
        channel.callbacks[0](old, try configuration(quoted: false))
        try driver.tick()
        #expect(driver.state == .stopped && channel.frames.count == 1 && channel.cancelled == channel.ids)
    }

    @Test func fixedQueryAndResponseVectors() throws {
        let expected = Data([8, 1, 16, 18, 26, 60]) +
            Data(#"{"cmd":"dashboard_config","payload":{"value":0,"version":1}}"#.utf8) + Data([40, 224, 57, 48, 1])
        #expect(try DashboardWire.query(sequence: 7392) == expected)
        #expect(throws: DashboardBridge.Invalid.self) { try DashboardWire.query(sequence: 0) }
        let ack = Data([8, 1, 16, 19, 26, 10]) + Data(#"{"code":0}"#.utf8) + Data([40, 255, 255, 255, 255, 15, 48, 2])
        let decoded = try DashboardWire.reply(ack)
        #expect(decoded.sequence == .max && matches(decoded.body["code"], 0))
        for end in 0..<ack.count {
            #expect(throws: (any Error).self) { try DashboardWire.reply(ack.prefix(end)) }
        }
        for invalid in [expected, ack + Data([8, 1]), ack + Data([34, 1, 99]), ack + Data([56, 0]),
                        reply("{}", seq: 0), Data(repeating: 1, count: 8193), Data([26, 255, 255, 255, 255, 16]),
                        reply(#"{"code":0,"c\u006fde":1}"#),
                        reply(#"{"code":0,"code":1}"#), reply("[]"), reply("{invalid}")] {
            #expect(throws: (any Error).self) { try DashboardWire.reply(invalid) }
        }
    }

    @Test func sameNameWithoutMatchingLayoutDoesNotReleaseData() throws {
        for layout: Any? in [nil, "", "agent-1", "scada-2", 1, true] {
            let channel = LabChannel()
            let adapter = DashboardWireTransport(channel)
            let driver = DashboardDriver(allowed: { true }, sample: {
                Issue.record("Unknown template must not be sampled")
                return (AATimeline(status: .idle), AAAccount(), false, nil)
            })
            var row: Object = ["id": "turbo_ui_card_c586_scada", "name": "FPS-SCADA", "type": "a2ui"]
            row["cheater_layout"] = layout
            let config: Object = ["cheater_cards_v2": "1", "widgets_v2": [row]]
            let payload: Object = ["value": 0, "version": 1, "data": config]
            let body: Object = ["cmd": "dashboard_config", "payload": payload]
            channel.immediate = reply(String(decoding: try DashboardBridge.json(body), as: UTF8.self))
            try driver.start(on: adapter, reserveMS: 0)
            try driver.tick(changed: true)
            let expected: DashboardSession.State = layout == nil ? .awaitingLayout : .invalid
            #expect(driver.state == expected && channel.frames.count == 1 && channel.ids == channel.cancelled)
        }
    }

    @Test func wireToDriverBothConfigShapes() throws {
        for quoted in [false, true] {
            let channel = LabChannel()
            let link = try #require(channel.connection)
            let adapter = DashboardWireTransport(channel)
            var samples = 0
            let driver = DashboardDriver(allowed: { true }, sample: {
                samples += 1
                return (AATimeline(status: .idle), AAAccount(), false, nil)
            })
            try driver.start(on: adapter, reserveMS: 0)
            let request = try DashboardWire.query(sequence: 1)
            #expect(channel.frames == [request])
            let valid = try configuration(quoted: quoted)
            channel.callbacks[0](UUID(), valid)
            channel.callbacks[0](link, reply("{}", seq: 4))
            channel.callbacks[0](link, valid.dropLast())
            #expect(driver.state == .querying && channel.cancelled.isEmpty)
            channel.callbacks[0](link, valid)
            #expect(driver.state == .ready && samples == 0)
            try driver.tick()
            #expect(channel.frames.count == 2 && samples == 1)
            let update = try DashboardBridge.update(DualCardExchange.empty, nowMS: 1800000000000)
            let expected = try DashboardBridge.frame(update, sequence: 2)
            #expect(channel.frames[1] == expected)
            let ack = reply(#"{"code":0}"#, seq: 2)
            channel.callbacks[0](link, ack)
            channel.callbacks[1](link, reply(#"{"code":0}"#, seq: 1))
            #expect(driver.metrics == nil)
            channel.callbacks[1](link, ack)
            #expect(driver.metrics != nil && channel.ids == channel.cancelled)
            channel.callbacks[1](link, reply(#"{"code":1}"#, seq: 2))
            #expect(driver.state == .ready)
            driver.stop()
        }
    }

    @Test func ordinaryFirmwareAndTransportFailure() throws {
        let channel = LabChannel()
        let adapter = DashboardWireTransport(channel)
        let driver = DashboardDriver(allowed: { true }, sample: {
            Issue.record("Unsupported devices must not sample")
            return (AATimeline(status: .idle), AAAccount(), false, nil)
        })
        channel.immediate = try configuration(quoted: true, ordinary: true)
        try driver.start(on: adapter, reserveMS: 0)
        try driver.tick(changed: true)
        #expect(driver.state == .unsupported && channel.frames.count == 1 && channel.cancelled == channel.ids)
        channel.fail = true
        #expect(throws: DashboardBridge.Invalid.self) { try driver.start(on: adapter, reserveMS: 0) }
        #expect(driver.state == .stopped && channel.cancelled == channel.ids)
    }

    @Test func staleRejectionCannotClearReplacement() throws {
        let channel = LabChannel()
        let adapter = DashboardWireTransport(channel)
        let link = try #require(channel.connection)
        var session = DashboardSession()
        let pending = session.beginRead(connection: link, at: 0, date: Date(), uptime: 0)
        let read = try #require(pending)
        var count = 0
        try adapter.readConfiguration(read) { _, _, _ in Issue.record("Rejected") }
        channel.rejections[0]()
        try adapter.readConfiguration(read) { _, _, _ in count += 1 }
        channel.rejections[0]()
        channel.callbacks[1](link, try configuration(quoted: false))
        #expect(count == 1 && channel.cancelled == [channel.ids[1]])
    }

    @Test func cancelledReadCannotCompleteAnotherExchange() throws {
        let channel = LabChannel()
        let adapter = DashboardWireTransport(channel)
        let old = try #require(channel.connection)
        var session = DashboardSession()
        let pending = session.beginRead(connection: old, at: 0, date: Date(), uptime: 0)
        let read = try #require(pending)
        var count = 0
        try adapter.readConfiguration(read) { _, _, _ in count += 1 }
        adapter.cancelPending()
        try adapter.readConfiguration(read) { _, _, _ in count += 1 }
        let valid = try configuration(quoted: false)
        channel.callbacks[0](old, valid)
        channel.connection = UUID()
        channel.callbacks[1](old, valid)
        #expect(count == 0)
        adapter.cancelPending()
        #expect(channel.cancelled == channel.ids)
    }
}
