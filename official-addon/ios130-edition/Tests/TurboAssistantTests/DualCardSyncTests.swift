import Foundation
import Testing
import CryptoKit
import Security
@testable import TurboAssistant

@Suite struct DualCardSyncTests {
    private let code = String(repeating: "a", count: 32)
    private let server = String(repeating: "b", count: 32)
    private let client = String(repeating: "c", count: 32)

    private func sign(_ message: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        return HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
            .map { String(format: "%02x", $0) }.joined()
    }

    @Test func authenticatedQueryBindsBothNoncesAndRawSnapshot() {
        let exchange = DualCardExchange(code: code, nonce: server)
        #expect(exchange.greeting == "C586N|\(server)\n")
        let pair = "\(server)|\(client)"
        let request = Data("C586Q|\(client)|\(sign("Q|" + pair))\n".utf8)
        #expect(request.count == DualCardExchange.requestSize)
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let answer = exchange.reply(to: request) {
            DualCardSnapshot(status: .running, lastRefresh: time, refreshFailed: false, activeMonitor: nil,
                             now: time.addingTimeInterval(1), uptime: 10)
        }
        let raw = "C586/1|1700000000000|running|0|0|0"
        #expect(answer == "C586R|\(sign("R|" + pair + "|" + raw))|\(raw)\n")
        let empty = DualCardExchange.empty
        let noSample = exchange.reply(to: request) { nil }
        #expect(noSample == "C586R|\(sign("R|" + pair + "|" + empty))|\(empty)\n")
    }

    @Test func replayWrongCodeAndMalformedRequestsNeverReadTheModels() {
        let query = "C586Q|\(client)|\(sign("Q|" + server + "|" + client))\n"
        var reads = 0
        func check(_ exchange: DualCardExchange, _ line: String) {
            let answer = exchange.reply(to: Data(line.utf8)) { reads += 1; return nil }
            #expect(answer == DualCardExchange.denied)
        }
        check(DualCardExchange(code: code, nonce: client), query)
        check(DualCardExchange(code: client, nonce: server), query)
        let exchange = DualCardExchange(code: code, nonce: server)
        for bad in [query.uppercased(), String(query.dropLast()), query + "x",
                    query.replacingOccurrences(of: client, with: server),
                    query.replacingOccurrences(of: "C586Q", with: "C586R")] { check(exchange, bad) }
        #expect(reads == 0)
    }

    @Test func temporaryAuthorityIsRestrictedToThisPairAndLoopback() throws {
        let tls = try DualCardTLS()
        let other = try DualCardTLS()
        let server = try #require(SecCertificateCreateWithData(nil, tls.leaf as CFData))
        func accepts(_ anchor: Data, host: String, date: Date = Date()) throws -> Bool {
            let ca = try #require(SecCertificateCreateWithData(nil, anchor as CFData))
            let policy = SecPolicyCreateSSL(true, host as CFString)
            var value: SecTrust?
            guard SecTrustCreateWithCertificates(server, policy, &value) == errSecSuccess, let trust = value,
                  SecTrustSetAnchorCertificates(trust, [ca] as CFArray) == errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                  SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
                  SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess else { throw DualCardTLS.Failure.identity }
            return SecTrustEvaluateWithError(trust, nil)
        }
        #expect(try accepts(tls.root, host: "127.0.0.1"))
        #expect(try !accepts(tls.root, host: "127.0.0.2"))
        #expect(try !accepts(other.root, host: "127.0.0.1"))
        #expect(try !accepts(tls.root, host: "127.0.0.1", date: Date().addingTimeInterval(366 * 86400)))
    }

    @Test @MainActor func lifecycleRequiresOptInAndRestartsWithSameProcessCode() async throws {
        let sync = DualCardSync(port: .any) { nil }
        defer { sync.disable() }
        sync.resume()
        #expect(sync.code == nil && sync.boundPort == nil)
        sync.enable()
        let original = try #require(sync.code)
        #expect(original.count == 32)
        let paired = try #require(sync.pairing)
        #expect(paired.hasPrefix("C586T1|" + original + "|") && paired.count <= 1600)
        for _ in 0..<2 {
            sync.resume()
            for _ in 0..<200 where sync.boundPort == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(sync.boundPort != nil)
            #expect(sync.code == original && sync.pairing == paired)
            sync.suspend()
            #expect(sync.boundPort == nil && sync.lastSent == nil)
        }
        sync.disable()
        sync.resume()
        #expect(sync.code == nil && sync.boundPort == nil)
        sync.enable()
        #expect(sync.code != nil && sync.code != original && sync.pairing != paired)
        sync.disable()
        try await Task.sleep(for: .milliseconds(20))
        #expect(sync.boundPort == nil && sync.code == nil)
    }
}
