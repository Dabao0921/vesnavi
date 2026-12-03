import Foundation
import Security
import NavCore

/// One local credential per CoreBluetooth peripheral. A locked or unreadable record
/// is an error: generating a different phone identity would strand the existing bond.
enum PMP3PairingStore {
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "VesNavi.PMP3.pairing",
         kSecAttrAccount as String: id.uuidString]
    }

    private static func legacyKey(_ id: UUID) -> String { "vespaPairing.\(id.uuidString)" }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func load(_ id: UUID) throws -> PMP3Pairing? {
        var read = query(id)
        read[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecItemNotFound {
            guard let value = UserDefaults.standard.object(forKey: legacyKey(id)) else { return nil }
            guard let data = value as? Data else { throw CocoaError(.fileReadCorruptFile) }
            let pairing = try JSONDecoder().decode(PMP3Pairing.self, from: data)
            try save(pairing, for: id)
            return pairing
        }
        try check(status)
        guard let data = result as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(PMP3Pairing.self, from: data)
    }

    static func save(_ pairing: PMP3Pairing, for id: UUID) throws {
        guard pairing.deviceID.count == 8, pairing.key == nil || pairing.key?.count == 8 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try JSONEncoder().encode(pairing)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let item = query(id)
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(item.merging(attributes) { _, new in new } as CFDictionary, nil))
        } else {
            try check(status)
        }
        // Older builds still read this location. Keep existing records usable on rollback.
        if UserDefaults.standard.object(forKey: legacyKey(id)) != nil {
            UserDefaults.standard.set(data, forKey: legacyKey(id))
        }
    }

    static func forget(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
        UserDefaults.standard.removeObject(forKey: legacyKey(id))
    }
}
