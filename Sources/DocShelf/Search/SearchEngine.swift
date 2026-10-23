import Foundation
import Observation

struct SearchHit: Identifiable, Hashable, Sendable {
    let docsetID: String
    let name: String
    let type: String
    let path: String
    let score: Int

    var id: String { docsetID + "\u{1}" + type + "\u{1}" + name + "\u{1}" + path }
}

/// Results from one docset, shown under a language header when searching everything.
struct ResultGroup: Identifiable {
    let docsetID: String
    let hits: [SearchHit]
    /// Matches found in this docset (capped by the per-docset limit).
    let total: Int
    var id: String { docsetID }
}

/// UI-facing search state. Matching runs in `SearchIndex` off the main actor.
@Observable
@MainActor
final class SearchEngine {
    /// Results in display order (grouped by docset when searching everything).
    private(set) var hits: [SearchHit] = []
    private(set) var groups: [ResultGroup] = []
    private(set) var isIndexing = false
    private(set) var entryCounts: [String: Int] = [:]
    /// Docsets matched by a typed `keyword:` prefix that names more than one docset.
    private(set) var scopedDocsetIDs: [String] = []

    @ObservationIgnored private let index = SearchIndex()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var lastQuery = ""
    @ObservationIgnored private var lastScope: String?

    /// Rows shown per language before "Show all".
    static let groupPreviewCount = 6

    var totalEntries: Int { entryCounts.values.reduce(0, +) }
    var isGrouped: Bool { groups.count > 1 }

    func reindex(_ docsets: [Docset]) async {
        isIndexing = true
        let sources = docsets.map {
            SearchIndex.Source(
                id: $0.id,
                database: $0.indexDatabaseURL,
                keywords: $0.keywords,
                token: ($0.meta?.version ?? "") + "/" + ($0.meta.map { "\($0.installedAt.timeIntervalSince1970)" } ?? "")
            )
        }
        entryCounts = await index.sync(sources)
        isIndexing = false
        search(lastQuery, scope: lastScope)
    }

    /// Searches every docset, or only `scope` (a docset id) when given.
    func search(_ query: String, scope: String? = nil) {
        lastQuery = query
        lastScope = scope
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            hits = []
            groups = []
            scopedDocsetIDs = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            let result = await index.search(trimmed, scope: scope, perDocsetLimit: scope == nil ? 60 : 300)
            guard !Task.isCancelled else { return }
            apply(result.hits)
            scopedDocsetIDs = scope == nil ? result.scope : []
        }
    }

    private func apply(_ ranked: [SearchHit]) {
        // Group by docset, ordering languages by their best match.
        var order: [String] = []
        var byDocset: [String: [SearchHit]] = [:]
        for hit in ranked {
            if byDocset[hit.docsetID] == nil { order.append(hit.docsetID) }
            byDocset[hit.docsetID, default: []].append(hit)
        }
        if order.count > 1 {
            groups = order.map { id in
                let all = byDocset[id] ?? []
                return ResultGroup(docsetID: id, hits: Array(all.prefix(Self.groupPreviewCount)), total: all.count)
            }
            hits = groups.flatMap(\.hits)
        } else {
            groups = order.map { ResultGroup(docsetID: $0, hits: ranked, total: ranked.count) }
            hits = ranked
        }
    }
}

actor SearchIndex {
    struct Source: Sendable {
        let id: String
        let database: URL
        let keywords: [String]
        let token: String
    }

    private var entries: [String: [IndexEntry]] = [:]
    private var keywords: [String: [String]] = [:]
    private var tokens: [String: String] = [:]

    /// Loads newly installed / updated docsets and drops removed ones. Returns entry counts.
    func sync(_ sources: [Source]) async -> [String: Int] {
        let wanted = Set(sources.map(\.id))
        for id in entries.keys where !wanted.contains(id) {
            entries[id] = nil
            tokens[id] = nil
            keywords[id] = nil
        }
        let toLoad = sources.filter { tokens[$0.id] != $0.token }
        let loaded = await withTaskGroup(of: (String, [IndexEntry]).self) { group in
            for source in toLoad {
                group.addTask { (source.id, DocsetIndex.loadEntries(from: source.database)) }
            }
            var out: [(String, [IndexEntry])] = []
            for await item in group { out.append(item) }
            return out
        }
        for (id, list) in loaded { entries[id] = list }
        for source in sources {
            tokens[source.id] = source.token
            keywords[source.id] = source.keywords
        }
        return entries.mapValues(\.count)
    }

    func search(_ raw: String, scope fixedScope: String?, perDocsetLimit limit: Int) -> (hits: [SearchHit], scope: [String]) {
        var query = raw
        var scope: [String]? = fixedScope.map { [$0] }

        // "py:join" limits the search to docsets whose keyword matches "py".
        if fixedScope == nil, let colon = raw.firstIndex(of: ":"), colon != raw.startIndex {
            let prefix = raw[..<colon].lowercased()
            let matches = keywords.filter { $0.value.contains(prefix) }.map(\.key)
            let fuzzy = matches.isEmpty ? keywords.filter { $0.value.contains { $0.hasPrefix(prefix) } }.map(\.key) : matches
            if !fuzzy.isEmpty {
                scope = fuzzy
                query = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }

        let q = Array(query.lowercased().utf8)
        guard !q.isEmpty else { return ([], scope ?? []) }

        let ids = scope ?? Array(entries.keys)
        let lists = ids.compactMap { id in entries[id].map { (id, $0) } }
        var buckets = [[SearchHit]](repeating: [], count: lists.count)

        buckets.withUnsafeMutableBufferPointer { buffer in
            // Each iteration writes only its own slot.
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: lists.count) { i in
                let (id, list) = lists[i]
                var hits: [SearchHit] = []
                for entry in list {
                    if let s = Self.score(entry.key, q) {
                        hits.append(SearchHit(docsetID: id, name: entry.name, type: entry.type, path: entry.path, score: s))
                    }
                }
                if hits.count > limit {
                    hits.sort(by: Self.ranked)
                    hits.removeSubrange(limit...)
                }
                out[i] = hits
            }
        }

        var merged = buckets.flatMap { $0 }
        merged.sort(by: Self.ranked)
        var seen = Set<String>()
        var result: [SearchHit] = []
        for hit in merged where seen.insert(hit.id).inserted {
            result.append(hit)
        }
        return (result, scope ?? [])
    }

    private static func ranked(_ a: SearchHit, _ b: SearchHit) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.name.count != b.name.count { return a.name.count < b.name.count }
        return a.name < b.name
    }

    private static let boundaryBytes: Set<UInt8> = Set(".:_/ (-#$>".utf8)

    /// Exact > prefix > word-boundary substring > substring > fuzzy subsequence.
    static func score(_ key: [UInt8], _ q: [UInt8]) -> Int? {
        let n = key.count, m = q.count
        guard m > 0, n >= m else { return nil }
        let lengthPenalty = min(n - m, 400)

        var isPrefix = true
        for i in 0..<m where key[i] != q[i] {
            isPrefix = false
            break
        }
        if isPrefix { return n == m ? 10_000 : 8_000 - lengthPenalty }

        if let pos = find(q, in: key) {
            let atBoundary = boundaryBytes.contains(key[pos - 1])
            let atEnd = pos + m == n
            var s = (atBoundary ? 6_000 : 4_000) - min(pos, 200) * 3 - lengthPenalty
            if atBoundary && atEnd { s += 600 }
            return s
        }

        guard m >= 2 else { return nil }
        var qi = 0, gaps = 0, last = -1, first = -1
        for i in 0..<n where key[i] == q[qi] {
            if first < 0 { first = i }
            if last >= 0 { gaps += i - last - 1 }
            last = i
            qi += 1
            if qi == m { break }
        }
        guard qi == m, gaps <= m * 6 + 8 else { return nil }
        let s = 2_000 - gaps * 25 - first * 5 - lengthPenalty
        return s > 0 ? s : nil
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        let n = hay.count, m = needle.count
        guard n >= m else { return nil }
        let first = needle[0]
        var i = 1 // position 0 is covered by the prefix check
        while i <= n - m {
            if hay[i] == first {
                var j = 1
                while j < m && hay[i + j] == needle[j] { j += 1 }
                if j == m { return i }
            }
            i += 1
        }
        return nil
    }
}
