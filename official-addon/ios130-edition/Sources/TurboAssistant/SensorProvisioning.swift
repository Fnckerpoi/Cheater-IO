import Foundation
import Security

struct SensorSettings: Codable, Equatable {
    var threshold = -70
    var hysteresis = 6
    var exitThreshold: Int { threshold - hysteresis }

    func validate() throws {
        guard (-100...0).contains(threshold), (1...30).contains(hysteresis) else {
            throw AssistantError.invalidConfiguration
        }
    }
}

protocol SensorStorage {
    func load<T: Decodable>(_ type: T.Type, name: String) throws -> T?
    func save<T: Encodable>(_ value: T, name: String) throws
    func removeSensor() throws
}

extension ProtectedStore: SensorStorage {
    func removeSensor() throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: SensorProvisioning.item]
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw AssistantError.invalidConfiguration
        }
    }
}

struct SensorProvisioning {
    static let item = "sensor"
    let store: SensorStorage

    func current() throws -> SensorKey? {
        guard let saved = try store.load(SensorKey.self, name: Self.item) else { return nil }
        return try SensorKey(key: saved.key, prefix: saved.prefix, settings: saved.settings)
    }

    func save(keyText: String, prefixText: String, settings: SensorSettings) throws -> SensorKey {
        let old = try current()
        let key = try parse(keyText, length: 16, fallback: old?.key)
        let prefix = try parse(prefixText, length: 8, fallback: old?.prefix)
        let next = try SensorKey(key: key, prefix: prefix, settings: settings)
        try save(next)
        return next
    }

    private func parse(_ text: String, length: Int, fallback: Data?) throws -> Data {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty, let fallback { return fallback }
        guard value.utf8.count == length * 2, value.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw AssistantError.invalidConfiguration
        }
        var result = Data()
        var i = value.startIndex
        while i != value.endIndex {
            let end = value.index(i, offsetBy: 2)
            guard let byte = UInt8(value[i..<end], radix: 16) else { throw AssistantError.invalidConfiguration }
            result.append(byte)
            i = end
        }
        return result
    }

    // Preserve the original iOS counter names. A separate marker survives clearing
    // and rotation, so a missing counter for known credentials fails closed.
    @discardableResult
    func counter(for config: SensorKey, allowFirstUse: Bool = false) throws -> Int64 {
        let name = config.ledger
        let marker = "initialized-" + name
        let initialized = try store.load(Bool.self, name: marker)
        let value: Int64
        if let saved = try store.load(Int64.self, name: name) {
            guard (-1...Int64(UInt32.max)).contains(saved) else { throw AssistantError.invalidConfiguration }
            value = saved
        } else {
            guard allowFirstUse, initialized == nil else { throw AssistantError.invalidConfiguration }
            value = -1
            try store.save(value, name: name)
        }
        if initialized == nil { try store.save(true, name: marker) }
        else if initialized == false { throw AssistantError.invalidConfiguration }
        return value
    }

    func save(_ config: SensorKey) throws {
        if let old = try current() { try counter(for: old) }
        try counter(for: config, allowFirstUse: true)
        try store.save(config, name: Self.item)
    }

    func clear() throws {
        // Mark even a damaged legacy entry before deleting the secret.
        if let old = try current() { try store.save(true, name: "initialized-" + old.ledger) }
        try store.removeSensor()
    }
}
