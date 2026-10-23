import AppKit
import Observation
import WebKit

struct OutlineItem: Identifiable, Hashable {
    let index: Int
    let level: Int
    let text: String
    var id: Int { index }
}

/// Owns the single documentation web view and mirrors its navigation state for SwiftUI.
@Observable
@MainActor
final class ReaderModel: NSObject {
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var pageTitle = ""
    private(set) var currentDocsetID: String?
    private(set) var isLoading = false
    private(set) var progress: Double = 0

    // Outline of the current page, fed by the injected page script.
    private(set) var outline: [OutlineItem] = []
    private(set) var activeHeading: Int = -1
    var showOutline = UserDefaults.standard.object(forKey: "reader.showOutline") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOutline, forKey: "reader.showOutline") }
    }

    // Reading options (persisted).
    var enhancedStyling = UserDefaults.standard.object(forKey: "reader.enhanced") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enhancedStyling, forKey: "reader.enhanced"); applyStyle() }
    }
    /// Recolor light doc pages to the current theme (or dark gray in System dark mode).
    var themePages = UserDefaults.standard.object(forKey: "reader.themePages") as? Bool ?? true {
        didSet { UserDefaults.standard.set(themePages, forKey: "reader.themePages"); applyStyle() }
    }
    private(set) var zoom: CGFloat = UserDefaults.standard.object(forKey: "reader.zoom") as? CGFloat ?? 1

    // Find in page.
    var isFindVisible = false
    var findText = ""
    private(set) var findMatched: Bool?

    @ObservationIgnored private(set) var webView: WKWebView!
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let library: DocsetLibrary
    @ObservationIgnored private var systemDark = false

    init(library: DocsetLibrary) {
        self.library = library
        super.init()

        let config = WKWebViewConfiguration()
        let handler = DocsetSchemeHandler { [weak library] id in
            MainActor.assumeIsolated { library?.docset(id: id)?.documentsURL }
        }
        config.setURLSchemeHandler(handler, forURLScheme: DocsetSchemeHandler.scheme)
        config.preferences.isElementFullscreenEnabled = true
        config.userContentController.add(ScriptMessageProxy(self), contentWorld: .defaultClient, name: "docshelf")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .white
        webView.pageZoom = zoom
        webView.wantsLayer = true
        webView.layer?.cornerRadius = 14
        webView.layer?.cornerCurve = .continuous
        webView.layer?.masksToBounds = true
        self.webView = webView

        observations = [
            webView.observe(\.canGoBack) { [weak self] wv, _ in Task { @MainActor in self?.canGoBack = wv.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] wv, _ in Task { @MainActor in self?.canGoForward = wv.canGoForward } },
            webView.observe(\.title) { [weak self] wv, _ in Task { @MainActor in self?.pageTitle = wv.title ?? "" } },
            webView.observe(\.isLoading) { [weak self] wv, _ in Task { @MainActor in self?.isLoading = wv.isLoading } },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in Task { @MainActor in self?.progress = wv.estimatedProgress } },
            webView.observe(\.url) { [weak self] wv, _ in
                Task { @MainActor in self?.currentDocsetID = DocsetSchemeHandler.docsetID(of: wv.url) }
            },
        ]

        installUserScript()
        installOfflineGuard(on: config)
    }

    /// Blocks every remote subresource so docs render exactly as they would offline.
    private func installOfflineGuard(on config: WKWebViewConfiguration) {
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "docshelf-offline", encodedContentRuleList: rules
        ) { list, _ in
            guard let list else { return }
            Task { @MainActor in config.userContentController.add(list) }
        }
    }

    // MARK: Styling

    private var pageColors: (paper: UInt32, ink: UInt32)? {
        let theme = ThemeStore.shared.current
        let dark = theme.scheme.map { $0 == .dark } ?? systemDark
        return themePages ? theme.pageColors(systemDark: dark) : nil
    }

    private var styleOptions: ReaderStyle.Options {
        .init(enhanced: enhancedStyling, map: pageColors.map { ReaderStyle.PageMap(paper: $0.paper, ink: $0.ink) })
    }

    /// (Re)installs the page script so the next page load picks up the current options.
    private func installUserScript() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(
            source: ReaderStyle.script(options: styleOptions),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
    }

    func applyStyle() {
        installUserScript()
        let options = (try? JSONEncoder().encode(styleOptions)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        webView.evaluateJavaScript("window.__docshelf && window.__docshelf.apply(\(options))", in: nil, in: .defaultClient)
    }

    func setSystemDark(_ dark: Bool) {
        guard dark != systemDark else { return }
        systemDark = dark
        applyStyle()
    }

    // MARK: Navigation

    func open(docsetID: String, path: String) {
        guard let url = DocsetSchemeHandler.url(docsetID: docsetID, path: path) else { return }
        webView.load(URLRequest(url: url))
    }

    func openIndex(of docset: Docset) {
        open(docsetID: docset.id, path: docset.indexPagePath ?? "index.html")
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }

    func scrollTo(_ item: OutlineItem) {
        webView.evaluateJavaScript("window.__docshelf && window.__docshelf.scrollTo(\(item.index))", in: nil, in: .defaultClient)
    }

    func zoom(by delta: CGFloat) { setZoom(zoom + delta) }
    func resetZoom() { setZoom(1) }

    private func setZoom(_ value: CGFloat) {
        zoom = max(0.5, min(3, (value * 10).rounded() / 10))
        webView.pageZoom = zoom
        UserDefaults.standard.set(zoom, forKey: "reader.zoom")
    }

    // MARK: Find in page

    func showFind() { isFindVisible = true }

    func hideFind() {
        isFindVisible = false
        findMatched = nil
        // An empty search clears WebKit's match highlight.
        webView.find("", configuration: WKFindConfiguration()) { _ in }
    }

    func find(backwards: Bool = false) {
        guard !findText.isEmpty else {
            findMatched = nil
            return
        }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.caseSensitive = false
        config.wraps = true
        webView.find(findText, configuration: config) { [weak self] result in
            self?.findMatched = result.matchFound
        }
    }

    // MARK: Page script messages

    fileprivate func handle(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "outline":
            let items = (message["items"] as? [[String: Any]]) ?? []
            outline = items.compactMap { item in
                guard let index = item["index"] as? Int, let text = item["text"] as? String, !text.isEmpty else { return nil }
                return OutlineItem(index: index, level: item["level"] as? Int ?? 2, text: text)
            }
        case "active":
            activeHeading = message["index"] as? Int ?? -1
        case "theme":
            let themed = message["themed"] as? Bool ?? false
            let dark = message["dark"] as? Bool ?? false
            if themed, let paper = pageColors?.paper {
                webView.underPageBackgroundColor = NSColor(hex: paper)
            } else {
                webView.underPageBackgroundColor = dark ? NSColor(white: 0.12, alpha: 1) : .white
            }
        default:
            break
        }
    }
}

/// Forwards page-script messages without retaining the reader (the content controller holds it strongly).
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: ReaderModel?
    init(_ target: ReaderModel) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { target?.handle(body) }
    }
}

extension ReaderModel: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel, preferences)
            return
        }
        switch url.scheme {
        case DocsetSchemeHandler.scheme:
            if navigationAction.targetFrame?.isMainFrame != false, let id = DocsetSchemeHandler.docsetID(of: url) {
                preferences.allowsContentJavaScript = library.docset(id: id)?.isJavaScriptEnabled ?? false
            }
            decisionHandler(.allow, preferences)
        case "about", "data", "blob":
            decisionHandler(.allow, preferences)
        default:
            // External links open in the default browser instead of inside the offline viewer.
            if navigationAction.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel, preferences)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        outline = []
        activeHeading = -1
        if isFindVisible { findMatched = nil }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if isFindVisible && !findText.isEmpty { find() }
    }
}
