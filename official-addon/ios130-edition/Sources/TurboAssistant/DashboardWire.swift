import Foundation

/// Codec for the Turbo dashboard envelope. The channel supplies an authenticated,
/// exclusive launcher transaction. This code does not open or discover a BLE link.
enum DashboardWire {
    struct Reply {
        let sequence: UInt32
        let body: Object
    }

    static func query(sequence: UInt32) throws -> Data {
        try DashboardBridge.frame(["cmd": "dashboard_config", "payload": ["version": 1, "value": 0]],
                                  sequence: sequence)
    }

    static func requestSequence(_ frame: Data) throws -> UInt32 {
        try decode(frame, type: 18, mode: 1).sequence
    }

    static func configurationSequence(_ frame: Data) throws -> UInt32 {
        let message = try decode(frame, type: 18, mode: 1)
        guard message.body.count == 2, message.body["cmd"] as? String == "dashboard_config",
              let payload = message.body["payload"] as? Object, payload.count == 2,
              matches(payload["version"], 1), matches(payload["value"], 0) else {
            throw DashboardBridge.Invalid.frame
        }
        return message.sequence
    }

    static func reply(_ frame: Data) throws -> Reply {
        try decode(frame, type: 19, mode: 2)
    }

    // A capability reply distinguishes stock T10813 from the R3 family, not an exact ZIP.
    static func recoveryReply(_ frame: Data, expected: UInt32) -> Int {
        guard expected != 0, let reply = try? reply(frame), reply.sequence == expected else { return 0 }
        var session = DashboardSession()
        let connection = UUID()
        guard let request = session.beginRead(connection: connection, sequence: expected, at: 0,
                                              date: Date(), uptime: 0),
              case .advertised? = session.inspectConfig(reply.body, request: request, connection: connection,
                                                        sequence: expected, at: 0) else { return -1 }
        return 1
    }

    /// Passive diagnostics may observe sequence zero. Never return a frame or a receipt.
    static func observedConfiguration(_ frame: Data) -> DashboardSession.ConfigShape? {
        guard let reply = try? decode(frame, type: 19, mode: 2, observationOnly: true),
              reply.body["cmd"] as? String == "dashboard_config" else { return nil }
        return DashboardSession.ConfigShape(reply.body)
    }

    private static func decode(_ frame: Data, type: UInt32, mode: UInt32, observationOnly: Bool = false) throws -> Reply {
        guard frame.count <= 8192 else { throw DashboardBridge.Invalid.frame }
        let bytes = Array(frame)
        var cursor = 0
        func number() throws -> UInt32 {
            var value: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard cursor < bytes.count else { throw DashboardBridge.Invalid.frame }
                let byte = bytes[cursor]
                cursor += 1
                guard shift != 28 || byte <= 15 else { throw DashboardBridge.Invalid.frame }
                value |= UInt32(byte & 127) << shift
                if byte < 128 { return value }
            }
            throw DashboardBridge.Invalid.frame
        }

        var seen = Set<UInt32>()
        var sequence: UInt32 = 0
        var json: Data?
        while cursor < bytes.count {
            let key = try number()
            guard seen.insert(key).inserted else { throw DashboardBridge.Invalid.frame }
            switch key {
            case 8: guard try number() == 1 else { throw DashboardBridge.Invalid.frame }
            case 16: guard try number() == type else { throw DashboardBridge.Invalid.frame }
            case 26:
                let size = Int(try number())
                guard size > 0, size <= bytes.count - cursor else { throw DashboardBridge.Invalid.frame }
                json = Data(bytes[cursor..<(cursor + size)])
                cursor += size
            case 34: guard try number() == 0 else { throw DashboardBridge.Invalid.frame }
            case 40: sequence = try number()
            case 48: guard try number() == mode else { throw DashboardBridge.Invalid.frame }
            default: throw DashboardBridge.Invalid.frame
            }
        }
        guard seen.isSuperset(of: [8, 16, 26, 40, 48]), observationOnly || sequence != 0, let json else {
            throw DashboardBridge.Invalid.frame
        }
        var body = try object(json)
        if body["cmd"] as? String == "dashboard_config", var payload = body["payload"] as? Object,
           let nested = payload["data"] as? String {
            if observationOnly { payload["data"] = try? object(Data(nested.utf8)) }
            else { payload["data"] = try object(Data(nested.utf8)) }
            body["payload"] = payload
        }
        return Reply(sequence: sequence, body: body)
    }

    // Foundation collapses duplicate keys before callers can check success and ownership.
    // Check key uniqueness (including escaped spellings) and nesting before decoding.
    private static func object(_ data: Data) throws -> Object {
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else {
            throw DashboardBridge.Invalid.frame
        }
        let bytes = Array(data)
        var keys = [Set<String>]()
        var i = 0
        while i < bytes.count {
            let token = bytes[i]
            i += 1
            switch token {
            case 123, 91:
                guard keys.count < 16 else { throw DashboardBridge.Invalid.frame }
                keys.append([])
            case 125, 93:
                guard keys.popLast() != nil else { throw DashboardBridge.Invalid.frame }
            case 34:
                let start = i - 1
                while i < bytes.count && bytes[i] != 34 {
                    i += bytes[i] == 92 ? 2 : 1
                }
                guard i < bytes.count else { throw DashboardBridge.Invalid.frame }
                i += 1
                let end = i
                while i < bytes.count && [9, 10, 13, 32].contains(bytes[i]) { i += 1 }
                if i < bytes.count && bytes[i] == 58 {
                    let key = try JSONDecoder().decode(String.self, from: Data(bytes[start..<end]))
                    guard !keys.isEmpty, keys[keys.count - 1].insert(key).inserted else {
                        throw DashboardBridge.Invalid.frame
                    }
                }
            default: break
            }
        }
        return try jsonObject(data)
    }
}

/// One endpoint per verified connection. Only the host can supply packet delivery,
/// template ownership and matching connection identity. Cancel only the indicated exchange.
@MainActor protocol DashboardChannel: AnyObject {
    var connection: UUID? { get }
    var updating: Bool { get }
    var ownership: DashboardOwnership? { get }
    func exchange(_ data: Data, connection: UUID, transaction: UUID,
                  onReject: @escaping @MainActor () -> Void,
                  receive: @escaping @MainActor (UUID, Data) -> Void) throws
    func cancel(_ transaction: UUID)
}

@MainActor final class DashboardWireTransport: DashboardScopedTransport {
    private let channel: DashboardChannel
    private var pending: (transaction: UUID, query: UUID)?
    var connection: UUID? { channel.connection }
    var updating: Bool { channel.updating }
    var ownership: DashboardOwnership? { channel.ownership }

    init(_ channel: DashboardChannel) { self.channel = channel }

    deinit {
        if let pending { dashboardCleanup { [channel] in channel.cancel(pending.transaction) } }
    }

    func cancelPending(for query: UUID) {
        if pending?.query == query { cancelPending() }
    }

    func cancelPending() {
        guard let pending else { return }
        self.pending = nil
        channel.cancel(pending.transaction)
    }

    func readConfiguration(_ request: DashboardSession.ReadRequest,
                           completion: @escaping @MainActor (UUID, UInt32, Object) -> Void) throws {
        try send(DashboardWire.query(sequence: request.sequence), request.connection, request.sequence,
                 query: request.token, completion)
    }

    func sendUpdate(_ packet: DashboardSession.Packet, on connection: UUID,
                    completion: @escaping @MainActor (UUID, UInt32, Object) -> Void) throws {
        try send(packet.bytes, connection, packet.sequence, query: packet.query, completion)
    }

    private func send(_ data: Data, _ link: UUID, _ sequence: UInt32, query: UUID,
                      _ completion: @escaping @MainActor (UUID, UInt32, Object) -> Void) throws {
        guard pending == nil, connection == link, !updating else { throw DashboardBridge.Invalid.frame }
        let transaction = UUID()
        pending = (transaction, query)
        do {
            try channel.exchange(data, connection: link, transaction: transaction, onReject: { [weak self] in
                guard let self, self.pending?.transaction == transaction else { return }
                self.pending = nil
            }) { [weak self] source, bytes in
                guard let self, self.pending?.transaction == transaction, source == link, self.connection == link,
                      !self.updating, let reply = try? DashboardWire.reply(bytes), reply.sequence == sequence
                else { return }
                self.cancelPending()
                completion(source, sequence, reply.body)
            }
        } catch {
            if pending?.transaction == transaction { cancelPending() }
            throw error
        }
    }
}
