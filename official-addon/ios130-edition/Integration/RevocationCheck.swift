// Opt-in test harness. Not part of the normal app, service, or SDK.
import CryptoKit
import Foundation
import Network
import Security
#if os(iOS)
import UIKit
#endif

@MainActor enum RevocationCheck {
    enum Failure: String, Error { case inactive, grant, trust, network, nonce, first, revoked, reused, second, completion }

    struct Pair {
        let port: NWEndpoint.Port
        let key: String
        let ca: Data
        init(_ text: String) throws {
            let parts = text.components(separatedBy: "|")
            guard parts.count == 4, parts[0] == "C586W1", let port = NWEndpoint.Port(parts[1]),
                  port.rawValue > 0, parts[2].utf8.count == 32, let ca = Data(base64Encoded: parts[3])
            else { throw Failure.grant }
            self.port = port; self.key = parts[2]; self.ca = ca
        }
    }

    private static func issue(_ probe: R3WriteProbe) async throws -> Pair {
        probe.enable()
        for _ in 0..<200 where probe.running && probe.pairing == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let pairing = probe.pairing, probe.accepted == 0 else { throw Failure.grant }
        return try Pair(pairing)
    }

    private static func receive(_ connection: NWConnection, length: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { data, _, _, error in
                guard let data, data.count == length, data.last == 10, error == nil else {
                    continuation.resume(throwing: Failure.network); return
                }
                continuation.resume(returning: data.dropLast())
            }
        }
    }

    private static func exchange(_ pair: Pair, using key: String, final: Bool = false) async throws -> String {
        let options = NWProtocolTLS.Options()
        let root = pair.ca
        sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, raw, complete in
            let trust = sec_trust_copy_ref(raw).takeRetainedValue()
            guard let ca = SecCertificateCreateWithData(nil, root as CFData),
                  SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, "127.0.0.1" as CFString)) == errSecSuccess,
                  SecTrustSetAnchorCertificates(trust, [ca] as CFArray) == errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                  SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess else { complete(false); return }
            complete(SecTrustEvaluateWithError(trust, nil))
        }, .global(qos: .userInitiated))
        let connection = NWConnection(host: .ipv4(.loopback), port: pair.port,
                                      using: NWParameters(tls: options, tcp: NWProtocolTCP.Options()))
        connection.start(queue: .main)
        let timeout = Task {
            try await Task.sleep(for: .seconds(4))
            connection.cancel()
        }
        defer { timeout.cancel(); connection.cancel() }
        let bytes = try await receive(connection, length: 33)
        guard bytes.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Failure.nonce }
        let now = String(Int64(Date().timeIntervalSince1970 * 1000))
        let row = ["C586/1", now, final ? "completed" : "running", now, final ? "2603" : "2571",
                   final ? "101870" : "101920"].joined(separator: "|")
        let body = Data(("R3-WRITE|" + String(decoding: bytes, as: UTF8.self) + "|" + row).utf8)
        let tag = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(key.utf8)))
        let request = tag.map { String(format: "%02x", $0) }.joined() + "|" + row + "\n"
        connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
        })
        return String(decoding: try await receive(connection, length: 7), as: UTF8.self)
    }

    static func run(allowed: @escaping () -> Bool) async throws {
        guard allowed() else { throw Failure.inactive }
        let probe = R3WriteProbe(allowed: allowed)
        defer { probe.revoke(); probe.clearReceipt() }
        let old = try await issue(probe)
        guard try await exchange(old, using: old.key) == "R3OK|1", probe.accepted == 1 else { throw Failure.first }
        probe.revoke()
        guard !probe.running, probe.pairing == nil, probe.lastCompleted == nil else { throw Failure.revoked }
        let new = try await issue(probe)
        guard new.key != old.key, new.ca != old.ca,
              try await exchange(new, using: old.key) == "DENIED", probe.accepted == 0 else { throw Failure.reused }
        guard try await exchange(new, using: new.key) == "R3OK|1", probe.accepted == 1 else { throw Failure.second }
        try await Task.sleep(for: .milliseconds(25))
        guard try await exchange(new, using: new.key, final: true) == "R3OK|2" else { throw Failure.completion }
        for _ in 0..<100 where probe.running { try await Task.sleep(for: .milliseconds(10)) }
        guard allowed(), !probe.running, probe.pairing == nil, probe.lastCompleted != nil, probe.accepted == 2
        else { throw Failure.completion }
    }

    #if os(iOS) && R3_DEVICE_CHECK
    private static var started = false
    static func startIfRequested() {
        guard !started, Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]),
              let raw = ProcessInfo.processInfo.environment["CHEATER_R3_REVOKE_CHECK"],
              let runID = UUID(uuidString: raw) else { return }
        started = true
        Task {
            let eligible = { UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable }
            for _ in 0..<300 where !eligible() { try? await Task.sleep(for: .milliseconds(50)) }
            let result: String
            do { try await run(allowed: eligible); result = "passed" }
            catch let e as Failure { result = e.rawValue }
            catch { result = "failed" }
            let receipt = ["run": runID.uuidString, "result": result, "check": "local-revocation-v1"]
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("revocation-" + runID.uuidString + ".json")
            try? JSONEncoder().encode(receipt).write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
    #endif
}

#if R3_CHECK_CLI
@main struct RevocationCLI {
    @MainActor static func main() async throws {
        try await RevocationCheck.run(allowed: { true })
        print("Revocation passed: first sample, revoke, old key denied, reauthorization 2/2, automatic close.")
    }
}
#endif
