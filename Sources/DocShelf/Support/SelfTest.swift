import AppKit
import SwiftUI

/// End-to-end smoke test: `DocShelf --selftest [DocsetName]`.
/// Runs the real pipeline (catalog → download → extract → index → search → render) and exits.
@MainActor
enum SelfTest {
    static var isRequested: Bool {
        ["--selftest", "--snapshot", "--autoupdate-test"].contains { CommandLine.arguments.contains($0) }
    }

    /// `DocShelf --autoupdate-test`: installs a small cheatsheet, fakes an old version and
    /// checks that the update check replaces it on its own. Removes it afterwards.
    static func autoUpdateTest(_ app: AppModel) async {
        func log(_ s: String) { print("[autoupdate] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        func waitForDownloads() async {
            let start = Date()
            while !app.downloads.activeJobs.isEmpty {
                if let failed = app.downloads.activeJobs.first(where: { if case .failed = $0.phase { true } else { false } }) {
                    fail("download failed: \(failed.phase)")
                }
                if Date().timeIntervalSince(start) > 300 { fail("timed out") }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }

        app.library.scan()
        await app.catalog.refresh()
        guard let entry = app.catalog.entry(named: "Vim_Cheatsheet") else { fail("Vim_Cheatsheet not in catalog") }
        let alreadyInstalled = app.installed(entry) != nil
        if !alreadyInstalled {
            app.downloads.download(entry)
            await waitForDownloads()
        }
        guard let docset = app.installed(entry) else { fail("not installed") }

        // Pretend the installed copy is old.
        let metaURL = docset.folderURL.appendingPathComponent("meta.json")
        guard var json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: metaURL))) as? [String: Any] else { fail("no meta.json") }
        json["version"] = "0.0.1"
        try? JSONSerialization.data(withJSONObject: json).write(to: metaURL)
        app.library.scan()
        log("faked installed version 0.0.1 → hasUpdate=\(app.hasUpdate(entry)), catalog has \(entry.version)")
        if !app.hasUpdate(entry) { fail("update not detected") }

        app.autoUpdate = true
        await app.checkForUpdates()
        log("check started: jobs=\(app.downloads.activeJobs.map(\.id))")
        if app.downloads.job(for: entry) == nil { fail("auto-update did not start a download") }
        await waitForDownloads()

        let version = app.installed(entry)?.version ?? "nil"
        log("after auto-update: installed=\(version) hasUpdate=\(app.hasUpdate(entry)) notices=\(app.notices.map(\.text))")
        if version != entry.version || app.notices.isEmpty { fail("version not updated or no notice") }

        if !alreadyInstalled, let docset = app.installed(entry) { app.remove(docset) }
        log("PASS")
        exit(0)
    }

    /// `DocShelf --snapshot <dir>`: renders key views per theme to PNGs for visual review.
    static func snapshots(_ app: AppModel, to dir: URL) async {
        app.library.scan()
        await app.catalog.loadCached()
        await app.search.reindex(app.library.docsets)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Host the real window offscreen and capture it in a few states.
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 1320, height: 840),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ContentView().environment(app))
        window.contentView = host
        window.orderFrontRegardless()
        func capture(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(1500))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }
        app.route = .home
        await capture("1-home")
        app.query = "open"
        await capture("2-search")
        app.searchScope = app.library.docsets.first { $0.id == "Python" }?.id
        await capture("3-search-scoped")
        if let hit = app.search.hits.first { app.open(hit) }
        app.reader.setSystemDark(true)
        await capture("4-reader")
        app.query = ""
        app.searchScope = nil
        app.route = .catalog
        await capture("5-catalog")
        app.route = .home
        await capture("6-home-again")
        print("[snapshot] wrote to \(dir.path)")
        exit(0)
    }

    static func run(_ app: AppModel) async {
        let args = CommandLine.arguments
        if args.contains("--autoupdate-test") { return await autoUpdateTest(app) }
        if let i = args.firstIndex(of: "--snapshot") {
            let dir = args.indices.contains(i + 1) ? args[i + 1] : NSTemporaryDirectory() + "docshelf-snapshots"
            return await snapshots(app, to: URL(fileURLWithPath: dir))
        }
        let name = args.firstIndex(of: "--selftest").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } ?? "Bash"
        func log(_ s: String) { print("[selftest] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }

        app.library.scan()
        await app.catalog.refresh()
        log("catalog: \(app.catalog.entries.count) entries, error: \(app.catalog.lastError ?? "none")")
        guard let entry = app.catalog.entry(named: name) else { fail("\(name) not in catalog") }
        log("entry: \(entry.title) \(entry.version) kind=\(entry.kind) url=\(entry.downloadURLs.first?.absoluteString ?? "-")")

        let start = Date()
        app.downloads.download(entry)
        while app.downloads.job(for: entry) != nil {
            if case let .failed(msg) = app.downloads.job(for: entry)?.phase { fail("download: \(msg)") }
            try? await Task.sleep(for: .milliseconds(200))
            if Date().timeIntervalSince(start) > 600 { fail("download timed out") }
        }
        guard let docset = app.installed(entry) else { fail("not installed after download") }
        log("installed in \(String(format: "%.1f", Date().timeIntervalSince(start)))s at \(docset.folderURL.path)")

        await app.search.reindex(app.library.docsets)
        log("indexed: \(app.search.entryCounts[docset.id] ?? 0) entries")

        for query in [docset.title.prefix(3).lowercased(), "\(docset.keywords.first ?? ""):a"] {
            app.search.search(String(query))
            try? await Task.sleep(for: .milliseconds(400))
            log("search '\(query)': \(app.search.hits.count) hits, scope=\(app.search.scopedDocsetIDs)")
            for hit in app.search.hits.prefix(5) { log("   \(hit.type.padding(toLength: 10, withPad: " ", startingAt: 0)) \(hit.name)  [\(hit.score)]") }
        }

        // Grouping by language, picking a language, and the "py:" token.
        func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
        app.searchScope = nil
        app.query = "e"
        await settle()
        log("grouped 'e': \(app.search.groups.map { "\($0.docsetID)(\($0.hits.count)/\($0.total))" }) grouped=\(app.search.isGrouped)")
        for docset in app.library.docsets {
            log("   color \(docset.id): \(NSColor(app.color(forDocsetID: docset.id)).usingColorSpace(.sRGB).map { String(format: "#%02X%02X%02X", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? "?")")
        }
        app.query = ""
        let keyword = docset.keywords.min { $0.count < $1.count } ?? docset.id.lowercased()
        app.query = "\(keyword):e"
        await settle()
        let scopedOK = app.searchScope == docset.id && app.query == "e" && app.search.hits.allSatisfy { $0.docsetID == docset.id }
        log("typed '\(keyword):e' → scope=\(app.searchScope ?? "nil") query='\(app.query)' hits=\(app.search.hits.count) allInScope=\(scopedOK)")
        if !scopedOK || app.search.hits.isEmpty { fail("scope token") }
        app.searchScope = nil
        await settle()
        log("cleared scope → groups=\(app.search.groups.count) hits=\(app.search.hits.count)")
        app.query = ""

        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        for target in [app.search.hits.first.map { ($0.docsetID, $0.path) }, (docset.id, docset.indexPagePath ?? "index.html")] {
            guard let (id, path) = target else { continue }
            app.reader.open(docsetID: id, path: path)
            try? await Task.sleep(for: .milliseconds(300))
            while app.reader.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
            let text = (try? await app.reader.webView.evaluateJavaScript("document.body ? document.body.innerText.length : -1")) as? Int ?? -1
            log("render \(path): title='\(app.reader.pageTitle)' textLength=\(text) docset=\(app.reader.currentDocsetID ?? "nil")")
            if text <= 0 { fail("page rendered empty") }
        }

        // Reader polish: injected style, outline feed, dark pages, find in page.
        let webView = app.reader.webView!
        func pageJS(_ js: String) async -> Any? { try? await webView.evaluateJavaScript(js) }
        let styleLength = await pageJS("(document.getElementById('docshelf-style') || {textContent: ''}).textContent.length") as? Int ?? -1
        log("style injected: \(styleLength) chars, outline: \(app.reader.outline.count) headings \(app.reader.outline.prefix(3).map(\.text))")
        if styleLength <= 0 { fail("reader style not injected") }

        // Theme recoloring: the most common rendered pixel should be the theme's paper color.
        func dominantPixel() async -> String {
            let image: NSImage? = await withCheckedContinuation { cont in
                webView.takeSnapshot(with: nil) { image, _ in cont.resume(returning: image) }
            }
            guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return "?" }
            var counts: [String: Int] = [:]
            for x in stride(from: 0, to: rep.pixelsWide, by: 7) {
                for y in stride(from: 0, to: rep.pixelsHigh, by: 7) {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    counts[String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255)), default: 0] += 1
                }
            }
            return counts.max { $0.value < $1.value }?.key ?? "?"
        }
        let theme = ThemeStore.shared.current
        app.reader.themePages = true
        try? await Task.sleep(for: .milliseconds(400))
        let themed = await pageJS("document.documentElement.classList.contains('ds-themed')") as? Bool ?? false
        let expected = theme.pageColors(systemDark: true).map { String(format: "%06X", $0.paper) } ?? "-"
        log("theme \(theme.name): ds-themed=\(themed) dominant=#\(await dominantPixel()) expected≈#\(expected)")
        if !themed { fail("theme recolor not applied") }
        app.reader.themePages = false
        try? await Task.sleep(for: .milliseconds(400))
        let untouched = await pageJS("document.documentElement.classList.contains('ds-themed')") as? Bool ?? true
        log("match pages off → ds-themed=\(untouched), dominant=#\(await dominantPixel())")
        if untouched { fail("theme toggle off") }
        app.reader.themePages = true

        app.reader.enhancedStyling = false
        try? await Task.sleep(for: .milliseconds(300))
        let originalLength = await pageJS("document.getElementById('docshelf-style').textContent.length") as? Int ?? -1
        app.reader.enhancedStyling = true
        log("original style: \(originalLength) chars (polished: \(styleLength))")

        app.reader.findText = "the"
        app.reader.isFindVisible = true
        app.reader.find()
        try? await Task.sleep(for: .milliseconds(500))
        log("find 'the': matched=\(String(describing: app.reader.findMatched))")
        if app.reader.findMatched != true { fail("find in page") }
        app.reader.hideFind()
        log("PASS")
        exit(0)
    }
}
