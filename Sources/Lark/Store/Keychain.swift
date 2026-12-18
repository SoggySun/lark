import Foundation
import Security
import CryptoKit

/// Where Lark keeps its secrets (the storage encryption key, your ElevenLabs key, AI provider keys).
///
/// - Builds signed with an Apple developer certificate use ONE macOS Keychain item. macOS remembers
///   "Always Allow" for those across updates, so you're asked once at most.
/// - Builds without one (local builds and the current public download) can't keep a Keychain permission:
///   macOS sees every new build as a different app and asks for your password again. Those builds keep
///   secrets in an encrypted file in Lark's private folder instead (readable only by your user account),
///   and never prompt. Secrets that were in the Keychain are moved there once.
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

    /// True when Lark is signed with a developer certificate (a Team ID): the Keychain then works properly.
    #if os(iOS)
    static let usesKeychain = true   // the iPhone Keychain is per-app and never prompts
    #else
    static let usesKeychain: Bool = SigningInfo.teamID != nil
    #endif

    private static func vault() -> [String: String] {
        if let cache { return cache }
        if !usesKeychain { return fileVault() }
        return keychainVault()
    }

    private static func writeVault(_ dict: [String: String]) {
        if usesKeychain { writeKeychainVault(dict) } else { writeFileVault(dict) }
    }

    // MARK: File vault (builds without a developer certificate)

    private static var folder: URL { AppPaths.support }
    private static var secretsFile: URL { folder.appendingPathComponent("secrets.sealed") }
    private static var keyFile: URL { folder.appendingPathComponent(".lark-key") }

    /// A random 256-bit key in a file only your user account can read.
    private static func fileKey() -> SymmetricKey {
        if let d = try? Data(contentsOf: keyFile), d.count == 32 { return SymmetricKey(data: d) }
        let k = SymmetricKey(size: .bits256)
        SecureStore.lockDown(folder)
        try? k.withUnsafeBytes { Data($0) }.write(to: keyFile, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
        return k
    }

    private static func fileVault() -> [String: String] {
        if let sealed = try? Data(contentsOf: secretsFile),
           let box = try? AES.GCM.SealedBox(combined: sealed),
           let plain = try? AES.GCM.open(box, using: fileKey()),
           let dict = try? JSONDecoder().decode([String: String].self, from: plain) {
            cache = dict
            return dict
        }
        // A throwaway developer library (LARK_DATA_DIR) starts empty and never reads the Keychain.
        if ProcessInfo.processInfo.environment["LARK_DATA_DIR"] != nil { cache = [:]; return [:] }
        // First launch of this version: move secrets out of the Keychain, one last time.
        let moved = keychainVault()
        if accessDenied { return [:] }
        cache = moved
        writeFileVault(moved)
        return moved
    }

    private static func writeFileVault(_ dict: [String: String]) {
        guard let plain = try? JSONEncoder().encode(dict),
              let sealed = try? AES.GCM.seal(plain, using: fileKey()).combined else { return }
        SecureStore.lockDown(folder)
        try? sealed.write(to: secretsFile, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secretsFile.path)
    }

    // MARK: Keychain vault (builds with a developer certificate)

    private static func keychainVault() -> [String: String] {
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
        if !dict.isEmpty, usesKeychain {
            writeKeychainVault(dict)
            for account in legacy { deleteItem(account) }
        }
        return dict
    }

    private static func writeKeychainVault(_ dict: [String: String]) {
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

#if os(macOS)
/// How this copy of Lark is signed.
enum SigningInfo {
    /// The Apple developer Team ID, or nil for ad-hoc / unsigned builds.
    static let teamID: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }()
}
#endif
