import AppKit
import Observation

/// The set of installed docsets.
@Observable
@MainActor
final class DocsetLibrary {
    private(set) var docsets: [Docset] = []

    func docset(id: String) -> Docset? { docsets.first { $0.id == id } }

    func scan() {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: Paths.docsets,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        docsets = folders.compactMap(Docset.load(folder:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Moves an extracted `.docset` bundle into the library, replacing any older install.
    @discardableResult
    func install(bundle: URL, for entry: CatalogEntry, icon: NSImage?) throws -> Docset? {
        let fm = FileManager.default
        let folder = Paths.docsets.appendingPathComponent(entry.name, isDirectory: true)
        if fm.fileExists(atPath: folder.path) {
            try fm.removeItem(at: folder)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.moveItem(at: bundle, to: folder.appendingPathComponent(bundle.lastPathComponent))

        let pinned = entry.pinnedFrom != nil
        let meta = InstalledMeta(
            name: entry.pinnedFrom ?? entry.name,
            title: pinned ? "\(entry.title) \(entry.version)" : entry.title,
            version: entry.version,
            revision: entry.revision,
            kind: entry.kind,
            keywords: entry.keywords,
            installedAt: Date(),
            pinned: pinned ? true : nil
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(meta).write(to: folder.appendingPathComponent("meta.json"))

        if let icon, let tiff = icon.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("icon.png"))
        }

        scan()
        return docset(id: entry.name)
    }

    func remove(_ docset: Docset) {
        try? FileManager.default.trashItem(at: docset.folderURL, resultingItemURL: nil)
        scan()
    }

    func hasUpdate(_ docset: Docset, in catalog: CatalogService) -> Bool {
        guard let meta = docset.meta, meta.pinned != true, let entry = catalog.entry(named: meta.name) else { return false }
        return entry.version != meta.version || entry.revision != meta.revision
    }
}
