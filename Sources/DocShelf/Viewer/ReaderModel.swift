import AppKit
import Observation
import WebKit

struct OutlineItem: Identifiable, Hashable {
    let index: Int
    let level: Int
    let text: String
    var id: Int { index }
}

/// One reader tab: owns a documentation web view and mirrors its navigation state for SwiftUI.
@Observable
@MainActor
final class ReaderModel: NSObject, Identifiable {
    let id = UUID()

    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var pageTitle = ""
    private(set) var currentDocsetID: String?
    private(set) var currentURL: URL?
    private(set) var isLoading = false
    private(set) var progress: Double = 0

    // Outline of the current page, fed by the injected page script.
    private(set) var outline: [OutlineItem] = []
    private(set) var activeHeading: Int = -1

    // Find in page.
    var isFindVisible = false
    var findText = ""
    private(set) var findMatched: Bool?

    /// Asks the owner to open a link in a new tab (⌘-click, middle-click, target=_blank).
    @ObservationIgnored var onOpenInNewTab: ((URL) -> Void)?
    /// The user clicked into this tab's page (used to pick the focused split pane).
    @ObservationIgnored var onFocus: (() -> Void)?
    /// A page finished loading (used for "recently viewed").
    @ObservationIgnored var onPageLoaded: ((PageRef) -> Void)?

    @ObservationIgnored private(set) var webView: WKWebView!
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let library: DocsetLibrary
    @ObservationIgnored private var systemDark = false
    private var settings: ReaderSettings { .shared }

    var hasPage: Bool { currentURL != nil }

    /// The open page as a bookmarkable reference.
    var currentPage: PageRef? {
        guard let url = currentURL, let id = DocsetSchemeHandler.docsetID(of: url) else { return nil }
        let path = url.pathComponents.dropFirst(2).joined(separator: "/") + (url.fragment.map { "#\($0)" } ?? "")
        return PageRef(docsetID: id, path: path, title: pageTitle.isEmpty ? url.lastPathComponent : pageTitle, date: Date())
    }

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
        webView.uiDelegate = self
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .white
        webView.pageZoom = settings.zoom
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
                Task { @MainActor in
                    self?.currentURL = wv.url?.scheme == DocsetSchemeHandler.scheme ? wv.url : nil
                    self?.currentDocsetID = DocsetSchemeHandler.docsetID(of: wv.url)
                }
            },
        ]

        installUserScript()
        Self.withOfflineRules { config.userContentController.add($0) }
    }

    // MARK: Offline guard

    @ObservationIgnored private static var offlineRules: WKContentRuleList?
    @ObservationIgnored private static var pendingRuleConsumers: [(WKContentRuleList) -> Void] = []

    /// Blocks every remote subresource so docs render exactly as they would offline.
    /// Compiled once and shared by all tabs.
    private static func withOfflineRules(_ use: @escaping (WKContentRuleList) -> Void) {
        if let offlineRules { return use(offlineRules) }
        pendingRuleConsumers.append(use)
        guard pendingRuleConsumers.count == 1 else { return }
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "docshelf-offline", encodedContentRuleList: rules
        ) { list, _ in
            guard let list else { return }
            Task { @MainActor in
                offlineRules = list
                pendingRuleConsumers.forEach { $0(list) }
                pendingRuleConsumers = []
            }
        }
    }

    // MARK: Styling

    private var pageColors: (paper: UInt32, ink: UInt32)? {
        let theme = ThemeStore.shared.current
        let dark = theme.scheme.map { $0 == .dark } ?? systemDark
        return settings.themePages ? theme.pageColors(systemDark: dark) : nil
    }

    private var styleOptions: ReaderStyle.Options {
        .init(
            enhanced: settings.enhancedStyling,
            hideRustdocSidebar: !settings.showRustdocSidebar,
            map: pageColors.map { ReaderStyle.PageMap(paper: $0.paper, ink: $0.ink) }
        )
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

    /// Re-applies styling and zoom after `ReaderSettings` change.
    func applySettings() {
        webView.pageZoom = settings.zoom
        applyStyle()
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
        load(url)
    }

    func open(_ page: PageRef) { open(docsetID: page.docsetID, path: page.path) }

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    /// Empties the tab (used when the last tab is closed).
    func clear() {
        webView.load(URLRequest(url: URL(string: "about:blank")!))
        currentURL = nil
        currentDocsetID = nil
        pageTitle = ""
        outline = []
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
        case "focus":
            onFocus?()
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

extension ReaderModel: WKNavigationDelegate, WKUIDelegate {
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
            // ⌘-click or middle-click opens the link in a new tab.
            let wantsNewTab = navigationAction.navigationType == .linkActivated
                && (navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2)
            if wantsNewTab, let onOpenInNewTab {
                onOpenInNewTab(url)
                decisionHandler(.cancel, preferences)
                return
            }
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

    /// target="_blank" links open as a new tab.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if url.scheme == DocsetSchemeHandler.scheme {
                onOpenInNewTab?(url)
            } else if url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        outline = []
        activeHeading = -1
        if isFindVisible { findMatched = nil }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if isFindVisible && !findText.isEmpty { find() }
        pageTitle = webView.title ?? pageTitle
        currentURL = webView.url?.scheme == DocsetSchemeHandler.scheme ? webView.url : nil
        if let page = currentPage { onPageLoaded?(page) }
    }
}
