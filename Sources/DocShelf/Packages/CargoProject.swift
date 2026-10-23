import Foundation

/// Reads a Rust project's crates.io dependencies (from Cargo.toml) and their locked versions (from Cargo.lock).
enum CargoProject {
    struct Dependency: Identifiable, Hashable {
        let name: String
        /// Exact version from Cargo.lock, if the project has one.
        let lockedVersion: String?
        var id: String { name }
    }

    /// Direct dependencies of every Cargo.toml in `folder` (workspace members included).
    static func dependencies(in folder: URL) -> [Dependency] {
        let manifests = cargoTomls(in: folder)
        var names = Set<String>()
        var localPackages = Set<String>()
        for manifest in manifests {
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { continue }
            let parsed = parseManifest(text)
            names.formUnion(parsed.dependencies)
            if let package = parsed.packageName { localPackages.insert(package) }
        }
        names.subtract(localPackages)

        let locked = lockedVersions(near: folder)
        return names.sorted().map { Dependency(name: $0, lockedVersion: locked[$0]) }
    }

    private static func cargoTomls(in folder: URL) -> [URL] {
        if folder.lastPathComponent == "Cargo.toml" { return [folder] }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            if ["target", "node_modules"].contains(url.lastPathComponent) || enumerator.level > 4 {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent == "Cargo.toml" { result.append(url) }
        }
        return result
    }

    /// Minimal TOML reading: dependency tables and `[dependencies.name]` headers.
    /// Skips path/git-only dependencies (they aren't on crates.io).
    static func parseManifest(_ text: String) -> (dependencies: Set<String>, packageName: String?) {
        var deps = Set<String>()
        var packageName: String?
        var section = ""
        var tableDep: (name: String, local: Bool)?

        func flushTable() {
            if let dep = tableDep, !dep.local { deps.insert(dep.name) }
            tableDep = nil
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.split(separator: "#", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[") {
                flushTable()
                section = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                // [dependencies.serde] / [workspace.dependencies.tokio]
                for prefix in ["dependencies.", "workspace.dependencies.", "dev-dependencies.", "build-dependencies."] where section.hasPrefix(prefix) {
                    tableDep = (String(section.dropFirst(prefix.count)), false)
                }
                if section.hasPrefix("target."), let range = section.range(of: ".dependencies.") {
                    tableDep = (String(section[range.upperBound...]), false)
                }
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)

            if section == "package", key == "name" {
                packageName = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            if tableDep != nil {
                if key == "path" || key == "git" { tableDep?.local = true }
                if key == "version" || key == "workspace" { tableDep?.local = false }
                if key == "package" { tableDep?.name = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                continue
            }
            let isDependencyTable = ["dependencies", "workspace.dependencies", "dev-dependencies", "build-dependencies"].contains(section)
                || (section.hasPrefix("target.") && section.hasSuffix(".dependencies"))
            guard isDependencyTable else { continue }

            // `foo.workspace = true` / `foo = "1"` / `foo = { version = "1", package = "bar" }`
            var name = key.split(separator: ".").first.map(String.init) ?? key
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if value.hasPrefix("{") {
                if let renamed = inlineValue("package", in: value) { name = renamed }
                let local = (value.contains("path") || value.contains("git")) && !value.contains("version")
                if local { continue }
            }
            deps.insert(name)
        }
        flushTable()
        return (deps, packageName)
    }

    private static func inlineValue(_ key: String, in table: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\b\(key)\\s*=\\s*\"([^\"]+)\"") else { return nil }
        let ns = table as NSString
        guard let match = regex.firstMatch(in: table, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    /// name → highest locked crates.io version, from the nearest Cargo.lock (here or in a parent).
    private static func lockedVersions(near folder: URL) -> [String: String] {
        var dir = folder.lastPathComponent == "Cargo.toml" ? folder.deletingLastPathComponent() : folder
        var lockText: String?
        for _ in 0..<4 {
            if let text = try? String(contentsOf: dir.appendingPathComponent("Cargo.lock"), encoding: .utf8) {
                lockText = text
                break
            }
            dir.deleteLastPathComponent()
        }
        guard let lockText else { return [:] }

        var result: [String: String] = [:]
        for block in lockText.components(separatedBy: "[[package]]").dropFirst() {
            var name: String?, version: String?, registry = false
            for line in block.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                switch parts[0] {
                case "name": name = value
                case "version": version = value
                case "source": registry = value.hasPrefix("registry+") || value.hasPrefix("sparse+")
                default: break
                }
            }
            guard let name, let version, registry else { continue }
            if let existing = result[name], existing.compare(version, options: .numeric) == .orderedDescending { continue }
            result[name] = version
        }
        return result
    }
}
