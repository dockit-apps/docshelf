import AppKit

/// Version info recorded next to an installed docset.
struct InstalledMeta: Codable {
    var name: String
    var title: String
    var version: String
    var revision: String
    var kind: CatalogEntry.Kind
    var keywords: [String]
    var installedAt: Date
    /// A specific older version installed next to the latest; never auto-updated.
    var pinned: Bool?
}

/// An installed docset on disk.
struct Docset: Identifiable, Hashable {
    /// Folder name under `Paths.docsets`; equals the catalog name for downloaded docsets.
    let id: String
    let title: String
    let folderURL: URL
    let bundleURL: URL
    let indexPagePath: String?
    let isJavaScriptEnabled: Bool
    let meta: InstalledMeta?
    let icon: NSImage?

    var documentsURL: URL { bundleURL.appendingPathComponent("Contents/Resources/Documents", isDirectory: true) }
    var indexDatabaseURL: URL { bundleURL.appendingPathComponent("Contents/Resources/docSet.dsidx") }
    var version: String? { meta?.version }
    /// Catalog name this docset was installed from ("Python" for "Python@3.12.6").
    var catalogName: String { meta?.name ?? id }
    var isPinned: Bool { meta?.pinned == true }

    /// Prefixes usable in search, e.g. `py:` or `python3:`.
    var keywords: [String] {
        var words = Set(meta?.keywords.map { $0.lowercased() } ?? [])
        words.insert(id.lowercased())
        words.insert(title.lowercased().replacingOccurrences(of: " ", with: ""))
        if let first = title.split(separator: " ").first { words.insert(first.lowercased()) }
        return Array(words)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.meta?.version == rhs.meta?.version }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Loads a docset from its folder (`Docsets/<Name>/`), which holds one `.docset` bundle.
    static func load(folder: URL) -> Docset? {
        let fm = FileManager.default
        guard let bundle = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .first(where: { $0.pathExtension == "docset" }) else { return nil }

        let plistURL = bundle.appendingPathComponent("Contents/Info.plist")
        let plist = (try? Data(contentsOf: plistURL))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]

        let meta = (try? Data(contentsOf: folder.appendingPathComponent("meta.json")))
            .flatMap { data -> InstalledMeta? in
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try? decoder.decode(InstalledMeta.self, from: data)
            }

        let iconCandidates = [
            folder.appendingPathComponent("icon.png"),
            bundle.appendingPathComponent("icon@2x.png"),
            bundle.appendingPathComponent("icon.png"),
        ]
        let icon = iconCandidates.lazy.compactMap { NSImage(contentsOf: $0) }.first

        let title = meta?.title
            ?? plist["CFBundleName"] as? String
            ?? bundle.deletingPathExtension().lastPathComponent

        return Docset(
            id: folder.lastPathComponent,
            title: title,
            folderURL: folder,
            bundleURL: bundle,
            indexPagePath: plist["dashIndexFilePath"] as? String,
            isJavaScriptEnabled: plist["isJavaScriptEnabled"] as? Bool ?? false,
            meta: meta,
            icon: icon
        )
    }
}
