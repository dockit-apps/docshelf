import SwiftUI
import WebKit

struct DocWebView: NSViewRepresentable {
    let reader: ReaderModel

    func makeNSView(context: Context) -> WKWebView { reader.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
