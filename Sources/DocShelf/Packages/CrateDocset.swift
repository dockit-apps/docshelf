import Foundation
import SQLite3

/// Turns a crate into a docset: `cargo doc` in a throwaway project, then wraps the HTML
/// in a `.docset` bundle with a search index built from rustdoc's file layout.
enum CrateDocset {
    enum Failure: LocalizedError {
        case cargoMissing
        case cargoFailed(String)
        case noDocs

        var errorDescription: String? {
            switch self {
            case .cargoMissing: "Rust isn't installed (cargo not found). Install it from rustup.rs."
            case let .cargoFailed(message): message
            case .noDocs: "cargo doc finished but produced no documentation"
            }
        }
    }

    /// Docset id for a crate, e.g. "rs-axum".
    static func docsetName(for crate: String) -> String { "rs-" + crate }

    static func crateName(fromDocsetName name: String) -> String? {
        name.hasPrefix("rs-") ? String(name.dropFirst(3)) : nil
    }

    /// Where cargo lives; GUI apps don't inherit the shell PATH, so look in the usual places.
    static func cargoPath() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.cargo/bin/cargo", "/opt/homebrew/bin/cargo", "/usr/local/bin/cargo"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map(URL.init(fileURLWithPath:))
    }

    /// Persistent target dir so dependencies compile once and later builds are fast.
    static let targetDir = Paths.appSupport.appendingPathComponent("CrateBuild/target", isDirectory: true)

    /// Builds docs for `crate@version` and returns a `.docset` bundle in a fresh staging folder.
    /// `progress` receives cargo's status lines ("Compiling tokio v1.47.1", "Documenting axum …").
    static func build(
        crate: String, version: String, features: [String],
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let cargo = cargoPath() else { throw Failure.cargoMissing }
        let fm = FileManager.default
        let work = Paths.staging.appendingPathComponent("crate-\(UUID().uuidString)", isDirectory: true)
        let project = work.appendingPathComponent("project", isDirectory: true)
        try fm.createDirectory(at: project.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "".write(to: project.appendingPathComponent("src/lib.rs"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        // docs.rs usually documents every feature; try that first, then fall back to defaults
        // (some crates have mutually exclusive features).
        var lastError = ""
        for featureSet in [features, []] {
            try manifest(crate: crate, version: version, features: featureSet)
                .write(to: project.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
            try? fm.removeItem(at: targetDir.appendingPathComponent("doc"))
            let (status, errorText) = try await runCargo(
                cargo, in: project,
                arguments: ["doc", "-p", "\(crate)@\(version)", "--no-deps", "--color", "never"],
                progress: progress
            )
            if status == 0 { lastError = ""; break }
            lastError = errorText
            if featureSet.isEmpty { break }
            progress("Retrying with default features…")
        }
        guard lastError.isEmpty else {
            try? fm.removeItem(at: work)
            throw Failure.cargoFailed(lastError)
        }

        progress("Indexing…")
        let docDir = targetDir.appendingPathComponent("doc", isDirectory: true)
        let crateDir = crate.replacingOccurrences(of: "-", with: "_")
        guard fm.fileExists(atPath: docDir.appendingPathComponent("\(crateDir)/index.html").path) else {
            try? fm.removeItem(at: work)
            throw Failure.noDocs
        }

        let bundle = work.appendingPathComponent("\(crate).docset", isDirectory: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try fm.moveItem(at: docDir, to: resources.appendingPathComponent("Documents"))
        try fm.removeItem(at: project)

        let plist: [String: Any] = [
            "CFBundleIdentifier": docsetName(for: crate),
            "CFBundleName": crate,
            "DocSetPlatformFamily": crate,
            "dashIndexFilePath": "\(crateDir)/index.html",
            "isDashDocset": true,
            "isJavaScriptEnabled": true,
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))

        let entries = index(documents: resources.appendingPathComponent("Documents"), crateDir: crateDir)
        try writeIndex(entries, to: resources.appendingPathComponent("docSet.dsidx"))
        return bundle
    }

    private static func manifest(crate: String, version: String, features: [String]) -> String {
        let list = features.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        [package]
        name = "docshelf-crate-docs"
        version = "0.0.0"
        edition = "2021"
        publish = false

        [dependencies]
        \(crate) = { version = "=\(version)", features = [\(list)] }
        """
    }

    /// Runs cargo, streaming stderr status lines to `progress`. Returns exit status and an error summary.
    private static func runCargo(
        _ cargo: URL, in directory: URL, arguments: [String],
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> (Int32, String) {
        let process = Process()
        process.executableURL = cargo
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "\(home)/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["CARGO_TARGET_DIR"] = targetDir.path
        env["CARGO_TERM_PROGRESS_WHEN"] = "never"
        process.environment = env

        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        let collected = LockedBuffer()
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            collected.append(text)
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Compiling") || trimmed.hasPrefix("Documenting")
                    || trimmed.hasPrefix("Checking") || trimmed.hasPrefix("Downloaded") || trimmed.hasPrefix("Updating") {
                    progress(trimmed)
                }
            }
        }

        try process.run()
        await withCheckedContinuation { continuation in
            process.terminationHandler = { _ in continuation.resume() }
        }
        stderr.fileHandleForReading.readabilityHandler = nil

        let errorLines = collected.text.split(separator: "\n")
            .filter { $0.hasPrefix("error") || $0.contains("error:") }
            .prefix(3)
            .joined(separator: "\n")
        return (process.terminationStatus, errorLines.isEmpty ? "cargo doc failed" : errorLines)
    }

    // MARK: Index

    struct Entry {
        let name: String
        let type: String
        let path: String
    }

    private static let itemTypes: [String: String] = [
        "struct": "Struct", "enum": "Enum", "trait": "Trait", "fn": "Function", "macro": "Macro",
        "type": "Type", "constant": "Constant", "static": "Variable", "union": "Union",
        "attr": "Macro", "derive": "Macro", "primitive": "Type", "keyword": "Keyword", "traitalias": "Trait",
    ]

    private static let memberTypes: [String: String] = [
        "method": "Method", "tymethod": "Method", "associatedtype": "Type",
        "associatedconstant": "Constant", "structfield": "Field", "variant": "Variant",
    ]

    private static let memberPattern = try! NSRegularExpression(
        pattern: #"id="(method|tymethod|associatedtype|associatedconstant|structfield|variant)\.([A-Za-z0-9_]+)""#
    )

    /// Builds entries from rustdoc's layout: `a/b/struct.Name.html` is `a::b::Name` (Struct),
    /// `a/b/index.html` is module `a::b`, and pages list their members as `id="method.x"` anchors.
    static func index(documents: URL, crateDir: String) -> [Entry] {
        let root = documents.appendingPathComponent(crateDir, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        let files = enumerator.allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension == "html" }
        var entries: [Entry] = []

        for file in files {
            let relative = String(file.path.dropFirst(documents.path.count + 1))
            var parts = relative.split(separator: "/").map(String.init)
            let fileName = parts.removeLast()
            let modulePath = parts.joined(separator: "::")

            if fileName == "index.html" {
                entries.append(Entry(name: modulePath, type: "Module", path: relative))
                continue
            }
            let pieces = fileName.dropLast(5).split(separator: ".", maxSplits: 1).map(String.init)
            guard pieces.count == 2, let type = itemTypes[pieces[0]] else { continue }
            let itemPath = modulePath + "::" + pieces[1]
            entries.append(Entry(name: itemPath, type: type, path: relative))

            // Members: inherent items only (skip trait / auto / blanket impl noise like `vzip`).
            guard ["Struct", "Enum", "Trait", "Union", "Type"].contains(type),
                  var html = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for marker in ["id=\"trait-implementations\"", "id=\"synthetic-implementations\"",
                           "id=\"blanket-implementations\"", "id=\"implementors\"", "id=\"foreign-impls\""] {
                if let range = html.range(of: marker) { html = String(html[..<range.lowerBound]) }
            }
            var seen = Set<String>()
            let ns = html as NSString
            for match in memberPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let kind = ns.substring(with: match.range(at: 1))
                let member = ns.substring(with: match.range(at: 2))
                guard seen.insert(kind + member).inserted, let memberType = memberTypes[kind] else { continue }
                entries.append(Entry(name: "\(itemPath)::\(member)", type: memberType, path: "\(relative)#\(kind).\(member)"))
            }
        }
        return entries
    }

    private static func writeIndex(_ entries: [Entry], to url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw Failure.noDocs }
        defer { sqlite3_close(db) }
        sqlite3_exec(db, "CREATE TABLE searchIndex(id INTEGER PRIMARY KEY, name TEXT, type TEXT, path TEXT); BEGIN;", nil, nil, nil)
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO searchIndex(name, type, path) VALUES (?, ?, ?)", -1, &stmt, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for entry in entries {
            sqlite3_bind_text(stmt, 1, entry.name, -1, transient)
            sqlite3_bind_text(stmt, 2, entry.type, -1, transient)
            sqlite3_bind_text(stmt, 3, entry.path, -1, transient)
            sqlite3_step(stmt)
            sqlite3_reset(stmt)
        }
        sqlite3_finalize(stmt)
        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }
}

/// Thread-safe text accumulator for process output.
private final class LockedBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = ""

    func append(_ text: String) {
        lock.lock()
        storage += text
        if storage.count > 200_000 { storage = String(storage.suffix(100_000)) }
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
