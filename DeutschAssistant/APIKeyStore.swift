import Foundation
import Security

enum APIKeyStore {
    private static func item(for provider: LookupProvider) -> [String: Any] {
        let bundleID = Bundle.main.bundleIdentifier ?? "Personal.DeutschAssistant"
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundleID + "." + provider.rawValue,
            kSecAttrAccount as String: "api-key"
        ]
    }

    static func read(for provider: LookupProvider) throws -> String? {
        var query = item(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw StorageError.unavailable }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw StorageError.unavailable
        }
        return key
    }

    static func save(_ input: String, for provider: LookupProvider) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw StorageError.invalidKey
        }
        let item = item(for: provider)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let entry = item.merging(attributes) { _, value in value }
        var status = SecItemAdd(entry as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        }
        guard status == errSecSuccess else { throw StorageError.unavailable }
    }

    static func delete(for provider: LookupProvider) throws {
        let status = SecItemDelete(item(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.unavailable }
    }

    private enum StorageError: LocalizedError {
        case invalidKey, unavailable

        var errorDescription: String? {
            switch self {
            case .invalidKey: "Paste the API key without spaces."
            case .unavailable: "Couldn’t access the Keychain. Unlock your device and try again."
            }
        }
    }
}
