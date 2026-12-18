import Foundation
import CryptoKit
import Security

/// Encrypts everything Lark writes to disk: your library, imported books, saved audio and word timings.
///
/// - AES-256-GCM (authenticated encryption: tampered files are rejected, not silently misread).
/// - The key is created on first launch and kept with Lark's other secrets (see Keychain.swift): in the macOS
///   Keychain for builds with a developer certificate, otherwise in an owner-only encrypted file. It never
///   leaves the device and is never synced.
/// - Files Lark wrote before encryption existed are read once and rewritten encrypted.
enum SecureStore {
    private static let magic = Data("LARKENC1".utf8)

    enum Unavailable: LocalizedError {
        case keychain
        var errorDescription: String? {
            "Canto can't reach its key in your Keychain, so it won't open or save your library. Quit and reopen Canto, then choose Always Allow."
        }
    }

    /// The encryption key lives in Lark's single Keychain item (see Keychain.swift).
    /// nil if the Keychain refused access: Lark then neither reads nor writes encrypted files.
    private static let key: SymmetricKey? = {
        // A separate developer data folder (LARK_DATA_DIR) is throwaway: use a temporary in-memory key
        // and never touch your Keychain.
        if ProcessInfo.processInfo.environment["LARK_DATA_DIR"] != nil { return SymmetricKey(size: .bits256) }
        if let b64 = Keychain.get("storage-key"), let d = Data(base64Encoded: b64), d.count == 32 {
            return SymmetricKey(data: d)
        }
        if Keychain.accessDenied { return nil }
        let k = SymmetricKey(size: .bits256)
        Keychain.set(k.withUnsafeBytes { Data($0) }.base64EncodedString(), for: "storage-key")
        return k
    }()

    static var isAvailable: Bool { key != nil }

    // MARK: Data

    static func seal(_ plain: Data) throws -> Data {
        guard let key else { throw Unavailable.keychain }
        let box = try AES.GCM.seal(plain, using: key)
        guard let combined = box.combined else { throw CocoaError(.coderInvalidValue) }
        return magic + combined
    }

    static func open(_ data: Data) throws -> Data {
        guard data.starts(with: magic) else { return data } // written before encryption existed
        guard let key else { throw Unavailable.keychain }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count))
        return try AES.GCM.open(box, using: key)
    }

    static func isEncrypted(_ data: Data) -> Bool { data.starts(with: magic) }

    // MARK: Files

    static func write(_ plain: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try seal(plain).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Reads a file, decrypting it. Plain files from older versions are upgraded to encrypted on the way.
    static func read(_ url: URL) throws -> Data {
        let raw = try Data(contentsOf: url)
        if isEncrypted(raw) { return try open(raw) }
        if isAvailable { try? write(raw, to: url) }
        return raw
    }

    /// Encrypts every file under a folder in place (used right after unpacking an EPUB).
    static func encryptTree(_ folder: URL) {
        guard isAvailable, let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for case let url as URL in e {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let raw = try? Data(contentsOf: url), !isEncrypted(raw) else { continue }
            try? write(raw, to: url)
        }
    }

    /// Makes a folder private to your user account (owner-only permissions).
    static func lockDown(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

}

/// Lark only talks to the internet over https. Plain http is allowed only to this Mac itself
/// (a local AI model like Ollama, or a local voice server), where nothing leaves the computer.
enum NetworkPolicy {
    enum Refused: LocalizedError {
        case insecure(String)
        var errorDescription: String? {
            switch self { case .insecure(let h): return "Canto only connects to \(h) over a secure (https) connection." }
        }
    }

    static func check(_ url: URL) throws {
        if url.scheme?.lowercased() == "https" { return }
        let host = url.host?.lowercased() ?? ""
        if url.scheme?.lowercased() == "http", ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) { return }
        throw Refused.insecure(host.isEmpty ? url.absoluteString : host)
    }
}

/// Keeps macOS's web cache in memory only, so downloaded pages and audio never sit unencrypted on disk.
enum CachePolicy {
    static func apply() {
        URLCache.shared = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 0, directory: nil)
        // Remove any web cache that older versions left on disk (Lark's own encrypted audio is kept).
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for folder in ["app.lark.reader", "Lark"] {
            let dir = caches.appendingPathComponent(folder)
            for name in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"] {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }
}

/// Where Lark keeps its data. Developers can point it elsewhere with the LARK_DATA_DIR environment
/// variable (for screenshots or testing without touching your real library).
enum AppPaths {
    static let support: URL = {
        if let custom = ProcessInfo.processInfo.environment["LARK_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lark", isDirectory: true)
    }()

    /// LARK_OFFLINE=1 turns off online book lookups (for screenshots and tests).
    static var offline: Bool { ProcessInfo.processInfo.environment["LARK_OFFLINE"] == "1" }
}
