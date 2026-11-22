import Foundation

/// Something you've read, saved so you can pick up where you left off.
struct ReadingItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var source: String          // "Selection", "Clipboard", a site name…
    var url: String?
    var nextURL: String?
    var chunks: [String]
    var position: Int = 0
    var date = Date()
    var finishedAt: Date?
    /// Set when the reading came from a browser tab: the next chapter opens in that browser.
    var browserID: String?
    /// Set when this is a chapter of a book in your bookshelf.
    var bookID: UUID?
    var bookChapter: Int?

    var progress: Double {
        if finishedAt != nil { return 1 }
        return chunks.isEmpty ? 0 : min(1, Double(position) / Double(chunks.count))
    }
    var isFinished: Bool { finishedAt != nil || (position >= chunks.count - 1 && !chunks.isEmpty && chunks.count > 1) }
    var preview: String { chunks.first(where: { $0.count > 60 }) ?? chunks.first ?? "" }
    var wordCount: Int { chunks.reduce(0) { $0 + $1.split(separator: " ").count } }
}

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    @Published private(set) var items: [ReadingItem] = []

    private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lark", isDirectory: true)
        SecureStore.lockDown(dir)
        return dir.appendingPathComponent("library.json")
    }()

    private init() {
        if let data = try? SecureStore.read(file),
           let decoded = try? JSONDecoder().decode([ReadingItem].self, from: data) {
            // Entries saved before the text clean-up existed may hold hidden characters: clean them now.
            items = decoded.map { item in
                var i = item
                i.title = TextSanitizer.stripInvisible(i.title).collapsingWhitespace
                i.chunks = TextSanitizer.sanitize(i.chunks)
                i.position = min(i.position, max(0, i.chunks.count - 1))
                return i
            }.filter { !$0.chunks.isEmpty }
        }
    }

    func item(_ id: UUID?) -> ReadingItem? { id.flatMap { id in items.first { $0.id == id } } }

    func add(_ item: ReadingItem) {
        // Re-reading the same chapter replaces the old entry instead of duplicating it.
        if let url = item.url { items.removeAll { $0.url == url } }
        items.insert(item, at: 0)
        if items.count > 300 { items.removeLast(items.count - 300) }
        save()
    }

    func updatePosition(_ id: UUID, _ position: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].position != position else { return }
        items[i].position = position
        items[i].date = Date()
        save()
    }

    func markFinished(_ ids: Set<UUID>, _ finished: Bool = true) {
        for i in items.indices where ids.contains(items[i].id) {
            items[i].finishedAt = finished ? Date() : nil
            if !finished { items[i].position = 0 }
        }
        save()
    }

    func remove(_ ids: Set<UUID>) { remove(ids, syncDeletion: true) }

    func remove(_ ids: Set<UUID>, syncDeletion: Bool) {
        items.removeAll { ids.contains($0.id) }
        save()
        if syncDeletion { CloudSync.shared.deleteReadings(ids) }
    }

    /// Inserts or replaces a reading by its ID (used by sync).
    func replace(_ item: ReadingItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.insert(item, at: 0) }
        items.sort { $0.date > $1.date }
        save()
    }

    func clearFinished() {
        remove(Set(items.filter(\.isFinished).map(\.id)))
    }

    func clearAll() {
        remove(Set(items.map(\.id)))
    }

    /// Removes finished items older than `days` (0 = as soon as they finish, negative = never).
    func applyAutoRemove(days: Int, except keep: UUID? = nil) {
        guard days >= 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let before = items.count
        items.removeAll { $0.id != keep && $0.isFinished && ($0.finishedAt ?? $0.date) <= cutoff }
        if items.count != before { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { try? SecureStore.write(data, to: file) }
    }
}
