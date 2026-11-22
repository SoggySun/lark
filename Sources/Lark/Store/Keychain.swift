import Foundation
import Security

/// All of Lark's secrets (the storage encryption key, your ElevenLabs key, AI provider keys) live in
/// ONE macOS Keychain item, so macOS asks at most once for access instead of once per secret.
///
/// The item is readable only on this Mac (never synced), and only after the Mac has been unlocked.
/// It's loaded once per launch and kept in memory.
enum Keychain {
    private static let service = "app.lark.reader"
    private static let vaultAccount = "lark-vault"
    private static let lock = NSLock()
    private static var cache: [String: String]?
    /// True if macOS refused access (e.g. you clicked Deny). Lark then never overwrites or replaces secrets.
    private(set) static var accessDenied = false

    // MARK: Public

    static func get(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        let v = vault()[name]
        return (v?.isEmpty ?? true) ? nil : v
    }

    static func set(_ value: String?, for name: String) {
        lock.lock(); defer { lock.unlock() }
        var v = vault()
        guard !accessDenied else { return }
        if let value, !value.isEmpty { v[name] = value } else { v.removeValue(forKey: name) }
        cache = v
        writeVault(v)
    }

    // MARK: Vault

    private static func vault() -> [String: String] {
        if let cache { return cache }
        let (data, status) = readItem(vaultAccount)
        if let data, let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            cache = dict
            return dict
        }
        if status != errSecItemNotFound {
            // The item exists but couldn't be read (access denied or the Keychain is locked).
            // Never replace it: doing so would make everything encrypted with the old key unreadable.
            accessDenied = true
            cache = [:]   // don't ask again this session
            return [:]
        }
        // First run with the single vault: move any older, separate items into it, then delete them.
        var dict: [String: String] = [:]
        var legacy = ["elevenlabs"] + ProviderKind.allCases.map(\.keychainAccount)
        legacy.append("storage-key-v1")
        for account in legacy {
            let (d0, st) = readItem(account)
            if st != errSecSuccess && st != errSecItemNotFound { accessDenied = true; cache = [:]; return [:] }
            guard let d = d0 else { continue }
            dict[account == "storage-key-v1" ? "storage-key" : account] =
                account == "storage-key-v1" ? d.base64EncodedString() : String(decoding: d, as: UTF8.self)
        }
        cache = dict
        if !dict.isEmpty {
            writeVault(dict)
            for account in legacy { deleteItem(account) }
        }
        return dict
    }

    private static func writeVault(_ dict: [String: String]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        deleteItem(vaultAccount)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: vaultAccount,
            kSecAttrLabel as String: "Lark",
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
        ]
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func readItem(_ account: String) -> (Data?, OSStatus) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        return (status == errSecSuccess ? item as? Data : nil, status)
    }

    private static func deleteItem(_ account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}
