import Foundation
import UniformTypeIdentifiers
import WebKit

/// Serves docset files to the web view as `docshelf://doc/<docsetID>/<path>`.
/// Everything is read from disk, so pages work fully offline.
final class DocsetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "docshelf"

    /// Maps a docset id to its `Documents` folder. Called on the main thread.
    let documentsFolder: (String) -> URL?

    init(documentsFolder: @escaping (String) -> URL?) {
        self.documentsFolder = documentsFolder
    }

    static func url(docsetID: String, path: String) -> URL? {
        var cleaned = path.replacingOccurrences(of: "<dash_entry_[^>]*>", with: "", options: .regularExpression)
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        let id = docsetID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? docsetID
        if let url = URL(string: "\(scheme)://doc/\(id)/\(cleaned)") { return url }

        let parts = cleaned.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let filePart = String(parts[0]).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let fragment = parts.count > 1
            ? "#" + (String(parts[1]).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
            : ""
        return URL(string: "\(scheme)://doc/\(id)/\(filePart)\(fragment)")
    }

    /// The docset id encoded in a `docshelf://` URL.
    static func docsetID(of url: URL?) -> String? {
        guard let url, url.scheme == scheme else { return nil }
        let components = url.pathComponents
        return components.count > 1 ? components[1] : nil
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url,
              let id = Self.docsetID(of: url),
              let root = documentsFolder(id) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let relative = url.pathComponents.dropFirst(2).joined(separator: "/")
        var file = root.appendingPathComponent(relative).standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        guard file.path == rootPath || file.path.hasPrefix(rootPath + "/") else {
            task.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir), isDir.boolValue {
            file.appendPathComponent("index.html")
        }

        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            respond(task, url: url, status: 404, mime: "text/html",
                    data: Data("<h3 style='font-family:-apple-system'>Page not found in this docset</h3>".utf8))
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension.lowercased())?.preferredMIMEType
            ?? (file.pathExtension.isEmpty ? "text/html" : "application/octet-stream")
        respond(task, url: url, status: 200, mime: mime, data: data)
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private func respond(_ task: any WKURLSchemeTask, url: URL, status: Int, mime: String, data: Data) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": String(data.count),
                "Access-Control-Allow-Origin": "*",
            ]
        )!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
