import Foundation
import Combine
import CryptoKit
import Network

/// One foreground-only, synthetic two-sample grant. A phone receipt never implies a lens update.
@MainActor final class R3WriteProbe: ObservableObject {
    @Published private(set) var pairing: String?
    @Published private(set) var state = "未授权"
    @Published private(set) var accepted = 0
    @Published private(set) var lastCompleted: Date?
    private var grant: Grant?
    #if R3_RELAY_TEST
    // Local integration build only. Exposes just the two validated synthetic samples.
    var observeFixture: ((String) -> Void)?
    #endif
    private let allowed: () -> Bool

    init(allowed: @escaping () -> Bool) { self.allowed = allowed }

    func enable() {
        revoke()
        guard allowed() else { state = "请在解锁的 586 研究版前台开启"; return }
        do {
            let current = try Grant()
            grant = current
            #if R3_RELAY_TEST
            current.observeFixture = observeFixture
            #endif
            accepted = 0
            state = "正在开启"
            current.ready = { [weak self] text in
                self?.pairing = text
                self?.state = "等待两条测试数据"
            }
            current.received = { [weak self] count in
                self?.accepted = count
                if count == 2 { self?.lastCompleted = Date() }
                self?.state = count == 2 ? "手机已接收 2/2，未发送至眼镜" : "手机已接收 1/2"
            }
            current.closed = { [weak self] reason in
                self?.pairing = nil
                self?.grant = nil
                if let reason { self?.state = reason }
            }
            current.start(allowed: allowed)
        } catch { state = "无法开启写入测试" }
    }

    func clearReceipt() {
        lastCompleted = nil
        if !running && accepted == 2 {
            accepted = 0
            state = "未授权"
        }
    }

    func revoke() { grant?.stop("授权已撤销") }
    var running: Bool { grant != nil }
}

@MainActor private final class Grant {
    var ready: ((String) -> Void)?
    var received: ((Int) -> Void)?
    var closed: ((String?) -> Void)?
    private var deadline = ContinuousClock.now
    private var allowed: () -> Bool = { false }
    private let tls: DualCardTLS
    private let listener: NWListener
    private let key = DualCardExchange.randomHex()
    private var clients = [ObjectIdentifier: NWConnection]()
    private var latest: Int64 = 0
    #if R3_RELAY_TEST
    // Local integration build only. Exposes just the two validated synthetic samples.
    var observeFixture: ((String) -> Void)?
    #endif
    private var accepted = 0
    private var stopped = false

    init() throws {
        tls = try DualCardTLS()
        let parameters = tls.parameters()
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(allowed: @escaping () -> Bool) {
        self.allowed = allowed
        deadline = .now.advanced(by: .seconds(60))
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.stop("授权已过期") }
        listener.newConnectionHandler = { [weak self] client in
            MainActor.assumeIsolated {
                guard let self, !self.stopped, self.clients.count < 4,
                      case .hostPort(.ipv4(.loopback), _) = client.endpoint else { client.cancel(); return }
                self.begin(client)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !self.stopped else { return }
                if case .failed = state { self.stop("本机服务不可用"); return }
                if case .ready = state, let port = self.listener.port?.rawValue, port > 0 {
                    self.ready?(["C586W1", String(port), self.key, self.tls.root.base64EncodedString()].joined(separator: "|"))
                }
            }
        }
        listener.start(queue: .main)
    }

    func stop(_ reason: String?) {
        guard !stopped else { return }
        stopped = true
        listener.cancel()
        for client in clients.values { client.cancel() }
        clients.removeAll()
        closed?(reason)
    }

    private func close(_ client: NWConnection) {
        clients.removeValue(forKey: ObjectIdentifier(client))?.cancel()
    }

    private func begin(_ client: NWConnection) {
        clients[ObjectIdentifier(client)] = client
        let nonce = DualCardExchange.randomHex()
        client.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak client] in
            if let client { self?.close(client) }
        }
        client.send(content: Data((nonce + "\n").utf8), completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                if error == nil { self?.receive(client, nonce, Data()) } else { self?.close(client) }
            }
        })
    }

    private func receive(_ client: NWConnection, _ nonce: String, _ prefix: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 162 - prefix.count) { [weak self] data, _, end, error in
            MainActor.assumeIsolated {
                guard let self, self.clients[ObjectIdentifier(client)] != nil else { return }
                guard error == nil, let data, !data.isEmpty else { self.close(client); return }
                let line = prefix + data
                if !line.contains(10) && !end && line.count < 162 { self.receive(client, nonce, line); return }
                let reply = self.accept(line, nonce: nonce) ?? "DENIED"
                let complete = reply == "R3OK|2"
                client.send(content: Data((reply + "\n").utf8), completion: .contentProcessed { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.close(client)
                        if complete { self?.stop(nil) }
                    }
                })
            }
        }
    }

    private static func hexTag(_ text: Substring) -> Data? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var data = Data()
        for i in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(text.dropFirst(i).prefix(2), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    private func accept(_ data: Data, nonce: String) -> String? {
        guard !stopped, allowed(), ContinuousClock.now < deadline, accepted < 2, data.last == 10, !data.dropLast().contains(10),
              let line = String(data: data.dropLast(), encoding: .ascii),
              line.count > 65, line.dropFirst(64).first == "|" else { return nil }
        let raw = String(line.dropFirst(65))
        let signed = Data(("R3-WRITE|" + nonce + "|" + raw).utf8)
        guard let tag = Self.hexTag(line.prefix(64)),
              HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: signed, using: SymmetricKey(data: Data(key.utf8)))
        else { return nil }
        let fields = raw.split(separator: "|", omittingEmptySubsequences: false)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard fields.count == 6, fields[0] == "C586/1", fields[1] == fields[3],
              fields[1].count == 13, let at = Int64(fields[1]), String(at) == fields[1],
              at > latest, at <= now, now - at < 10000 else { return nil }
        let test = accepted == 0 ? ("running", "2571", "101920") : ("completed", "2603", "101870")
        guard fields[2] == test.0, fields[4] == test.1, fields[5] == test.2 else { return nil }
        latest = at
        accepted += 1
        received?(accepted)
        #if R3_RELAY_TEST
        observeFixture?(raw)
        #endif
        return "R3OK|" + String(accepted)
    }
}
