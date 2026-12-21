import Foundation
import Combine
import CryptoKit
import Network

/// Single-use challenge and one signed snapshot per connection. Never send the pairing code.
struct DualCardExchange {
    static let empty = "C586/1|0|none|0|0|0"
    static let denied = "C586E\n"
    static let requestSize = 104 // C586Q| + 32 hex + | + 64 hex + LF
    static func randomHex() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &random)) }.joined()
    }

    let nonce: String
    private let key: SymmetricKey
    var greeting: String { "C586N|\(nonce)\n" }

    init(code: String, nonce: String = randomHex()) {
        key = SymmetricKey(data: Data(code.utf8))
        self.nonce = nonce
    }

    func reply(to query: Data, snapshot: () -> DualCardSnapshot?) -> String {
        guard query.count == Self.requestSize, query.last == 10,
              let line = String(data: query.dropLast(), encoding: .ascii) else { return Self.denied }
        let parts = line.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "C586Q", parts[1].count == 32, parts[2].count == 64,
              parts[1].allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              parts[2].allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return Self.denied }
        let challenge = "\(nonce)|\(parts[1])"
        let tag = parts[2].indices.enumerated().compactMap { offset, index -> UInt8? in
            guard offset.isMultiple(of: 2) else { return nil }
            return UInt8(parts[2][index...].prefix(2), radix: 16)
        }
        guard HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: Data("Q|\(challenge)".utf8), using: key)
            else { return Self.denied }
        let raw = snapshot()?.text ?? Self.empty
        let mac = HMAC<SHA256>.authenticationCode(for: Data("R|\(challenge)|\(raw)".utf8), using: key)
        return "C586R|" + mac.map { String(format: "%02x", $0) }.joined() + "|\(raw)\n"
    }
}

/// Main queue owns the listener, short-lived clients and foreground-only snapshot provider.
@MainActor final class DualCardSync: ObservableObject {
    @Published private(set) var code: String?
    @Published private(set) var state = "未开启"
    @Published private(set) var lastSent: Date?
    private var tls: DualCardTLS?
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private let snapshot: () -> DualCardSnapshot?
    private let port: NWEndpoint.Port
    private(set) var boundPort: UInt16?

    init(port: NWEndpoint.Port = 8443, snapshot: @escaping () -> DualCardSnapshot?) {
        self.port = port
        self.snapshot = snapshot
    }

    func enable() {
        guard code == nil else { return }
        do { tls = try DualCardTLS() } catch { failed(); return }
        code = DualCardExchange.randomHex()
        resume()
    }

    var pairing: String? {
        guard let code, let tls else { return nil }
        return "C586T1|\(code)|\(tls.root.base64EncodedString())"
    }

    func resume() {
        guard code != nil, let tls, listener == nil else { return }
        let params = tls.parameters()
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        params.allowLocalEndpointReuse = true
        state = "正在开启"
        do {
            let server = try NWListener(using: params)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] status in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server else { return }
                    switch status {
                    case .ready:
                        self.boundPort = server.port?.rawValue
                        self.state = "本机同步已开启，等待双栏连接"
                    case .failed: self.failed()
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server, let code = self.code,
                          self.clients.count < 4, case .hostPort(.ipv4(.loopback), _) = connection.endpoint
                        else { connection.cancel(); return }
                    self.accept(connection, exchange: DualCardExchange(code: code))
                }
            }
            server.start(queue: .main)
        } catch { failed() }
    }

    private func failed() {
        disable()
        state = "本机服务启动失败，请重新开启"
    }

    func suspend() {
        listener?.cancel()
        listener = nil
        boundPort = nil
        for client in clients.values { client.cancel() }
        clients.removeAll()
        lastSent = nil
        if code != nil { state = "已暂停" }
    }

    func disable() {
        suspend()
        code = nil
        tls = nil
        state = "未开启"
    }

    private func finish(_ client: NWConnection) {
        clients.removeValue(forKey: ObjectIdentifier(client))?.cancel()
    }

    private func accept(_ client: NWConnection, exchange: DualCardExchange) {
        let id = ObjectIdentifier(client)
        clients[id] = client
        client.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak client] in
            if let client { self?.finish(client) }
        }
        client.send(content: Data(exchange.greeting.utf8), completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                if error != nil { self?.finish(client) }
            }
        })
        let count = DualCardExchange.requestSize
        client.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, self.clients[id] === client else { return }
                guard let data, error == nil else { self.finish(client); return }
                let reply = exchange.reply(to: data, snapshot: self.snapshot)
                client.send(content: Data(reply.utf8), contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { [weak self] error in
                    MainActor.assumeIsolated {
                        guard let self, self.clients[id] === client else { return }
                        if error == nil, reply != DualCardExchange.denied {
                            self.state = "本机已响应"
                            self.lastSent = Date()
                        }
                        self.finish(client)
                    }
                })
            }
        }
    }
}
