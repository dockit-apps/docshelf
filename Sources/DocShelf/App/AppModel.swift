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
    let crates = CrateBuilder()
    let search = SearchEngine()
    let tabs: ReaderTabs
    /// Self-tests use a throwaway file so they don't touch your real bookmarks/history.
    let userData = SelfTest.isRequested ? UserData(fileURL: SelfTest.freshUserDataFile()) : UserData()

    /// The focused reader tab.
    var reader: ReaderModel { tabs.current }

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
    /// Mirrors the sidebar search field's focus for AppKit key handling.
    @ObservationIgnored var isSearchFieldFocused = false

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
        tabs = ReaderTabs(library: library)
        ThemeStore.shared.onChange = { [weak tabs] in tabs?.tabs.forEach { $0.applyStyle() } }
        crates.onBuilt = { [unowned self] request, version, bundle in
            try installCrate(request, version: version, bundle: bundle)
        }
        tabs.onPageLoaded = { [weak userData] page in userData?.recordVisit(page) }
        downloads.onExtracted = { [unowned self] entry, bundle in
            let previous = entry.pinnedFrom == nil ? library.docset(id: entry.name)?.version : nil
            try library.install(bundle: bundle, for: entry, icon: catalog.icon(for: entry))
            Task { await search.reindex(library.docsets) }
            if previous != nil {
                post("Updated \(entry.title)" + (entry.version.isEmpty ? "" : " to \(entry.version)"))
                for tab in tabs.tabs where tab.currentDocsetID == entry.name { tab.reload() }
            }
        }
    }

    func start() async {
        if SelfTest.isRequested { return await SelfTest.run(self) }
        library.scan()
        userData.prune(keeping: Set(library.docsets.map(\.id)))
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
        await updateCrates()
    }

    // MARK: Rust crates

    func installedCrate(_ crate: String) -> Docset? { library.docset(id: CrateDocset.docsetName(for: crate)) }

    /// Rebuilds tracked (non-pinned) crate docs when crates.io has a newer version.
    private func updateCrates() async {
        let tracked = library.docsets.filter { $0.meta?.kind == .package && !$0.isPinned }
        for docset in tracked {
            guard let crate = CrateDocset.crateName(fromDocsetName: docset.catalogName),
                  crates.job(for: crate) == nil,
                  let latest = try? await CratesIO.info(crate).latest,
                  latest != docset.version else { continue }
            crates.build(.init(crate: crate, version: latest, pinned: false))
        }
    }

    private func installCrate(_ request: CrateBuilder.Request, version: String, bundle: URL) throws {
        let base = CrateDocset.docsetName(for: request.crate)
        let rust = catalog.entry(named: "Rust")
        let entry = CatalogEntry(
            name: request.pinned ? "\(base)@\(version)" : base,
            title: request.crate, version: version, revision: "0", kind: .package,
            iconBase64: rust?.iconBase64, size: nil,
            keywords: Array(Set([request.crate, request.crate.replacingOccurrences(of: "-", with: "_")])),
            urls: [], pinnedFrom: request.pinned ? base : nil
        )
        let previous = request.pinned ? nil : library.docset(id: base)?.version
        try library.install(bundle: bundle, for: entry, icon: rust.flatMap(catalog.icon(for:)))
        Task { await search.reindex(library.docsets) }
        if let previous, previous != version {
            post("Updated \(request.crate) to \(version)")
            for tab in tabs.tabs where tab.currentDocsetID == entry.name { tab.reload() }
        } else {
            post("Built docs for \(request.crate) \(version)")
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

    enum OpenTarget { case current, newTab, split }

    func open(_ hit: SearchHit, in target: OpenTarget = .current) {
        guard let url = DocsetSchemeHandler.url(docsetID: hit.docsetID, path: hit.path) else { return }
        open(url, in: target)
    }

    func open(_ page: PageRef, in target: OpenTarget = .current) {
        guard let url = DocsetSchemeHandler.url(docsetID: page.docsetID, path: page.path) else { return }
        open(url, in: target)
    }

    func open(_ docset: Docset, in target: OpenTarget = .current) {
        guard let url = DocsetSchemeHandler.url(docsetID: docset.id, path: docset.indexPagePath ?? "index.html") else { return }
        open(url, in: target)
    }

    func open(_ url: URL, in target: OpenTarget) {
        switch target {
        case .current: reader.load(url)
        case .newTab: tabs.openInNewTab(url)
        case .split: tabs.openInSplit(url)
        }
        route = .reader
    }

    func newTab() {
        tabs.newTab()
        route = .reader
        focusSearch()
    }

    /// ⌘W: closes the focused tab in the reader, otherwise the window.
    func closeTabOrWindow() {
        guard route == .reader else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        if !tabs.close(reader) { route = .home }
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
        library.docsets.filter { !$0.isPinned }.compactMap { catalog.entry(named: $0.id) }.filter(hasUpdate)
    }

    func remove(_ docset: Docset) {
        for tab in tabs.tabs where tab.currentDocsetID == docset.id { tabs.close(tab) }
        if !reader.hasPage && route == .reader { route = .home }
        if searchScope == docset.id { searchScope = nil }
        library.remove(docset)
        userData.prune(keeping: Set(library.docsets.map(\.id)))
        Task { await search.reindex(library.docsets) }
    }

    func icon(for docset: Docset) -> NSImage? {
        docset.icon ?? catalog.entry(named: docset.catalogName).flatMap(catalog.icon(for:))
    }

    func icon(forDocsetID id: String) -> NSImage? {
        library.docset(id: id).flatMap(icon(for:))
    }
}
