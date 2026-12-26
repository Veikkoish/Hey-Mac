import Foundation
import Security

/// Named secrets. The Keychain in the app, memory in tests.
protocol Vault: AnyObject {
    func read(_ name: String) -> Data?
    @discardableResult func write(_ name: String, _ data: Data?) -> Bool
}

final class KeychainVault: Vault {
    private let service: String
    init(service: String = (Bundle.main.bundleIdentifier ?? "HeyMac") + ".secrets") { self.service = service }

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }

    func read(_ name: String) -> Data? {
        var item: CFTypeRef?
        var search = query(name)
        search[kSecReturnData as String] = true
        return SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess ? item as? Data : nil
    }

    // Stays on this device and out of backups.
    func write(_ name: String, _ data: Data?) -> Bool {
        guard let data else {
            let status = SecItemDelete(query(name) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query(name) as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query(name).merging(values) { a, _ in a } as CFDictionary, nil) == errSecSuccess
    }
}

final class MemoryVault: Vault {
    private var items: [String: Data] = [:]
    func read(_ name: String) -> Data? { items[name] }
    func write(_ name: String, _ data: Data?) -> Bool { items[name] = data; return true }
}
