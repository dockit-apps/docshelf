import Foundation

enum Extractor {
    enum Failure: LocalizedError {
        case tarFailed(Int32, String)
        case noDocsetFound

        var errorDescription: String? {
            switch self {
            case let .tarFailed(code, message): "Extraction failed (\(code)): \(message)"
            case .noDocsetFound: "The archive did not contain a .docset bundle"
            }
        }
    }

    /// Extracts a `.tgz` into a fresh staging folder and returns that folder.
    static func untar(_ archive: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let target = Paths.staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xzf", archive.path, "-C", target.path]
            let stderr = Pipe()
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                try? FileManager.default.removeItem(at: target)
                throw Failure.tarFailed(process.terminationStatus, message.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return target
        }.value
    }

    /// Extracts a docset archive and returns the `.docset` bundle, placed directly in a fresh folder.
    static func extractDocset(archive: URL) async throws -> URL {
        let target = try await untar(archive)
        return try await Task.detached(priority: .userInitiated) {
            guard let bundle = findDocset(in: target) else {
                try? FileManager.default.removeItem(at: target)
                throw Failure.noDocsetFound
            }
            // Return a bundle that sits directly in `target`, so the caller can clean up its parent.
            if bundle.deletingLastPathComponent().standardizedFileURL != target.standardizedFileURL {
                let flat = target.appendingPathComponent(bundle.lastPathComponent)
                try FileManager.default.moveItem(at: bundle, to: flat)
                return flat
            }
            return bundle
        }.value
    }

    private static func findDocset(in dir: URL, depth: Int = 0) -> URL? {
        guard depth < 3,
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
        else { return nil }
        if let hit = items.first(where: { $0.pathExtension == "docset" }) { return hit }
        for item in items where (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let hit = findDocset(in: item, depth: depth + 1) { return hit }
        }
        return nil
    }
}
