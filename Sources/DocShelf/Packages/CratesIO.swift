import Foundation

/// Minimal crates.io API client (search, versions, features).
enum CratesIO {
    struct Crate: Decodable, Identifiable, Hashable {
        let name: String
        let maxStableVersion: String?
        let newestVersion: String
        let description: String?
        let downloads: Int

        var id: String { name }
        var latest: String { maxStableVersion ?? newestVersion }
    }

    struct Version: Decodable {
        let num: String
        let yanked: Bool
        let features: [String: [String]]
    }

    private static let base = URL(string: "https://crates.io/api/v1/")!

    private static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as: T.Type) async throws -> T {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        // crates.io requires an identifying User-Agent.
        request.setValue("DocShelf (offline documentation viewer)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    static func search(_ query: String) async throws -> [Crate] {
        struct Response: Decodable { let crates: [Crate] }
        return try await get("crates", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "per_page", value: "25"),
        ], as: Response.self).crates
    }

    static func info(_ name: String) async throws -> Crate {
        struct Response: Decodable { let crate: Crate }
        return try await get("crates/\(name)", as: Response.self).crate
    }

    /// Newest first.
    static func versions(_ name: String) async throws -> [Version] {
        struct Response: Decodable { let versions: [Version] }
        return try await get("crates/\(name)/versions", query: [URLQueryItem(name: "per_page", value: "100")], as: Response.self).versions
    }
}
