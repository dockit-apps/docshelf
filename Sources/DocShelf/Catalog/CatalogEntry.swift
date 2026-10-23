import Foundation

/// One downloadable docset, merged from Kapeli's feeds (authoritative) and Zeal's API (icons, titles).
struct CatalogEntry: Codable, Identifiable, Hashable {
    enum Kind: String, CaseIterable, Codable {
        case official, contributed, cheatsheet
        /// Rust crate docs built locally with `cargo doc`.
        case package

        var label: String {
            switch self {
            case .official: "Official"
            case .contributed: "Community"
            case .cheatsheet: "Cheatsheets"
            case .package: "Rust Crates"
            }
        }

        /// Kinds that come from Kapeli's feeds.
        static let feedKinds: [Kind] = [.official, .contributed, .cheatsheet]
    }

    /// Unique name; community docsets end in `_Contrib`, cheatsheets in `_Cheatsheet`
    /// (the same convention Zeal uses, so names line up across sources).
    let name: String
    var title: String
    let version: String
    let revision: String
    let kind: Kind
    var iconBase64: String?
    var size: Int64?
    var keywords: [String]
    let urls: [String]
    /// Older versions that can be installed side by side (newest first).
    var otherVersions: [VersionRef] = []
    /// Set on a pinned-version entry: the catalog name it was derived from (e.g. "Python").
    var pinnedFrom: String?

    struct VersionRef: Codable, Hashable, Identifiable {
        let version: String
        let url: String
        var id: String { version }
    }

    var id: String { name }

    /// An entry that installs one specific version next to the latest, e.g. "Python@3.12.6".
    func pinned(_ ref: VersionRef) -> CatalogEntry {
        CatalogEntry(
            name: "\(name)@\(ref.version)", title: title, version: ref.version, revision: "0", kind: kind,
            iconBase64: iconBase64, size: nil, keywords: keywords, urls: [ref.url], pinnedFrom: name
        )
    }
    var downloadURLs: [URL] { urls.compactMap(URL.init(string:)) }
    var searchText: String { (title + " " + name + " " + keywords.joined(separator: " ")).lowercased() }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name && lhs.version == rhs.version && lhs.revision == rhs.revision }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

// MARK: - Source parsers

enum CatalogSources {
    static let mirrors = ["sanfrancisco", "frankfurt", "london", "newyork", "tokyo"]

    static let officialFeedsTarball = URL(string: "https://codeload.github.com/Kapeli/feeds/tar.gz/refs/heads/master")!
    static let contributedIndex = URL(string: "https://kapeli.com/feeds/zzz/user_contributed/build/index.json")!
    static let cheatsheetIndex = URL(string: "https://kapeli.com/feeds/zzz/cheatsheets/cheat.json")!
    static let zealIndex = URL(string: "https://api.zealdocs.org/v1/docsets")!

    /// Dash versions look like `3.15.0`, `/9` or `1.2/3` (version / revision).
    static func splitVersion(_ raw: String) -> (version: String, revision: String) {
        let parts = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return (parts.first ?? "", parts.count > 1 && !parts[1].isEmpty ? parts[1] : "0")
    }

    /// Parses one `Kapeli/feeds/<Name>.xml` file.
    static func official(name: String, xml: String) -> CatalogEntry? {
        guard let rawVersion = firstMatch(#"<version>(.*?)</version>"#, in: xml) else { return nil }
        let urls = allMatches(#"<url>(.*?)</url>"#, in: xml)
            .map { $0.replacingOccurrences(of: "http://", with: "https://") }
        guard !urls.isEmpty else { return nil }
        let (version, revision) = splitVersion(rawVersion)
        let others = (firstMatch(#"<other-versions>(.*?)</other-versions>"#, in: xml)).map { allMatches(#"<name>(.*?)</name>"#, in: $0) } ?? []
        return CatalogEntry(
            name: name, title: name.replacingOccurrences(of: "_", with: " "),
            version: version, revision: revision, kind: .official,
            iconBase64: nil, size: nil, keywords: [], urls: urls,
            otherVersions: others.filter { $0 != version }.map {
                CatalogEntry.VersionRef(version: $0, url: "https://kapeli.com/feeds/zzz/versions/\(name)/\($0)/\(name).tgz")
            }
        )
    }

    /// Parses Kapeli's community index (`user_contributed/build/index.json`).
    static func contributed(_ data: Data) -> [CatalogEntry] {
        struct Index: Decodable { let docsets: [String: LossyItem] }
        // The index is hand-edited: version lists contain {"_comment": …} objects and
        // entries sometimes drift from the schema, so every level decodes leniently.
        struct LossyItem: Decodable {
            let value: Item?
            init(from decoder: Decoder) throws { value = try? Item(from: decoder) }
        }
        struct Item: Decodable {
            let name: String?
            let version: String?
            let archive: String
            let icon: String?
            let icon2x: String?
            let aliases: [String]?
            let specificVersions: [Specific]?
            enum CodingKeys: String, CodingKey {
                case name, version, archive, icon, aliases, icon2x = "icon@2x", specificVersions = "specific_versions"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                archive = try c.decode(String.self, forKey: .archive)
                name = try? c.decodeIfPresent(String.self, forKey: .name)
                version = try? c.decodeIfPresent(String.self, forKey: .version)
                icon = try? c.decodeIfPresent(String.self, forKey: .icon)
                icon2x = try? c.decodeIfPresent(String.self, forKey: .icon2x)
                aliases = try? c.decodeIfPresent([String].self, forKey: .aliases)
                specificVersions = try? c.decodeIfPresent([Specific].self, forKey: .specificVersions)
            }
        }
        struct Specific: Decodable {
            let version: String?
            let archive: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                version = try? c.decodeIfPresent(String.self, forKey: .version)
                archive = try? c.decodeIfPresent(String.self, forKey: .archive)
            }
            enum CodingKeys: String, CodingKey { case version, archive }
        }
        guard let index = try? JSONDecoder().decode(Index.self, from: data) else { return [] }
        return index.docsets.compactMap { key, lossy -> CatalogEntry? in
            guard let item = lossy.value else { return nil }
            let (version, revision) = splitVersion(item.version ?? "")
            return CatalogEntry(
                name: key + "_Contrib", title: item.name ?? key,
                version: version, revision: revision, kind: .contributed,
                iconBase64: item.icon2x ?? item.icon, size: nil, keywords: item.aliases ?? [],
                urls: ["https://kapeli.com/feeds/zzz/user_contributed/build/\(key)/\(item.archive)"],
                otherVersions: (item.specificVersions ?? []).compactMap { specific -> CatalogEntry.VersionRef? in
                    guard let version = specific.version, let archive = specific.archive, version != item.version else { return nil }
                    return CatalogEntry.VersionRef(version: version, url: "https://kapeli.com/feeds/zzz/user_contributed/build/\(key)/\(archive)")
                }
            )
        }
    }

    /// Parses Kapeli's cheatsheet index (`cheatsheets/cheat.json`, which has trailing commas).
    static func cheatsheets(_ data: Data) -> [CatalogEntry] {
        struct Index: Decodable { let cheatsheets: [String: Item] }
        struct Item: Decodable { let name: String?; let version: String?; let aliases: [String]? }
        guard var text = String(data: data, encoding: .utf8) else { return [] }
        text = text.replacingOccurrences(of: #",(\s*[}\]])"#, with: "$1", options: .regularExpression)
        guard let index = try? JSONDecoder().decode(Index.self, from: Data(text.utf8)) else { return [] }
        return index.cheatsheets.map { key, item in
            let (version, revision) = splitVersion(item.version ?? "")
            return CatalogEntry(
                name: key + "_Cheatsheet", title: item.name ?? key.replacingOccurrences(of: "_", with: " "),
                version: version, revision: revision, kind: .cheatsheet,
                iconBase64: nil, size: nil, keywords: item.aliases ?? [],
                urls: ["https://kapeli.com/feeds/zzz/cheatsheets/\(key).tgz"]
                    + mirrors.map { "https://\($0).kapeli.com/feeds/zzz/cheatsheets/\(key).tgz" }
            )
        }
    }

    /// Zeal's catalog: only used for titles, icons, sizes and keywords.
    struct ZealInfo: Decodable {
        let name: String
        let title: String?
        let icon: String?
        let icon2x: String?
        let size: Int64?
        let keywords: [String]

        private enum CodingKeys: String, CodingKey { case name, title, icon, icon2x, size, extra }
        private struct Extra: Decodable { let keywords: [String]? }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            title = (try? c.decodeIfPresent(String.self, forKey: .title))?
                .replacingOccurrences(of: " (user contributed)", with: "")
                .replacingOccurrences(of: " (cheatsheet)", with: "")
            icon = try? c.decodeIfPresent(String.self, forKey: .icon)
            icon2x = try? c.decodeIfPresent(String.self, forKey: .icon2x)
            size = (try? c.decodeIfPresent(Int64.self, forKey: .size)) ?? nil
            keywords = ((try? c.decodeIfPresent(Extra.self, forKey: .extra)) ?? nil)?.keywords ?? []
        }
    }

    struct LossyZeal: Decodable {
        let value: ZealInfo?
        init(from decoder: Decoder) throws { value = try? ZealInfo(from: decoder) }
    }

    /// Fills in missing titles / icons / sizes. Kapeli consolidated versioned docsets
    /// (e.g. `Python_3` → `Python`), so fall back to a Zeal entry named `<Name>_…`.
    static func enrich(_ entries: [CatalogEntry], with zeal: [ZealInfo]) -> [CatalogEntry] {
        let byName = Dictionary(zeal.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        // Newest versioned name first, e.g. Python_3 before Python_2, Java_SE25 before Java_SE9.
        let sortedNames = byName.keys.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        func versionedSibling(of name: String) -> ZealInfo? {
            sortedNames.first { candidate in
                guard candidate.hasPrefix(name + "_") else { return false }
                let suffix = candidate.dropFirst(name.count + 1)
                return suffix.range(of: #"^[A-Za-z]{0,3}[\d.]+$"#, options: .regularExpression) != nil
            }.flatMap { byName[$0] }
        }
        return entries.map { entry in
            var entry = entry
            let info = byName[entry.name] ?? (entry.kind == .official ? versionedSibling(of: entry.name) : nil)
            guard let info else { return entry }
            if entry.kind == .official || entry.title.isEmpty, let title = info.title {
                entry.title = byName[entry.name] == nil
                    ? title.replacingOccurrences(of: #"\s+[\d.]+$"#, with: "", options: .regularExpression)
                    : title
            }
            if entry.iconBase64 == nil { entry.iconBase64 = info.icon2x ?? info.icon }
            if byName[entry.name] != nil { entry.size = info.size }
            if entry.keywords.isEmpty { entry.keywords = info.keywords }
            return entry
        }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        allMatches(pattern, in: text).first
    }

    private static func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
