import Foundation
import CloudKit
import CryptoKit
import Combine

/// Syncs your library between your Macs through YOUR OWN iCloud. There is no Lark server.
///
/// Privacy:
/// - Everything goes into your iCloud *private* database, which only your Apple ID can access.
/// - All content is stored in CloudKit's encrypted fields (`encryptedValues`). Those are encrypted on your
///   device with keys kept in your iCloud Keychain, so Apple can't read them: end-to-end encryption.
/// - What syncs: readings (text and your place), your place in each book, and preferences.
/// - What doesn't: book files (they stay on each Mac) and API keys (they stay in each Mac's Keychain).
@MainActor
final class CloudSync: ObservableObject {
    static let shared = CloudSync()

    @Published private(set) var lastSync: Date?
    @Published private(set) var syncing = false
    @Published private(set) var lastError: String?

    static let containerID = "iCloud.app.lark.reader"
    private let zoneID = CKRecordZone.ID(zoneName: "Lark", ownerName: CKCurrentUserDefaultName)
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?

    /// Created only when the app is properly set up (creating it without the iCloud capability would crash).
    private lazy var database: CKDatabase = CKContainer(identifier: Self.containerID).privateCloudDatabase

    private var enabled: Bool { Account.isConfigured && Account.shared.isSignedIn }

    func start() {
        guard Account.isConfigured else { return }
        // Sync shortly after local changes, and every 10 minutes.
        Library.shared.$items.dropFirst().debounce(for: .seconds(8), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.syncNow() } }.store(in: &bag)
        BookStore.shared.$books.dropFirst().debounce(for: .seconds(8), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.syncNow() } }.store(in: &bag)
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { await self?.syncNow() }
        }
        Account.shared.refresh()
        Task { await syncNow() }
    }

    func reset() {
        UserDefaults.standard.removeObject(forKey: tokenKey)
        lastSync = nil
    }

    // MARK: Sync

    func syncNow() async {
        guard enabled, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            try await ensureZone()
            try await pull()
            try await push()
            lastSync = Date()
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    private func ensureZone() async throws {
        guard !UserDefaults.standard.bool(forKey: "lark.cloud.zoneReady") else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        UserDefaults.standard.set(true, forKey: "lark.cloud.zoneReady")
    }

    // MARK: Pull (other Macs → this one)

    private let tokenKey = "lark.cloud.changeToken"

    private func pull() async throws {
        var token: CKServerChangeToken?
        if let d = UserDefaults.standard.data(forKey: tokenKey) {
            token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: d)
        }
        var more = true
        while more {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, result) in changes.modificationResultsByID {
                if case .success(let mod) = result { apply(mod.record) }
            }
            for deletion in changes.deletions where deletion.recordType == "Reading" {
                if let id = UUID(uuidString: deletion.recordID.recordName) { Library.shared.remove([id], fromCloud: true) }
            }
            token = changes.changeToken
            more = changes.moreComing
        }
        if let token, let d = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
            UserDefaults.standard.set(d, forKey: tokenKey)
        }
    }

    private func apply(_ record: CKRecord) {
        guard let payload = record.encryptedValues["payload"] as? Data else { return }
        switch record.recordType {
        case "Reading":
            if let item = try? JSONDecoder().decode(ReadingItem.self, from: payload) { Library.shared.merge(item) }
        case "BookProgress":
            if let p = try? JSONDecoder().decode(BookProgress.self, from: payload) { BookStore.shared.merge(p, key: record.recordID.recordName) }
        case "Preferences":
            if let p = try? JSONDecoder().decode(SyncedPreferences.self, from: payload) { p.apply() }
        default: break
        }
    }

    // MARK: Push (this Mac → iCloud)

    private func push() async throws {
        var records: [CKRecord] = []
        for item in Library.shared.items {
            var copy = item
            // CloudKit records hold up to 1 MB; very long readings sync their place, not their text.
            if (try? JSONEncoder().encode(copy).count) ?? 0 > 900_000 { copy.chunks = [] }
            records.append(record("Reading", item.id.uuidString, copy))
        }
        for book in BookStore.shared.books {
            records.append(record("BookProgress", BookStore.fingerprint(book), BookProgress(book)))
        }
        records.append(record("Preferences", "preferences", SyncedPreferences.current()))
        // Send in batches; CloudKit limits each request to 400 records.
        for start in stride(from: 0, to: records.count, by: 300) {
            let batch = Array(records[start..<min(start + 300, records.count)])
            _ = try await database.modifyRecords(saving: batch, deleting: [], savePolicy: .changedKeys, atomically: false)
        }
    }

    func deleteReadings(_ ids: Set<UUID>) {
        guard enabled, !ids.isEmpty else { return }
        let recordIDs = ids.map { CKRecord.ID(recordName: $0.uuidString, zoneID: zoneID) }
        Task { _ = try? await database.modifyRecords(saving: [], deleting: recordIDs) }
    }

    private func record<T: Encodable>(_ type: String, _ name: String, _ value: T) -> CKRecord {
        let r = CKRecord(recordType: type, recordID: CKRecord.ID(recordName: name, zoneID: zoneID))
        // Encrypted end to end: only your devices can read this.
        r.encryptedValues["payload"] = (try? JSONEncoder().encode(value)) ?? Data()
        return r
    }

    static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
        switch ck.code {
        case .notAuthenticated: return "Sign in to iCloud in System Settings to sync."
        case .networkUnavailable, .networkFailure: return "Offline. Canto will sync when you're back online."
        case .quotaExceeded: return "Your iCloud storage is full."
        default: return ck.localizedDescription
        }
    }
}

// MARK: - Synced shapes

/// Your place in a book, matched across Macs by title and author (each Mac has its own copy of the file).
struct BookProgress: Codable {
    var chapterIndex: Int
    var passage: Int
    var finishedChapters: Set<Int>
    var updated: Date

    init(_ b: Book) {
        chapterIndex = b.chapterIndex
        passage = b.passage
        finishedChapters = b.finishedChapters
        updated = b.lastOpened ?? b.addedAt
    }
}

struct SyncedPreferences: Codable {
    var speed: Double
    var accent: String
    var autoNextChapter: Bool
    var wordHighlight: Bool
    var hideReadPassages: Bool
    var elevenModel: String
    var elevenStability: Double
    var elevenStyle: Double

    @MainActor static func current() -> SyncedPreferences {
        let s = Settings.shared
        return SyncedPreferences(speed: s.speed, accent: s.accent, autoNextChapter: s.autoNextChapter, wordHighlight: s.wordHighlight,
                                 hideReadPassages: s.hideReadPassages, elevenModel: s.elevenModel,
                                 elevenStability: s.elevenStability, elevenStyle: s.elevenStyle)
    }

    @MainActor func apply() {
        let s = Settings.shared
        s.speed = speed; s.accent = accent; s.autoNextChapter = autoNextChapter; s.wordHighlight = wordHighlight
        s.hideReadPassages = hideReadPassages; s.elevenModel = elevenModel
        s.elevenStability = elevenStability; s.elevenStyle = elevenStyle
    }
}

extension Library {
    /// Adds or updates a reading that came from another Mac (the most recently used copy wins).
    func merge(_ incoming: ReadingItem) {
        if let local = item(incoming.id) {
            guard incoming.date > local.date else { return }
            var updated = incoming
            if updated.chunks.isEmpty { updated.chunks = local.chunks } // text wasn't synced (too long)
            replace(updated)
        } else if !incoming.chunks.isEmpty {
            replace(incoming)
        }
    }

    func remove(_ ids: Set<UUID>, fromCloud: Bool) {
        remove(ids, syncDeletion: !fromCloud)
    }
}

extension BookStore {
    /// The same book on different Macs: matched by title and author, never by file.
    static func fingerprint(_ b: Book) -> String {
        let key = (b.title + "|" + b.author).lowercased().trimmingCharacters(in: .whitespaces)
        return "book-" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
    }

    func merge(_ p: BookProgress, key: String) {
        guard let b = books.first(where: { Self.fingerprint($0) == key }) else { return }
        guard p.updated > (b.lastOpened ?? b.addedAt) else { return }
        applyProgress(b.id, chapter: p.chapterIndex, passage: p.passage, finished: p.finishedChapters, updated: p.updated)
    }
}
