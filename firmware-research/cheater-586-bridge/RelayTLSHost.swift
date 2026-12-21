import Darwin
import Foundation

// In-memory fixture for the 586 wire adapter. No device or installation operations.
@MainActor private final class FixtureChannel: DashboardChannel {
    enum Mode: String { case dual, stock, single, wrongLayout, unowned, rejected, disconnected }
    let mode: Mode
    var connection: UUID? = UUID()
    let updating = false
    private(set) var ownership: DashboardOwnership?
    private(set) var updates = [Data]()
    private var active: UUID?
    private var sequence: UInt8 = 0

    init(_ mode: Mode) {
        self.mode = mode
        guard let connection, mode != .unowned else { return }
        let device = UUID()
        let cards = DashboardBridge.Card.allCases.filter { mode != .single || $0 == .scada }
        let records = cards.map { DashboardOwnership.Installation(device: device, card: $0, instance: UUID()) }
        ownership = DashboardOwnership(device: device, connection: connection, approved: Set(records),
            observed: records.map { .init(connection: connection, installation: $0) })
    }

    func exchange(_ data: Data, connection: UUID, transaction: UUID,
                  onReject: @escaping @MainActor () -> Void,
                  receive: @escaping @MainActor (UUID, Data) -> Void) throws {
        guard self.connection == connection, active == nil, sequence < 3 else { throw DashboardBridge.Invalid.frame }
        active = transaction
        sequence += 1
        let body: Object
        if sequence == 1 {
            guard data == (try DashboardWire.query(sequence: 1)) else { throw DashboardBridge.Invalid.frame }
            let cards = DashboardBridge.Card.allCases.filter { mode != .single || $0 == .scada }
            let rows = cards.map { ["id": $0.id, "type": "a2ui", "name": $0.name,
                                     "cheater_layout": mode == .wrongLayout ? "unknown" : $0.layout] }
            let config: Object = mode == .stock ? ["widgets": [2]] : ["cheater_cards_v2": "1", "widgets_v2": rows]
            body = ["cmd": "dashboard_config", "payload": ["data": config, "version": 1, "value": 0] as Object]
        } else {
            guard data.suffix(4) == Data([40, sequence, 48, 1]) else { throw DashboardBridge.Invalid.frame }
            updates.append(data)
            body = ["code": mode == .rejected ? 1 : 0]
        }
        let json = try DashboardBridge.json(body)
        let n = json.count
        guard n < 16384 else { throw DashboardBridge.Invalid.frame }
        let length: [UInt8] = n < 128 ? [UInt8(n)] : [UInt8(n % 128) | 128, UInt8(n / 128)]
        receive(connection, Data([8, 1, 16, 19, 26] + length) + json + Data([40, sequence, 48, 2]))
        guard active == nil else { throw DashboardBridge.Invalid.frame }
    }

    func cancel(_ transaction: UUID) {
        precondition(active == transaction)
        active = nil
    }
}

@MainActor final class RelayTLSHost {
    func run(mode name: String) async throws {
        var info = stat()
        guard fstat(STDOUT_FILENO, &info) == 0, [S_IFIFO, S_IFSOCK].contains(info.st_mode & S_IFMT),
              let mode = FixtureChannel.Mode(rawValue: name) else { throw DashboardBridge.Invalid.frame }
        let channel = FixtureChannel(mode)
        let driver = DashboardDriver(allowed: { true }, sample: { fatalError("Unexpected native account access") })
        try driver.start(on: DashboardWireTransport(channel), reserveMS: 0)
        let probe = R3WriteProbe(allowed: { true })
        defer { probe.revoke(); driver.stop() }
        var failed = false
        probe.observeFixture = { raw in
            if mode == .disconnected { channel.connection = nil }
            do { try driver.offerFixture(raw) } catch { failed = true }
        }
        probe.enable()
        for _ in 0..<250 where probe.running && probe.pairing == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard let pair = probe.pairing else { throw DashboardBridge.Invalid.frame }
        FileHandle.standardOutput.write(Data((pair + "\n").utf8))
        for _ in 0..<750 where probe.running { try await Task.sleep(for: .milliseconds(20)) }
        guard !failed, !probe.running, probe.pairing == nil, probe.accepted == 2, probe.lastCompleted != nil
        else { throw DashboardBridge.Invalid.frame }
        switch mode {
        case .dual:
            guard channel.updates.count == 2, driver.state == .ready, driver.metrics != nil else { throw DashboardBridge.Invalid.frame }
            for packet in channel.updates { print(packet.base64EncodedString()) }
        case .rejected:
            guard channel.updates.count == 1, driver.state == .rejected else { throw DashboardBridge.Invalid.frame }
        default:
            guard channel.updates.isEmpty else { throw DashboardBridge.Invalid.frame }
        }
    }
}
