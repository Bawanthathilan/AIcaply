import Foundation
import Security

enum Keychain {
    private static let service = "AIcaply session cookie"
    /// The app's first name. Cookies saved under it are moved over on first read.
    private static let oldService = "ClaudeSub session cookie"

    private static func query(_ account: String, _ service: String = service) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
    ] }

    static func read(_ account: String) -> String? {
        if let value = load(account, service) { return value }
        guard let value = load(account, oldService) else { return nil }
        if save(value, account) { SecItemDelete(query(account, oldService) as CFDictionary) }
        return value
    }

    private static func load(_ account: String, _ service: String) -> String? {
        var request = query(account, service)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, _ account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        var item = query(account)
        item[kSecValueData as String] = Data(value.utf8)
        let result = SecItemAdd(item as CFDictionary, nil)
        guard result == errSecDuplicateItem else { return result == errSecSuccess }
        // An item saved by an earlier build can refuse deletion but still accept a new value.
        let update = [kSecValueData as String: Data(value.utf8)]
        return SecItemUpdate(query(account) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        SecItemDelete(query(account, oldService) as CFDictionary)
    }
}
