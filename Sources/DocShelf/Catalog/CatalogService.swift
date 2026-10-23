import AppKit
import Observation

/// Builds and caches the list of available docsets from Kapeli's feeds.
@Observable
@MainActor
final class CatalogService {
    private(set) var entries: [CatalogEntry] = []
    private(set) var isRefreshing = false
    private(set) var lastError: String?
    private(set) var lastUpdated: Date?

    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var byName: [String: CatalogEntry] = [:]

    func entry(named name: String) -> CatalogEntry? { byName[name] }

    func icon(for entry: CatalogEntry) -> NSImage? {
        if let cached = iconCache[entry.name] { return cached }
        guard let b64 = entry.iconBase64,
              let data = Data(base64Encoded: b64),
              let image = NSImage(data: data) else { return nil }
        iconCache[entry.name] = image
        return image
    }

    var isStale: Bool {
        guard let lastUpdated else { return true }
        return Date().timeIntervalSince(lastUpdated) > 60 * 60
    }

    func loadCached() async {
        let url = Paths.catalogCache
        let decoded = await Task.detached { () -> [CatalogEntry]? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode([CatalogEntry].self, from: data)
        }.value
        if let decoded, !decoded.isEmpty {
            apply(decoded)
            lastUpdated = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastError = nil
        defer { isRefreshing = false }
        do {
            let list = try await Self.fetchAll()
            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: Paths.catalogCache, options: .atomic)
            }
            apply(list)
            lastUpdated = Date()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func apply(_ list: [CatalogEntry]) {
        entries = list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        byName = Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        iconCache.removeAll()
    }

    // MARK: Fetching

    nonisolated private static func fetchAll() async throws -> [CatalogEntry] {
        async let official = fetchOfficial()
        async let contributed = fetchData(CatalogSources.contributedIndex).map(CatalogSources.contributed) ?? []
        async let cheatsheets = fetchData(CatalogSources.cheatsheetIndex).map(CatalogSources.cheatsheets) ?? []
        async let zeal = fetchData(CatalogSources.zealIndex)
            .flatMap { try? JSONDecoder().decode([CatalogSources.LossyZeal].self, from: $0) }?
            .compactMap(\.value) ?? []

        let all = try await official + contributed + cheatsheets
        guard !all.isEmpty else { throw URLError(.cannotParseResponse) }
        return CatalogSources.enrich(all, with: await zeal)
    }

    /// Downloads the `Kapeli/feeds` repository as one tarball and parses every `<Name>.xml`.
    nonisolated private static func fetchOfficial() async throws -> [CatalogEntry] {
        let (file, response) = try await URLSession.shared.download(from: CatalogSources.officialFeedsTarball)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        defer { try? FileManager.default.removeItem(at: file) }
        let folder = try await Extractor.untar(file)
        defer { try? FileManager.default.removeItem(at: folder) }
        return parseFeeds(in: folder)
    }

    nonisolated private static func parseFeeds(in folder: URL) -> [CatalogEntry] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .allObjects.compactMap { $0 as? URL } ?? []
        return files.filter { $0.pathExtension == "xml" }.compactMap { url in
            guard let xml = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return CatalogSources.official(name: url.deletingPathExtension().lastPathComponent, xml: xml)
        }
    }

    nonisolated private static func fetchData(_ url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
