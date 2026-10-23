import AppKit
import SwiftUI

/// End-to-end smoke test: `DocShelf --selftest [DocsetName]`.
/// Runs the real pipeline (catalog → download → extract → index → search → render) and exits.
@MainActor
enum SelfTest {
    static var isRequested: Bool {
        ["--selftest", "--snapshot", "--autoupdate-test", "--features-test", "--crates-test", "--outline-test", "--themes-test", "--copy-test"].contains { CommandLine.arguments.contains($0) }
    }

    /// `DocShelf --crates-test`: Cargo project parsing, crate doc builds (tracked + pinned),
    /// search, rendering and the crates.io update path. Removes what it installed.
    static func cratesTest(_ app: AppModel) async {
        func log(_ s: String) { print("[crates] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        func check(_ ok: Bool, _ what: String) { if !ok { fail(what) } }
        func waitBuilds() async {
            let start = Date()
            while !app.crates.jobs.isEmpty {
                if let failed = app.crates.jobs.first(where: { if case .failed = $0.phase { true } else { false } }) {
                    fail("build failed: \(failed.request.crate): \(failed.phase)")
                }
                if Date().timeIntervalSince(start) > 600 { fail("build timed out") }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }

        // 1. Cargo project parsing.
        let project = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("docshelf-cargo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: project.appendingPathComponent("member"), withIntermediateDirectories: true)
        try? """
        [workspace]
        members = ["member"]

        [workspace.dependencies]
        tokio = { version = "1", features = ["full"] }
        """.write(to: project.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
        try? """
        [package]
        name = "member"
        version = "0.1.0"

        [dependencies]
        tokio.workspace = true
        serde = { version = "1.0", features = ["derive"] }
        json = { package = "serde_json", version = "1" }
        local-thing = { path = "../local" }
        anyhow = "1"   # comment

        [dependencies.axum]
        version = "0.8"

        [dev-dependencies]
        insta = "1"
        """.write(to: project.appendingPathComponent("member/Cargo.toml"), atomically: true, encoding: .utf8)
        try? """
        [[package]]
        name = "serde"
        version = "1.0.219"
        source = "registry+https://github.com/rust-lang/crates.io-index"

        [[package]]
        name = "serde"
        version = "1.0.100"
        source = "registry+https://github.com/rust-lang/crates.io-index"

        [[package]]
        name = "member"
        version = "0.1.0"
        """.write(to: project.appendingPathComponent("Cargo.lock"), atomically: true, encoding: .utf8)
        let deps = CargoProject.dependencies(in: project)
        log("parsed deps: \(deps.map { "\($0.name)@\($0.lockedVersion ?? "-")" })")
        check(Set(deps.map(\.name)) == ["anyhow", "axum", "insta", "serde", "serde_json", "tokio"], "dependency names")
        check(deps.first { $0.name == "serde" }?.lockedVersion == "1.0.219", "highest locked version")
        try? FileManager.default.removeItem(at: project)

        // 2. Builds.
        check(app.crates.isCargoAvailable, "cargo available")
        app.library.scan()
        await app.catalog.loadCached()
        let hadAxum = app.installedCrate("axum") != nil
        let start = Date()
        app.crates.build(.init(crate: "axum", version: nil, pinned: false))
        app.crates.build(.init(crate: "itoa", version: "1.0.10", pinned: true))
        await waitBuilds()
        log("builds took \(Int(Date().timeIntervalSince(start)))s, notices=\(app.notices.map(\.text))")
        guard let axum = app.installedCrate("axum"), let itoa = app.library.docset(id: "rs-itoa@1.0.10") else {
            fail("not installed: \(app.library.docsets.map(\.id))")
        }
        log("installed \(axum.title) \(axum.version ?? "") kind=\(axum.meta?.kind.rawValue ?? "-") | \(itoa.title) pinned=\(itoa.isPinned)")
        check(axum.meta?.kind == .package && !axum.isPinned && itoa.isPinned, "crate metadata")

        // 3. Index + search.
        await app.search.reindex(app.library.docsets)
        log("entries: axum=\(app.search.entryCounts[axum.id] ?? 0) itoa=\(app.search.entryCounts[itoa.id] ?? 0)")
        app.query = "axum:Router"
        try? await Task.sleep(for: .milliseconds(500))
        log("axum:Router → scope=\(app.searchScope ?? "nil") top: \(app.search.hits.prefix(5).map { "\($0.name) [\($0.type)]" })")
        check(app.searchScope == axum.id, "axum: scope token")
        check(app.search.hits.contains { $0.name == "axum::Router" && $0.type == "Struct" }, "axum::Router indexed")
        app.query = "route"
        try? await Task.sleep(for: .milliseconds(500))
        check(app.search.hits.contains { $0.name.hasSuffix("Router::route") && $0.type == "Method" }, "methods indexed")
        check(!app.search.hits.contains { $0.name.hasSuffix("::vzip") }, "blanket impl noise excluded")
        app.searchScope = nil
        app.query = ""

        // 4. Render.
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        app.open(axum)
        try? await Task.sleep(for: .milliseconds(500))
        while app.reader.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
        let length = (try? await app.reader.webView.evaluateJavaScript("document.body.innerText.length")) as? Int ?? -1
        log("rendered '\(app.reader.pageTitle)' textLength=\(length)")
        check(length > 500, "crate index page renders")

        // 5. Update path: pretend the installed axum is old.
        let metaURL = axum.folderURL.appendingPathComponent("meta.json")
        if var json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: metaURL))) as? [String: Any] {
            json["version"] = "0.0.1"
            try? JSONSerialization.data(withJSONObject: json).write(to: metaURL)
        }
        app.library.scan()
        app.autoUpdate = true
        await app.checkForUpdates()
        log("update check queued: \(app.crates.jobs.map(\.request.crate))")
        check(app.crates.job(for: "axum") != nil, "outdated crate queued for rebuild")
        await waitBuilds()
        log("after update: axum \(app.installedCrate("axum")?.version ?? "nil"), notices=\(app.notices.map(\.text))")
        check(app.installedCrate("axum")?.version != "0.0.1", "crate updated")

        // Cleanup
        if let itoa = app.library.docset(id: "rs-itoa@1.0.10") { app.remove(itoa) }
        if !hadAxum, let axum = app.installedCrate("axum") { app.remove(axum) }
        log("PASS")
        exit(0)
    }

    /// `DocShelf --outline-test <docsetID> [--page=<path>]`: checks "On This Page" on a real page:
    /// which headings are listed, that clicking scrolls to them, and that tracking follows.
    static func outlineTest(_ app: AppModel) async {
        func log(_ s: String) { print("[outline] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        let args = CommandLine.arguments
        let i = args.firstIndex(of: "--outline-test")!
        let id = args.indices.contains(i + 1) ? args[i + 1] : "rs-axum"
        app.library.scan()
        guard let docset = app.library.docset(id: id) else { fail("\(id) not installed") }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1100, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        window.orderFrontRegardless()
        // `--page=<path>`: a bare path argument would make AppKit treat it as a file to open.
        if let page = args.first(where: { $0.hasPrefix("--page=") })?.dropFirst(7) {
            app.reader.open(docsetID: id, path: String(page))
        } else {
            app.reader.openIndex(of: docset)
        }
        try? await Task.sleep(for: .milliseconds(800))
        let loadStart = Date()
        while app.reader.isLoading && Date().timeIntervalSince(loadStart) < 15 { try? await Task.sleep(for: .milliseconds(100)) }
        log("load: isLoading=\(app.reader.isLoading) progress=\(app.reader.progress) url=\(app.reader.currentURL?.absoluteString ?? "nil")")
        try? await Task.sleep(for: .milliseconds(800))
        let items = app.reader.outline
        let layout = (try? await app.reader.webView.evaluateJavaScript(
            "(() => { const s = document.querySelector('body.rustdoc nav.sidebar'); const m = document.querySelector('main'); return JSON.stringify({ rustdoc: !!document.querySelector('body.rustdoc'), sidebar: s ? getComputedStyle(s).display : 'none', mainLeft: m ? Math.round(m.getBoundingClientRect().left) : -1 }) })()"
        )) as? String ?? "?"
        log("layout: \(layout)")
        let state = (try? await app.reader.webView.evaluateJavaScript(
            "JSON.stringify({ htmlClass: document.documentElement.className, dataTheme: document.documentElement.getAttribute('data-theme'), bodyBg: getComputedStyle(document.body).backgroundColor, bodyColor: getComputedStyle(document.body).color, htmlFilter: getComputedStyle(document.documentElement).filter, keyword: (() => { const k = document.querySelector('.hljs-keyword, .kw'); return k ? getComputedStyle(k).color : null })(), codeBg: (() => { const c = document.querySelector('pre code.hljs, pre.rust, .hljs'); return c ? getComputedStyle(c).backgroundColor : null })(), filterSvg: !!document.getElementById('ds-page'), themeLinks: [...document.querySelectorAll('link[rel=stylesheet]')].map(l => l.href.split('/').pop() + (l.disabled ? ':off' : '')).join(',') })"
        )) as? String ?? "?"
        log("page state: \(state)")
        let vars = (try? await app.reader.webView.evaluateJavaScript(
            "(() => { const r = getComputedStyle(document.documentElement), b = getComputedStyle(document.body); const rules = []; for (const sheet of document.styleSheets) { try { for (const rule of sheet.cssRules) { if (rule.selectorText && /(^|,)\\s*(body|html|:root)\\b/.test(rule.selectorText) && /background/.test(rule.cssText)) rules.push((sheet.href || 'inline').split('/').pop() + ' :: ' + rule.cssText.slice(0, 140)); } } catch (e) { rules.push('unreadable ' + sheet.href); } } return JSON.stringify({ rootMainBg: r.getPropertyValue('--main-background-color'), bodyMainBg: b.getPropertyValue('--main-background-color'), rules }) })()"
        )) as? String ?? "?"
        log("vars: \(vars)")
        if layout.contains("\"rustdoc\":true") && !layout.contains("\"sidebar\":\"none\"") { fail("rustdoc sidebar still visible") }
        log("page '\(app.reader.pageTitle)': \(items.count) headings")
        for item in items.prefix(12) { log("   [\(item.index)] h\(item.level) \(item.text)") }
        guard !items.isEmpty else { fail("no headings") }
        guard items.count > 3 else { log("PASS (only \(items.count) heading(s), nothing to scroll)"); exit(0) }
        if items.contains(where: { $0.text.contains("§") || $0.text.contains("Copy item path") }) { fail("labels contain anchors/buttons") }

        for target in [items[items.count / 2], items[items.count - 2]] {
            app.reader.scrollTo(target)
            try? await Task.sleep(for: .milliseconds(1200))
            let top = (try? await app.reader.webView.evaluateJavaScript(
                "(() => { const h = [...document.querySelectorAll('[data-ds-outline]')][\(target.index)]; return h ? Math.round(h.getBoundingClientRect().top) : -9999 })()"
            )) as? Int ?? -9999
            let atBottom = (try? await app.reader.webView.evaluateJavaScript(
                "(() => { const s = document.scrollingElement; return s.scrollTop + innerHeight >= s.scrollHeight - 4 })()"
            )) as? Bool ?? false
            log("scrollTo '\(target.text)' → heading top=\(top)px atBottom=\(atBottom), active=\(app.reader.activeHeading) (want \(target.index))")
            if top < -5 || (top > 120 && !atBottom) { fail("did not scroll to heading") }
            if app.reader.activeHeading != target.index { fail("active heading not tracked") }
        }
        log("PASS")
        exit(0)
    }

    /// `DocShelf --themes-test`: switches through every theme and checks the app's light/dark
    /// appearance follows while the doc page (Java) keeps its original colors.
    static func themesTest(_ app: AppModel) async {
        func log(_ s: String) { print("[themes] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        app.library.scan()
        guard let java = app.library.docset(id: "Java") else { fail("Java docset not installed") }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        window.orderFrontRegardless()
        app.open(java)
        try? await Task.sleep(for: .milliseconds(800))
        while app.reader.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
        let saved = ThemeStore.shared.current
        var first: UInt32?
        for theme in Theme.all {
            ThemeStore.shared.current = theme
            try? await Task.sleep(for: .milliseconds(600))
            let image: NSImage? = await withCheckedContinuation { cont in
                app.reader.webView.takeSnapshot(with: nil) { image, _ in cont.resume(returning: image) }
            }
            guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { fail("no snapshot") }
            var counts: [UInt32: Int] = [:]
            for x in stride(from: 0, to: rep.pixelsWide, by: 9) {
                for y in stride(from: 0, to: rep.pixelsHigh, by: 9) {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let hex = UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255)
                    counts[hex, default: 0] += 1
                }
            }
            let dominant = counts.max { $0.value < $1.value }?.key ?? 0
            if first == nil { first = dominant }
            let appearance = NSApp.appearance?.name.rawValue ?? "nil"
            log("\(theme.name.padding(toLength: 18, withPad: " ", startingAt: 0)) page #\(String(format: "%06X", dominant)) appearance=\(appearance)")
            if dominant != first { fail("\(theme.name): page colors changed") }
            if (appearance == NSAppearance.Name.darkAqua.rawValue) != theme.isDark { fail("\(theme.name): wrong appearance") }
        }
        ThemeStore.shared.current = saved
        log("PASS")
        exit(0)
    }

    /// `DocShelf --copy-test <docsetID> [--page=<path>]`: copy buttons on every code block, native ones
    /// hidden, and clicking copies the block's visible code. Restores your clipboard afterwards.
    static func copyTest(_ app: AppModel) async {
        func log(_ s: String) { print("[copy] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        let args = CommandLine.arguments
        let i = args.firstIndex(of: "--copy-test")!
        let id = args.indices.contains(i + 1) ? args[i + 1] : "rs-axum"
        app.library.scan()
        guard let docset = app.library.docset(id: id) else { fail("\(id) not installed") }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1100, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        window.orderFrontRegardless()
        if let page = args.first(where: { $0.hasPrefix("--page=") })?.dropFirst(7) {
            app.reader.open(docsetID: id, path: String(page))
        } else {
            app.reader.openIndex(of: docset)
        }
        try? await Task.sleep(for: .milliseconds(800))
        while app.reader.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(1500))
        let web = app.reader.webView!
        func js(_ code: String) async -> Any? { try? await web.evaluateJavaScript(code) }

        let counts = await js("""
        JSON.stringify({
          pres: [...document.querySelectorAll('pre')].filter(p => p.textContent.trim() && p.closest('pre') === p).length,
          buttons: document.querySelectorAll('pre > .ds-copy').length,
          nativeVisible: [...document.querySelectorAll('.clip-button, pre > .buttons, .example-wrap .button-holder, .example-wrap .copy-button, button.copybtn')]
            .filter(el => getComputedStyle(el).display !== 'none').length,
          buttonStyle: (() => { const b = document.querySelector('.ds-copy'); if (!b) return null; const r = b.getBoundingClientRect(), p = b.parentElement.getBoundingClientRect(); return { fromTop: Math.round(r.top - p.top), fromRight: Math.round(p.right - r.right), w: Math.round(r.width) }; })()
        })
        """) as? String ?? "?"
        log("page '\(app.reader.pageTitle)': \(counts)")
        guard counts.contains("\"buttons\":"), let data = counts.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pres = info["pres"] as? Int, let buttons = info["buttons"] as? Int, let native = info["nativeVisible"] as? Int
        else { fail("could not read page state") }
        if pres == 0 { fail("no code blocks on this page") }
        if buttons != pres { fail("\(buttons) buttons for \(pres) code blocks") }
        if native != 0 { fail("\(native) native copy buttons still visible") }

        // Click the first button and compare the clipboard with the block's visible text.
        let saved = NSPasteboard.general.string(forType: .string)
        NSPasteboard.general.clearContents()
        let expected = await js("""
        (() => { const pre = document.querySelector('pre[data-ds-copy]'); const b = pre.querySelector('.ds-copy'); b.style.display = 'none';
                 const t = pre.innerText.replace(/\\n+$/, ''); b.style.display = ''; b.click(); return t; })()
        """) as? String ?? ""
        try? await Task.sleep(for: .milliseconds(400))
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        let feedback = await js("document.querySelector('pre[data-ds-copy] .ds-copy').classList.contains('ds-copied')") as? Bool ?? false
        NSPasteboard.general.clearContents()
        if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        log("copied \(copied.count) chars, first line: '\(copied.split(separator: "\n").first ?? "")', feedback=\(feedback)")
        if copied.isEmpty { fail("nothing copied") }
        if copied.trimmingCharacters(in: .whitespacesAndNewlines) != expected.trimmingCharacters(in: .whitespacesAndNewlines) {
            log("expected: \(expected.prefix(200))")
            log("copied:   \(copied.prefix(200))")
            fail("copied text differs from the visible code")
        }
        if !feedback { fail("no Copied feedback") }
        log("PASS")
        exit(0)
    }

    /// A clean temporary bookmarks/history file for each test run.
    nonisolated static func freshUserDataFile() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("docshelf-selftest-userdata.json")
        try? FileManager.default.removeItem(at: url)
        return url
    }

    /// `DocShelf --features-test`: specific versions, tabs, split view, recents and bookmarks.
    /// Installs Bourbon (40 KB) latest + 6.0.0 and removes them afterwards.
    static func featuresTest(_ app: AppModel) async {
        func log(_ s: String) { print("[features] \(s)"); fflush(stdout) }
        func fail(_ s: String) -> Never { log("FAIL: \(s)"); exit(1) }
        func check(_ ok: Bool, _ what: String) { if !ok { fail(what) } }
        func waitDownloads() async {
            let start = Date()
            while !app.downloads.activeJobs.isEmpty {
                if app.downloads.activeJobs.contains(where: { if case .failed = $0.phase { true } else { false } }) {
                    fail("download failed: \(app.downloads.activeJobs.map(\.phase))")
                }
                if Date().timeIntervalSince(start) > 300 { fail("download timed out") }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        func waitLoaded(_ tab: ReaderModel) async {
            try? await Task.sleep(for: .milliseconds(300))
            let start = Date()
            while tab.isLoading && Date().timeIntervalSince(start) < 10 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(200))
        }

        app.library.scan()
        await app.catalog.refresh()
        guard let entry = app.catalog.entry(named: "Bourbon") else { fail("Bourbon not in catalog") }
        log("Bourbon latest \(entry.version), other versions: \(entry.otherVersions.map(\.version))")
        guard let old = entry.otherVersions.first(where: { $0.version == "6.0.0" }) else { fail("6.0.0 not listed") }
        log("6.0.0 url: \(old.url)")

        let hadLatest = app.installed(entry) != nil
        app.downloads.download(entry)
        app.downloads.download(entry.pinned(old))
        await waitDownloads()
        await app.search.reindex(app.library.docsets)

        guard let latest = app.library.docset(id: "Bourbon"), let pinned = app.library.docset(id: "Bourbon@6.0.0") else {
            fail("versions not both installed: \(app.library.docsets.map(\.id))")
        }
        log("installed: \(latest.title) \(latest.version ?? "") | \(pinned.title) pinned=\(pinned.isPinned) catalogName=\(pinned.catalogName)")
        check(pinned.isPinned && pinned.catalogName == "Bourbon" && pinned.version == "6.0.0", "pinned metadata")
        check(!app.library.hasUpdate(pinned, in: app.catalog), "pinned version must not offer updates")
        check(!app.updatableEntries.contains { $0.name == "Bourbon@6.0.0" }, "pinned excluded from auto-update")
        check(app.color(forDocsetID: pinned.id) == app.color(forDocsetID: latest.id), "pinned shares language color")
        log("entries: latest=\(app.search.entryCounts["Bourbon"] ?? 0) pinned=\(app.search.entryCounts["Bourbon@6.0.0"] ?? 0)")

        // Tabs
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.reader.webView
        app.open(latest)
        await waitLoaded(app.reader)
        log("tab 1: '\(app.reader.pageTitle)' recents=\(app.userData.recents.map(\.title))")
        check(app.userData.recents.first?.docsetID == "Bourbon", "recent visit recorded")

        if let page = app.reader.currentPage { app.userData.toggleBookmark(page) }
        check(app.userData.isBookmarked(app.reader.currentPage), "bookmark added")

        app.open(pinned, in: .newTab)
        await waitLoaded(app.reader)
        log("after new tab: tabs=\(app.tabs.tabs.count) focused=\(app.reader.currentDocsetID ?? "nil") recents=\(app.userData.recents.count)")
        check(app.tabs.tabs.count == 2 && app.reader.currentDocsetID == "Bourbon@6.0.0", "new tab opened and focused")

        app.tabs.selectNext(1)
        check(app.reader.currentDocsetID == "Bourbon", "next tab cycles")

        // Link opened via ⌘-click / target=_blank.
        if let url = app.reader.currentURL { app.reader.onOpenInNewTab?(url) }
        check(app.tabs.tabs.count == 3, "open-in-new-tab callback")

        app.tabs.toggleSplit()
        log("split: isSplit=\(app.tabs.isSplit) primary=\(app.tabs.primary.currentDocsetID ?? "-") secondary=\(app.tabs.secondary?.currentDocsetID ?? "-")")
        check(app.tabs.isSplit && app.tabs.focusedID == app.tabs.secondaryID, "split view opens with focus on right pane")
        app.open(latest, in: .split)
        await waitLoaded(app.reader)
        check(app.tabs.isSplit, "open in split keeps split")
        app.tabs.toggleSplit()
        check(!app.tabs.isSplit, "split closes")

        while app.tabs.tabs.count > 1 { app.tabs.close(app.reader) }
        check(app.tabs.close(app.reader) == false && !app.reader.hasPage, "closing last tab clears it")
        log("tabs after closing: \(app.tabs.tabs.count), hasPage=\(app.reader.hasPage)")

        // Cleanup
        app.remove(pinned)
        if !hadLatest, let latest = app.library.docset(id: "Bourbon") { app.remove(latest) }
        check(app.userData.bookmarks.allSatisfy { app.library.docset(id: $0.docsetID) != nil }, "bookmarks pruned with docset")
        log("PASS")
        exit(0)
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
        if app.search.hits.count > 3 { app.open(app.search.hits[3], in: .split) }
        await capture("4b-split")
        app.tabs.toggleSplit()
        app.query = ""
        app.searchScope = nil
        app.route = .catalog
        await capture("5-catalog")
        app.route = .home
        await capture("6-home-again")

        // Every theme: the reader on a light doc page, then the Settings window once.
        let saved = ThemeStore.shared.current
        if let java = app.library.docset(id: "Java") { app.open(java) }
        for theme in Theme.all {
            ThemeStore.shared.current = theme
            await capture("theme-\(theme.id)")
        }
        ThemeStore.shared.current = saved
        let settingsWindow = NSWindow(contentRect: NSRect(x: -6000, y: 0, width: 680, height: 640),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        let settingsHost = NSHostingView(rootView: SettingsView().environment(app))
        settingsWindow.contentView = settingsHost
        settingsWindow.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(1500))
        if let rep = settingsHost.bitmapImageRepForCachingDisplay(in: settingsHost.bounds) {
            settingsHost.cacheDisplay(in: settingsHost.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("settings.png"))
        }
        print("[snapshot] wrote to \(dir.path)")
        exit(0)
    }

    static func run(_ app: AppModel) async {
        let args = CommandLine.arguments
        if args.contains("--autoupdate-test") { return await autoUpdateTest(app) }
        if args.contains("--features-test") { return await featuresTest(app) }
        if args.contains("--crates-test") { return await cratesTest(app) }
        if args.contains("--outline-test") { return await outlineTest(app) }
        if args.contains("--themes-test") { return await themesTest(app) }
        if args.contains("--copy-test") { return await copyTest(app) }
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
        let kinds = Dictionary(grouping: app.catalog.entries, by: \.kind).mapValues(\.count)
        log("catalog kinds: official=\(kinds[.official] ?? 0) community=\(kinds[.contributed] ?? 0) cheatsheets=\(kinds[.cheatsheet] ?? 0)")
        if CatalogEntry.Kind.feedKinds.contains(where: { (kinds[$0] ?? 0) == 0 }) { fail("a catalog section is empty") }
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
        // Docs keep their original colors: switching the app theme must not change the page.
        let savedTheme = ThemeStore.shared.current
        ThemeStore.shared.current = .shelf
        try? await Task.sleep(for: .milliseconds(500))
        let before = await dominantPixel()
        ThemeStore.shared.current = .gruvboxDarkHard
        try? await Task.sleep(for: .milliseconds(500))
        let after = await dominantPixel()
        ThemeStore.shared.current = savedTheme
        let leftovers = await pageJS("!!document.getElementById('docshelf-filters') || document.documentElement.classList.contains('ds-themed')") as? Bool ?? true
        log("original colors: page #\(before) under Shelf, #\(after) under Gruvbox, recolor leftovers=\(leftovers)")
        if before != after || leftovers { fail("page colors changed with the app theme") }

        ReaderSettings.shared.enhancedStyling = false
        try? await Task.sleep(for: .milliseconds(300))
        let originalLength = await pageJS("document.getElementById('docshelf-style').textContent.length") as? Int ?? -1
        ReaderSettings.shared.enhancedStyling = true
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
