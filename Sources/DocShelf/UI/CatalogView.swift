import SwiftUI

struct CatalogView: View {
    @Environment(AppModel.self) private var app
    @ViewState private var filter: CatalogEntry.Kind? = .official
    @ViewState private var text = ""

    private var visible: [CatalogEntry] {
        let needle = text.lowercased().trimmingCharacters(in: .whitespaces)
        return app.catalog.entries.filter { entry in
            (filter == nil || entry.kind == filter) && (needle.isEmpty || entry.searchText.contains(needle))
        }
    }

    var body: some View {
        let entries = visible
        let updates = app.updatableEntries
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                if !updates.isEmpty && text.isEmpty && filter != .package {
                    UpdatesBanner(entries: updates)
                }

                if filter == .package {
                    CratesPane(query: text)
                } else if app.catalog.entries.isEmpty {
                    emptyState
                } else if entries.isEmpty {
                    ContentUnavailableView.search(text: text)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                        ForEach(entries) { entry in
                            CatalogCard(entry: entry)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity)
        }
        .background(AmbientBackground())
        .searchable(text: $text, placement: .toolbar,
                    prompt: filter == .package ? "Search crates.io" : "Filter \(app.catalog.entries.count) docsets")
        .navigationTitle("Get Docsets")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await app.catalog.refresh() }
                } label: {
                    if app.catalog.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh catalog", systemImage: "arrow.clockwise")
                    }
                }
                .help("Refresh the docset list from the Dash / Zeal feeds")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Get Docsets")
                        .font(.app(size: 30, weight: .bold, design: .rounded))
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                FilterPill(title: "All", isOn: filter == nil) { filter = nil }
                ForEach(CatalogEntry.Kind.allCases, id: \.self) { kind in
                    FilterPill(title: kind.label, isOn: filter == kind) { filter = kind }
                }
            }
        }
    }

    private var subtitle: String {
        if let error = app.catalog.lastError, app.catalog.entries.isEmpty { return "Couldn’t load the catalog: \(error)" }
        guard let updated = app.catalog.lastUpdated else { return "Loading the catalog…" }
        let auto = app.autoUpdate ? " · auto-update on" : ""
        return "Sourced from Kapeli’s Dash feeds · checked \(updated.formatted(.relative(presentation: .named)))\(auto)"
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            if app.catalog.isRefreshing {
                ProgressView()
                Text("Fetching the docset catalog…").foregroundStyle(.secondary)
            } else {
                ContentUnavailableView(
                    "Catalog unavailable",
                    systemImage: "wifi.slash",
                    description: Text("Connect to the internet once to load the list of docsets.")
                )
                Button("Try Again") { Task { await app.catalog.refresh() } }
                    .neutralButton(prominent: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

private struct FilterPill: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.app(.callout).weight(isOn ? .bold : .regular))
                .foregroundStyle(isOn ? ThemeColors.deep : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                // Selected: filled with the text color. Others: card color with a subtle border.
                .background(Capsule().fill(isOn ? ThemeColors.text : (hovering ? ThemeColors.raised : ThemeColors.base)))
                .overlay(Capsule().strokeBorder(isOn ? ThemeColors.text : ThemeColors.border, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: isOn)
        .animation(.snappy(duration: 0.12), value: hovering)
    }
}

private struct UpdatesBanner: View {
    @Environment(AppModel.self) private var app
    let entries: [CatalogEntry]

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.app(.title2))
                .foregroundStyle(ThemeColors.swatch(.orange).gradient)
            VStack(alignment: .leading, spacing: 2) {
                Text(entries.count == 1 ? "1 update available" : "\(entries.count) updates available")
                    .font(.app(.headline))
                Text(entries.map(\.title).joined(separator: ", "))
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if app.autoUpdate && entries.allSatisfy({ app.downloads.job(for: $0) != nil }) {
                Label("Updating automatically", systemImage: "arrow.triangle.2.circlepath")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            } else {
                Button("Update All") { entries.forEach(app.downloads.download) }
                    .buttonStyle(.glassProminent)
            }
        }
        .padding(16)
        .glassEffect(.regular.tint(ThemeColors.swatch(.orange).opacity(0.12)), in: .rect(cornerRadius: 18))
    }
}

struct CatalogCard: View {
    @Environment(AppModel.self) private var app
    let entry: CatalogEntry
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            DocsetIconView(image: app.catalog.icon(for: entry), size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.app(.headline))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !entry.version.isEmpty { Text(entry.version).monospacedDigit() }
                    if let size = entry.size, size > 0 {
                        Text("·")
                        Text(Format.bytes(size))
                    }
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !entry.otherVersions.isEmpty {
                VersionMenu(entry: entry)
            }
            DocsetActionButton(entry: entry)
        }
        .padding(14)
        .cardSurface(cornerRadius: 18, hovering: hovering)
        .animation(.snappy(duration: 0.18), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu {
            if let docset = app.installed(entry) { DocsetContextMenu(docset: docset) }
        }
    }
}

/// Get / progress / open / update button for a catalog entry.
struct DocsetActionButton: View {
    @Environment(AppModel.self) private var app
    let entry: CatalogEntry

    var body: some View {
        if let job = app.downloads.job(for: entry) {
            switch job.phase {
            case .downloading:
                Button { app.downloads.cancel(entry) } label: {
                    ProgressRing(progress: job.progress)
                        .overlay(Image(systemName: "stop.fill").font(.app(size: 7)).foregroundStyle(.tint))
                }
                .buttonStyle(.plain)
                .help("Cancel download")
            case .extracting:
                ProgressRing(progress: nil)
            case .failed:
                Button("Retry") { app.downloads.download(entry) }
                    .buttonStyle(.glass)
                    .tint(ThemeColors.swatch(.red))
            }
        } else if app.hasUpdate(entry) {
            Button("Update") { app.downloads.download(entry) }
                .buttonStyle(.glassProminent)
                .tint(ThemeColors.swatch(.orange))
        } else if let docset = app.installed(entry) {
            Button("Open") { app.open(docset) }
                .neutralButton()
        } else {
            Button {
                app.downloads.download(entry)
            } label: {
                Label("Get", systemImage: "arrow.down")
                    .labelStyle(.titleAndIcon)
            }
            .neutralButton(prominent: true)
        }
    }
}

/// Installs a specific older version next to the latest (e.g. Python 3.12 for an older project).
struct VersionMenu: View {
    @Environment(AppModel.self) private var app
    let entry: CatalogEntry

    var body: some View {
        Menu {
            Section("Install a specific version") {
                ForEach(entry.otherVersions.prefix(60)) { ref in
                    let pinned = entry.pinned(ref)
                    if let docset = app.library.docset(id: pinned.name) {
                        Button { app.open(docset) } label: {
                            Label("\(ref.version) — installed", systemImage: "checkmark")
                        }
                    } else if app.downloads.job(for: pinned) != nil {
                        Text("\(ref.version) — downloading…")
                    } else {
                        Button(ref.version) { app.downloads.download(pinned) }
                    }
                }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.app(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("\(entry.otherVersions.count) other versions")
    }
}
