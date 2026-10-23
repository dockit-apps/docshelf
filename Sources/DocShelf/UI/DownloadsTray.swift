import SwiftUI

/// Active downloads and update notices, pinned to the bottom of the sidebar.
struct DownloadsTray: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let jobs = app.downloads.activeJobs
        let isUpdating = jobs.contains { app.installed($0.entry) != nil }
        VStack(spacing: 6) {
            ForEach(app.notices) { notice in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(ThemeColors.swatch(.green))
                    Text(notice.text)
                        .font(.app(.caption).weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !jobs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(isUpdating ? "Updating" : "Downloads")
                        .font(.app(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(jobs) { job in
                        JobRow(job: job)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !app.crates.jobs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Building crate docs")
                        .font(.app(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(app.crates.jobs) { job in
                        CrateJobRow(job: job)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(app.notices.isEmpty && jobs.isEmpty && app.crates.jobs.isEmpty ? 0 : 10)
        .animation(.smooth, value: jobs.map(\.id))
        .animation(.smooth, value: app.notices.map(\.id))
    }
}

private struct JobRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadManager.Job

    var body: some View {
        HStack(spacing: 10) {
            DocsetIconView(image: app.catalog.icon(for: job.entry), size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.entry.title).font(.app(.callout)).lineLimit(1)
                switch job.phase {
                case let .downloading(received, total):
                    ProgressView(value: total > 0 ? Double(received) / Double(total) : nil)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                    Text(total > 0 ? "\(Format.bytes(received)) of \(Format.bytes(total))" : Format.bytes(received))
                        .font(.app(.caption2)).foregroundStyle(.secondary).monospacedDigit()
                case .extracting:
                    Text("Unpacking…").font(.app(.caption2)).foregroundStyle(.secondary)
                case let .failed(message):
                    Text(message).font(.app(.caption2)).foregroundStyle(ThemeColors.swatch(.red)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if case .failed = job.phase {
                Button { app.downloads.download(job.entry) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                Button { app.downloads.dismiss(job.entry) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            } else if case .downloading = job.phase {
                Button { app.downloads.cancel(job.entry) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CrateJobRow: View {
    @Environment(AppModel.self) private var app
    let job: CrateBuilder.Job

    var body: some View {
        HStack(spacing: 10) {
            DocsetIconView(image: app.catalog.entry(named: "Rust").flatMap(app.catalog.icon(for:)), size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.request.crate + (job.version.map { " \($0)" } ?? ""))
                    .font(.app(.callout))
                    .lineLimit(1)
                switch job.phase {
                case .queued:
                    Text("Waiting…").font(.app(.caption2)).foregroundStyle(.secondary)
                case let .building(status):
                    Text(status).font(.app(.caption2)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                case let .failed(message):
                    Text(message).font(.app(.caption2)).foregroundStyle(ThemeColors.swatch(.red)).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            if case .failed = job.phase {
                Button { app.crates.build(job.request) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                Button { app.crates.dismiss(job) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            } else {
                ProgressRing(progress: nil, size: 16)
            }
        }
    }
}
