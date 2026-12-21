import CryptoKit
import Foundation
import Network
import Security

/// Per-pairing identity. Only the root certificate is exported. No Keychain or system trust changes.
struct DualCardTLS {
    enum Failure: Error { case identity }
    let root: Data
    let leaf: Data
    private let identity: sec_identity_t

    init(now: Date = Date()) throws {
        let signer = P256.Signing.PrivateKey()
        let server = P256.Signing.PrivateKey()
        let authority = LoopbackCertificate(signer, name: "C586 Local CA")
        let host = LoopbackCertificate(server, name: "127.0.0.1")
        root = try authority.issue(by: authority, signer: signer, now: now, ca: true)
        leaf = try host.issue(by: authority, signer: signer, now: now, ca: false)
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                                            kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let cert = SecCertificateCreateWithData(nil, leaf as CFData),
              let key = SecKeyCreateWithData(server.x963Representation as CFData, attributes as CFDictionary, nil),
              let pair = SecIdentityCreate(nil, cert, key), let local = sec_identity_create(pair)
            else { throw Failure.identity }
        identity = local
    }

    func parameters() -> NWParameters {
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity)
        return NWParameters(tls: options, tcp: NWProtocolTCP.Options())
    }
}

/// Fixed X.509 v3 profile for one IPv4 loopback host. No user-supplied names or extensions.
private struct LoopbackCertificate {
    private static func field(_ type: UInt8, _ body: Data) -> Data {
        let n = body.count
        precondition(n < 65536)
        let length: [UInt8]
        if n < 128 { length = [UInt8(n)] }
        else if n < 256 { length = [0x81, UInt8(n)] }
        else { length = [0x82, UInt8(n >> 8), UInt8(n & 255)] }
        return Data([type] + length) + body
    }

    private static func sequence(_ fields: Data...) -> Data {
        field(0x30, fields.reduce(Data(), +))
    }

    private static func ext(_ oid: UInt8, _ value: Data, critical: Bool = false) -> Data {
        sequence(Data([0x06, 3, 0x55, 0x1d, oid]), critical ? Data([1, 1, 0xff]) : Data(), field(4, value))
    }

    private let name: Data
    private let subjectKey: Data
    private let keyID: Data

    init(_ key: P256.Signing.PrivateKey, name: String) {
        let common = Self.sequence(Data([6, 3, 0x55, 4, 3]), Self.field(0x0c, Data(name.utf8)))
        self.name = Self.sequence(Self.field(0x31, common))
        let point = key.publicKey.x963Representation
        keyID = Data(SHA256.hash(data: point).prefix(20))
        let ec = Data([6, 7, 0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1])
        let curve = Data([6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7])
        subjectKey = Self.sequence(Self.sequence(ec, curve), Self.field(3, Data([0]) + point))
    }

    func issue(by issuer: Self, signer: P256.Signing.PrivateKey, now: Date, ca: Bool) throws -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        func date(_ offset: TimeInterval) -> Data {
            let value = now.addingTimeInterval(offset)
            let short = formatter.calendar.component(.year, from: value) < 2050
            formatter.dateFormat = short ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
            return Self.field(short ? 0x17 : 0x18, Data(formatter.string(from: value).utf8))
        }
        let version = Data([0xa0, 3, 2, 1, 2])
        let serial = Self.field(2, Data([1]) + keyID.prefix(15))
        let ecdsaSHA256 = Self.sequence(Data([6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2]))
        let validity = Self.sequence(date(-300), date(365 * 86400))
        let constraints = Self.sequence(ca ? Data([1, 1, 0xff, 2, 1, 0]) : Data())
        var extensions = Self.ext(19, constraints, critical: true)
        // keyCertSign for the root, digitalSignature for the TLS server.
        extensions += Self.ext(15, Self.field(3, ca ? Data([2, 4]) : Data([7, 0x80])), critical: true)
        extensions += Self.ext(14, Self.field(4, keyID))
        extensions += Self.ext(35, Self.sequence(Self.field(0x80, issuer.keyID)))
        if !ca {
            extensions += Self.ext(17, Self.sequence(Self.field(0x87, Data([127, 0, 0, 1]))))
            extensions += Self.ext(37, Self.sequence(Data([6, 8, 0x2b, 6, 1, 5, 5, 7, 3, 1])))
        }
        let tbs = Self.sequence(version, serial, ecdsaSHA256, issuer.name, validity, name, subjectKey,
                                Self.field(0xa3, Self.sequence(extensions)))
        let signature = try signer.signature(for: tbs).derRepresentation
        return Self.sequence(tbs, ecdsaSHA256, Self.field(3, Data([0]) + signature))
    }
}
