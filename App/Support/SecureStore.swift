import Foundation
import Security

/// Small values that shouldn't be editable from outside the app (ad tries, the latest date Pro was checked).
/// Kept in the Keychain, which, unlike UserDefaults, isn't a plain file in the app's folder or in a backup.
/// Survives reinstalling, so deleting the app doesn't reset them either.
enum SecureStore {
    private static let service = "PocketNarrator.secure"

    static func data(for key: String) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func set(_ data: Data?, for key: String) {
        let query = baseQuery(key)
        guard let data else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let update = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func date(for key: String) -> Date? {
        guard let data = data(for: key), data.count == 8 else { return nil }
        let seconds = data.withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
        return Date(timeIntervalSince1970: seconds)
    }

    static func set(_ date: Date, for key: String) {
        var seconds = date.timeIntervalSince1970
        set(Data(bytes: &seconds, count: 8), for: key)
    }

    private static func baseQuery(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
