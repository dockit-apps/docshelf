import AppKit
import Observation

/// Downloads docset archives (with mirror fallback), extracts them and hands them to the library.
@Observable
@MainActor
final class DownloadManager: NSObject {
    enum Phase: Equatable {
        case downloading(received: Int64, total: Int64)
        case extracting
        case failed(String)
    }

    struct Job: Identifiable {
        let entry: CatalogEntry
        var phase: Phase
        var id: String { entry.name }

        var progress: Double? {
            guard case let .downloading(received, total) = phase, total > 0 else { return nil }
            return Double(received) / Double(total)
        }
    }

    private(set) var jobs: [String: Job] = [:]

    /// Called on the main actor once an extracted bundle is ready to install.
    @ObservationIgnored var onExtracted: ((CatalogEntry, URL) throws -> Void)?

    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var tasks: [Int: (entry: CatalogEntry, remaining: [URL])] = [:]
    @ObservationIgnored private var taskForName: [String: URLSessionDownloadTask] = [:]

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    var activeJobs: [Job] { jobs.values.sorted { $0.entry.title < $1.entry.title } }

    func job(for entry: CatalogEntry) -> Job? { jobs[entry.name] }

    func download(_ entry: CatalogEntry) {
        if let job = jobs[entry.name] {
            guard case .failed = job.phase else { return }
        }
        start(entry, urls: entry.downloadURLs)
    }

    func cancel(_ entry: CatalogEntry) {
        taskForName[entry.name]?.cancel()
        taskForName[entry.name] = nil
        jobs[entry.name] = nil
    }

    func dismiss(_ entry: CatalogEntry) { jobs[entry.name] = nil }

    private func start(_ entry: CatalogEntry, urls: [URL]) {
        guard let url = urls.first else {
            jobs[entry.name]?.phase = .failed("All mirrors failed")
            return
        }
        let task = session.downloadTask(with: url)
        tasks[task.taskIdentifier] = (entry, Array(urls.dropFirst()))
        taskForName[entry.name] = task
        jobs[entry.name] = Job(entry: entry, phase: .downloading(received: 0, total: entry.size ?? 0))
        task.resume()
    }

    private func finished(entry: CatalogEntry, archive: URL) {
        jobs[entry.name]?.phase = .extracting
        taskForName[entry.name] = nil
        Task {
            do {
                let bundle = try await Extractor.extractDocset(archive: archive)
                try onExtracted?(entry, bundle)
                try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent())
                jobs[entry.name] = nil
            } catch {
                jobs[entry.name]?.phase = .failed(error.localizedDescription)
            }
            try? FileManager.default.removeItem(at: archive)
        }
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let id = downloadTask.taskIdentifier
        MainActor.assumeIsolated {
            guard let entry = tasks[id]?.entry, jobs[entry.name] != nil else { return }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (entry.size ?? 0)
            jobs[entry.name]?.phase = .downloading(received: totalBytesWritten, total: total)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        // The temp file is deleted when this returns, so move it synchronously.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let dest = Paths.staging.appendingPathComponent(UUID().uuidString + ".tgz")
        let moved = status == 200 && (try? FileManager.default.moveItem(at: location, to: dest)) != nil
        let id = downloadTask.taskIdentifier
        MainActor.assumeIsolated {
            guard let info = tasks.removeValue(forKey: id) else { return }
            if moved {
                finished(entry: info.entry, archive: dest)
            } else {
                start(info.entry, urls: info.remaining)
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let id = task.taskIdentifier
        MainActor.assumeIsolated {
            guard let info = tasks.removeValue(forKey: id) else { return }
            if (error as? URLError)?.code == .cancelled { return }
            if info.remaining.isEmpty {
                jobs[info.entry.name]?.phase = .failed(error.localizedDescription)
            } else {
                start(info.entry, urls: info.remaining)
            }
        }
    }
}
