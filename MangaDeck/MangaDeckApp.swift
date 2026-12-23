import SwiftUI

@main
struct MangaDeckApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
        }
    }
}

enum MangaList: String, Codable, CaseIterable, Identifiable {
    case reading = "أقرأ الآن"
    case completed = "أكملتها"
    case plan = "أخطط لها"
    case favorite = "مفضلة"
    var id: String { rawValue }
}

struct MangaItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var urlString: String
    var coverURLString: String = ""
    var list: MangaList = .reading
    var lastChapter: String = ""
    var unreadCount: Int = 0
    var lastReadURLString: String = ""
    var scrollProgress: Double = 0
    var lastReadAt: Date? = nil
    var updatedAt: Date = Date()
    var lastCheckedAt: Date? = nil
    var pageHash: String = ""
    var hasUpdate: Bool = false

    var url: URL? { URL(string: urlString) }
    var resumeURL: URL? { URL(string: lastReadURLString.isEmpty ? urlString : lastReadURLString) }
    var coverURL: URL? { coverURLString.isEmpty ? nil : URL(string: coverURLString) }
    var host: String { url?.host ?? "" }
}

struct SourceSite: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var addedAt: Date = Date()
    var url: URL? { URL(string: urlString) }
    var host: String { url?.host ?? urlString }
}

struct LibraryData: Codable {
    var items: [MangaItem] = []
    var sources: [SourceSite] = []
}

final class Store: ObservableObject {
    @Published var items: [MangaItem] = []
    @Published var sources: [SourceSite] = []

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mangadeck-library.json")
    }
    private var backupURL: URL { fileURL.appendingPathExtension("bak") }

    private let writer = DispatchQueue(label: "mangadeck.writer", qos: .utility)

    init() { load() }

    func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for url in [fileURL, backupURL] {
            if let data = try? Data(contentsOf: url),
               let decoded = try? decoder.decode(LibraryData.self, from: data) {
                items = decoded.items
                sources = decoded.sources
                return
            }
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(LibraryData(items: items, sources: sources)) else { return }
        let file = fileURL, backup = backupURL
        writer.async {
            // Never overwrite a good backup with an unreadable main file.
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let old = try? Data(contentsOf: file), (try? decoder.decode(LibraryData.self, from: old)) != nil {
                try? old.write(to: backup, options: .atomic)
            }
            try? data.write(to: file, options: .atomic)
        }
    }

    func upsert(_ item: MangaItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
        } else {
            items.insert(item, at: 0)
        }
        save()
    }

    func delete(_ item: MangaItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func update(_ id: UUID, _ change: (inout MangaItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    func addSource(_ source: SourceSite) {
        sources.insert(source, at: 0)
        save()
    }

    func deleteSource(_ source: SourceSite) {
        sources.removeAll { $0.id == source.id }
        save()
    }

    func exportData() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(LibraryData(items: items, sources: sources))
    }

    func importData(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(LibraryData.self, from: data) else { return false }
        items = decoded.items
        sources = decoded.sources
        save()
        return true
    }

    /// Simple page-change check: fetch the work page and compare a hash of its HTML.
    func checkForUpdate(_ item: MangaItem) async {
        guard let url = item.url else { return }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
        var hash: UInt64 = 1469598103934665603
        for byte in data.prefix(200_000) {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let hashString = String(hash)
        await MainActor.run {
            update(item.id) { entry in
                if !entry.pageHash.isEmpty && entry.pageHash != hashString {
                    entry.hasUpdate = true
                    entry.updatedAt = Date()
                }
                entry.pageHash = hashString
                entry.lastCheckedAt = Date()
            }
        }
    }
}

func normalizedURLString(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.isEmpty && !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
        s = "https://" + s
    }
    return s
}

// MangaDeck 1.1
