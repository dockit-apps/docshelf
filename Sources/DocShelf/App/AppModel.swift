import AppKit
import Observation

enum Route: Hashable {
    case home, catalog, reader
}

/// Root state shared by every view.
@Observable
@MainActor
final class AppModel {
    let catalog = CatalogService()
    let library = DocsetLibrary()
    let downloads = DownloadManager()
    let search = SearchEngine()
    let reader: ReaderModel

    var route: Route = .home
    var query = "" {
        didSet {
            guard query != oldValue, !isRewritingQuery else { return }
            selectedHitID = nil
            if searchScope == nil, let (id, rest) = scopePrefix(in: query) {
                // Typing "py:" turns into a Python scope token.
                isRewritingQuery = true
                query = rest
                isRewritingQuery = false
                searchScope = id
                return
            }
            runSearch()
        }
    }
    /// Docset the search is limited to; nil searches everything.
    var searchScope: String? {
        didSet {
            guard searchScope != oldValue else { return }
            selectedHitID = nil
            runSearch()
        }
    }
    @ObservationIgnored private var isRewritingQuery = false
    var selectedHitID: SearchHit.ID?
    /// Bumped to ask the sidebar search field to take focus.
    var searchFocusRequest = 0

    /// Download newer versions of installed docsets automatically.
    var autoUpdate = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoUpdate, forKey: "autoUpdate")
            if autoUpdate { Task { await checkForUpdates() } }
        }
    }
    private(set) var lastUpdateCheck: Date?
    /// Short-lived messages such as "Updated Python to 3.15.1".
    private(set) var notices: [Notice] = []

    struct Notice: Identifiable {
        let id = UUID()
        let text: String
    }

    @ObservationIgnored private var updateLoop: Task<Void, Never>?
    /// How often to re-check the feeds while the app stays open.
    static let updateInterval: Duration = .seconds(6 * 60 * 60)

    init() {
        reader = ReaderModel(library: library)
        downloads.onExtracted = { [unowned self] entry, bundle in
            let previous = library.docset(id: entry.name)?.version
            try library.install(bundle: bundle, for: entry, icon: catalog.icon(for: entry))
            Task { await search.reindex(library.docsets) }
            if previous != nil {
                post("Updated \(entry.title)" + (entry.version.isEmpty ? "" : " to \(entry.version)"))
                if reader.currentDocsetID == entry.name { reader.reload() }
            }
        }
    }

    func start() async {
        if SelfTest.isRequested { return await SelfTest.run(self) }
        library.scan()
        async let index: Void = search.reindex(library.docsets)
        await catalog.loadCached()
        await checkForUpdates()
        await index
        updateLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.updateInterval)
                await self?.checkForUpdates(force: true)
            }
        }
    }

    // MARK: Updates

    /// Refreshes the catalog (when stale, or always with `force`) and, if auto-update is on,
    /// downloads every installed docset that has a newer version.
    func checkForUpdates(force: Bool = false) async {
        if force || catalog.isStale { await catalog.refresh() }
        lastUpdateCheck = Date()
        guard autoUpdate else { return }
        for entry in updatableEntries where downloads.job(for: entry) == nil {
            downloads.download(entry)
        }
    }

    func post(_ text: String) {
        let notice = Notice(text: text)
        notices.append(notice)
        Task {
            try? await Task.sleep(for: .seconds(6))
            notices.removeAll { $0.id == notice.id }
        }
    }

    // MARK: Navigation

    func open(_ hit: SearchHit) {
        reader.open(docsetID: hit.docsetID, path: hit.path)
        route = .reader
    }

    func open(_ docset: Docset) {
        reader.openIndex(of: docset)
        route = .reader
    }

    func focusSearch() { searchFocusRequest += 1 }

    func searchIn(_ docset: Docset?) {
        searchScope = docset?.id
        focusSearch()
    }

    private func runSearch() { search.search(query, scope: searchScope) }

    /// "py:join" → (Python, "join") when the keyword names exactly one installed docset.
    private func scopePrefix(in text: String) -> (String, String)? {
        guard let colon = text.firstIndex(of: ":"), colon != text.startIndex else { return nil }
        let keyword = text[..<colon].lowercased()
        guard keyword.allSatisfy({ $0.isLetter || $0.isNumber || "_.+#-".contains($0) }) else { return nil }
        let exact = library.docsets.filter { $0.keywords.contains(keyword) }
        let matches = exact.isEmpty ? library.docsets.filter { $0.keywords.contains { $0.hasPrefix(keyword) } } : exact
        let pick = matches.count == 1 ? matches[0] : matches.first { $0.id.lowercased() == keyword }
        guard let pick else { return nil }
        return (pick.id, String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
    }

    // MARK: Library helpers

    func installed(_ entry: CatalogEntry) -> Docset? { library.docset(id: entry.name) }

    func hasUpdate(_ entry: CatalogEntry) -> Bool {
        guard let meta = installed(entry)?.meta else { return false }
        return meta.version != entry.version || meta.revision != entry.revision
    }

    var updatableEntries: [CatalogEntry] {
        library.docsets.compactMap { catalog.entry(named: $0.id) }.filter(hasUpdate)
    }

    func remove(_ docset: Docset) {
        if reader.currentDocsetID == docset.id { route = .home }
        if searchScope == docset.id { searchScope = nil }
        library.remove(docset)
        Task { await search.reindex(library.docsets) }
    }

    func icon(for docset: Docset) -> NSImage? {
        docset.icon ?? catalog.entry(named: docset.id).flatMap(catalog.icon(for:))
    }

    func icon(forDocsetID id: String) -> NSImage? {
        library.docset(id: id).flatMap(icon(for:))
    }
}
