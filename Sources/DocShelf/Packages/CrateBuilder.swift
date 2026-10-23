import Foundation
import Observation

/// Queue of crate documentation builds, run one at a time (cargo locks the shared target dir).
@Observable
@MainActor
final class CrateBuilder {
    struct Request: Hashable {
        let crate: String
        /// nil = latest stable version from crates.io.
        let version: String?
        /// Pinned builds (from a Cargo.lock) stay at their version and are never auto-updated.
        let pinned: Bool
    }

    enum Phase: Equatable {
        case queued
        case building(String)
        case failed(String)
    }

    struct Job: Identifiable {
        let request: Request
        var version: String?
        var phase: Phase
        var id: String { request.crate + (request.pinned ? "@\(request.version ?? "")" : "") }
    }

    private(set) var jobs: [Job] = []

    /// Called with the finished bundle; installs it into the library.
    @ObservationIgnored var onBuilt: ((Request, String, URL) throws -> Void)?
    @ObservationIgnored private var isRunning = false

    var isCargoAvailable: Bool { CrateDocset.cargoPath() != nil }

    func job(for crate: String, pinned: Bool = false, version: String? = nil) -> Job? {
        jobs.first { $0.request.crate == crate && $0.request.pinned == pinned && (!pinned || $0.request.version == version) }
    }

    func build(_ request: Request) {
        let id = Job(request: request, version: request.version, phase: .queued).id
        if let existing = jobs.first(where: { $0.id == id }) {
            guard case .failed = existing.phase else { return }
            jobs.removeAll { $0.id == id }
        }
        jobs.append(Job(request: request, version: request.version, phase: .queued))
        runNext()
    }

    func dismiss(_ job: Job) { jobs.removeAll { $0.id == job.id } }

    private func runNext() {
        guard !isRunning, let index = jobs.firstIndex(where: { $0.phase == .queued }) else { return }
        isRunning = true
        let job = jobs[index]
        Task {
            await run(job)
            isRunning = false
            runNext()
        }
    }

    private func update(_ id: String, _ phase: Phase, version: String? = nil) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].phase = phase
        if let version { jobs[index].version = version }
    }

    private func run(_ job: Job) async {
        let request = job.request
        do {
            update(job.id, .building("Looking up \(request.crate)…"))
            let versions = try await CratesIO.versions(request.crate)
            let chosen: CratesIO.Version? = if let wanted = request.version {
                versions.first { $0.num == wanted }
            } else {
                versions.first { !$0.yanked && !$0.num.contains("-") } ?? versions.first { !$0.yanked }
            }
            guard let chosen else { throw CrateDocset.Failure.cargoFailed("Version not found on crates.io") }
            update(job.id, .building("Resolving \(request.crate) \(chosen.num)…"), version: chosen.num)

            // Like docs.rs: every public feature (underscore-prefixed ones are internal).
            let features = chosen.features.keys.filter { $0 != "default" && !$0.hasPrefix("_") }.sorted()
            let id = job.id
            let bundle = try await CrateDocset.build(crate: request.crate, version: chosen.num, features: features) { line in
                Task { @MainActor in self.update(id, .building(line)) }
            }
            try onBuilt?(request, chosen.num, bundle)
            try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent())
            jobs.removeAll { $0.id == job.id }
        } catch {
            update(job.id, .failed(error.localizedDescription))
        }
    }
}
