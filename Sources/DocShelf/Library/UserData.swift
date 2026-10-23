import Foundation
import Observation

/// A page inside a docset, e.g. Python → `library/os.html#os.open`.
struct PageRef: Codable, Identifiable, Hashable {
    let docsetID: String
    /// Path relative to the docset's Documents folder, including any #fragment.
    let path: String
    var title: String
    var date: Date

    var id: String { docsetID + "|" + path }
    /// Same page regardless of the anchor scrolled to.
    var pageKey: String { docsetID + "|" + (path.split(separator: "#", maxSplits: 1).first.map(String.init) ?? path) }
}

/// Bookmarks and recently viewed pages, stored in `userdata.json`.
@Observable
@MainActor
final class UserData {
    private(set) var bookmarks: [PageRef] = []
    private(set) var recents: [PageRef] = []

    static let maxRecents = 40
    private let fileURL: URL

    private struct Stored: Codable {
        var bookmarks: [PageRef]
        var recents: [PageRef]
    }

    init(fileURL: URL = Paths.appSupport.appendingPathComponent("userdata.json")) {
        self.fileURL = fileURL
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), let stored = try? decoder.decode(Stored.self, from: data) {
            bookmarks = stored.bookmarks
            recents = stored.recents
        }
    }

    func recordVisit(_ page: PageRef) {
        var page = page
        page.date = Date()
        recents.removeAll { $0.pageKey == page.pageKey }
        recents.insert(page, at: 0)
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        save()
    }

    func isBookmarked(_ page: PageRef?) -> Bool {
        guard let page else { return false }
        return bookmarks.contains { $0.pageKey == page.pageKey }
    }

    func toggleBookmark(_ page: PageRef) {
        if isBookmarked(page) {
            bookmarks.removeAll { $0.pageKey == page.pageKey }
        } else {
            var page = page
            page.date = Date()
            bookmarks.insert(page, at: 0)
        }
        save()
    }

    func removeBookmark(_ page: PageRef) {
        bookmarks.removeAll { $0.id == page.id }
        save()
    }

    func clearRecents() {
        recents = []
        save()
    }

    /// Drops entries whose docset was removed.
    func prune(keeping docsetIDs: Set<String>) {
        let before = (bookmarks.count, recents.count)
        bookmarks.removeAll { !docsetIDs.contains($0.docsetID) }
        recents.removeAll { !docsetIDs.contains($0.docsetID) }
        if before != (bookmarks.count, recents.count) { save() }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        try? encoder.encode(Stored(bookmarks: bookmarks, recents: recents)).write(to: fileURL, options: .atomic)
    }
}
