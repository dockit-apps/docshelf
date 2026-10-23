import Foundation

/// On-disk layout:
///   ~/Library/Application Support/DocShelf/
///     catalog-v3.json              merged catalog (Kapeli feeds + Zeal metadata)
///     Docsets/<Name>/<X>.docset    installed docset bundle
///     Docsets/<Name>/meta.json     version info written on install
///     Docsets/<Name>/icon.png      icon taken from the catalog
///     Staging/                     temporary download + extraction area
enum Paths {
    static let appSupport: URL = ensure(
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DocShelf", isDirectory: true)
    )
    static let docsets: URL = ensure(appSupport.appendingPathComponent("Docsets", isDirectory: true))
    static let staging: URL = ensure(appSupport.appendingPathComponent("Staging", isDirectory: true))
    static let catalogCache = appSupport.appendingPathComponent("catalog-v3.json")

    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum Format {
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func number(_ n: Int) -> String {
        n.formatted(.number)
    }
}
