import AppKit
import SwiftUI

/// "Rust Crates" in Get Docsets: search crates.io, import a Cargo project, build docs locally.
struct CratesPane: View {
    @Environment(AppModel.self) private var app
    let query: String

    @ViewState private var results: [CratesIO.Crate] = []
    @ViewState private var isSearching = false
    @ViewState private var searchError: String?
    @ViewState private var importList: ImportList?

    struct ImportList: Identifiable {
        let id = UUID()
        let folder: URL
        let dependencies: [CargoProject.Dependency]
    }

    private var installed: [Docset] {
        app.library.docsets.filter { $0.meta?.kind == .package }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !app.crates.isCargoAvailable {
                Label("Rust isn't installed, so crate docs can't be built. Install it from rustup.rs, then reopen DocShelf.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(ThemeColors.swatch(.yellow))
                    .padding(14)
                    .cardSurface(cornerRadius: 14)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Docs for any crate, built offline")
                        .font(.app(.headline))
                    Text("Search crates.io above, or import the dependencies of a Cargo project. Docs are built on your Mac with cargo doc.")
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { pickProject() } label: {
                    Label("Import Cargo Project…", systemImage: "folder.badge.plus")
                }
                .neutralButton(prominent: true)
                .disabled(!app.crates.isCargoAvailable)
            }

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                if installed.isEmpty {
                    Text("Try searching for tokio, axum or serde.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Installed crates").font(.app(.title3).weight(.semibold))
                    grid(installed.map { docset in
                        CrateRow.Model(name: CrateDocset.crateName(fromDocsetName: docset.catalogName) ?? docset.title,
                                       version: docset.version ?? "", description: docset.isPinned ? "Pinned to \(docset.version ?? "")" : "Tracks the latest version",
                                       downloads: nil)
                    })
                }
            } else if isSearching && results.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
            } else if let searchError {
                Text(searchError).foregroundStyle(.secondary)
            } else {
                grid(results.map { CrateRow.Model(name: $0.name, version: $0.latest, description: $0.description, downloads: $0.downloads) })
            }
        }
        .task(id: query) { await search() }
        .sheet(item: $importList) { list in
            ImportSheet(list: list)
        }
    }

    private func grid(_ models: [CrateRow.Model]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14)], spacing: 14) {
            ForEach(models) { CrateRow(model: $0) }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await CratesIO.search(q)
            guard !Task.isCancelled else { return }
            results = found
            searchError = found.isEmpty ? "No crates found." : nil
        } catch {
            if !Task.isCancelled { searchError = "crates.io isn't reachable right now." }
        }
    }

    private func pickProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = []
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Rust project folder (or its Cargo.toml)"
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importList = ImportList(folder: url, dependencies: CargoProject.dependencies(in: url))
    }
}

/// One crate with its build / open button.
private struct CrateRow: View {
    @Environment(AppModel.self) private var app
    let model: Model
    @ViewState private var hovering = false

    struct Model: Identifiable {
        let name: String
        let version: String
        let description: String?
        let downloads: Int?
        var id: String { name }
    }

    var body: some View {
        let installed = app.installedCrate(model.name)
        HStack(spacing: 12) {
            DocsetIconView(image: app.catalog.entry(named: "Rust").flatMap(app.catalog.icon(for:)), size: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.name).font(.app(.headline))
                    Text(model.version).font(.app(.caption)).foregroundStyle(.secondary)
                }
                if let description = model.description {
                    Text(description.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let downloads = model.downloads {
                    Text("\(downloads.formatted(.number.notation(.compactName))) downloads")
                        .font(.app(.caption2))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            action(installed: installed)
        }
        .padding(14)
        .cardSurface(cornerRadius: 16, hovering: hovering)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
    }

    @ViewBuilder
    private func action(installed: Docset?) -> some View {
        if let job = app.crates.job(for: model.name) {
            switch job.phase {
            case let .failed(message):
                Button("Retry") { app.crates.build(job.request) }
                    .neutralButton()
                    .help(message)
            default:
                ProgressRing(progress: nil)
            }
        } else if let installed {
            Button("Open") { app.open(installed) }
                .neutralButton()
        } else {
            Button {
                app.crates.build(.init(crate: model.name, version: nil, pinned: false))
            } label: {
                Label("Get", systemImage: "hammer")
            }
            .neutralButton(prominent: true)
            .disabled(!app.crates.isCargoAvailable)
        }
    }
}

/// Pick which of a project's dependencies to build (at their Cargo.lock versions).
private struct ImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let list: CratesPane.ImportList
    @ViewState private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import \(list.folder.lastPathComponent)")
                    .font(.app(.title3).weight(.bold))
                Text(list.dependencies.isEmpty
                     ? "No crates.io dependencies found in this folder."
                     : "Pick the crates to build. Versions come from Cargo.lock and stay pinned.")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            }
            if !list.dependencies.isEmpty {
                HStack {
                    Button("Select All") { selected = Set(list.dependencies.map(\.name)) }
                    Button("Select None") { selected = [] }
                }
                .buttonStyle(.link)
                .font(.app(.callout))

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(list.dependencies) { dep in
                            Toggle(isOn: Binding(
                                get: { selected.contains(dep.name) },
                                set: { if $0 { selected.insert(dep.name) } else { selected.remove(dep.name) } }
                            )) {
                                HStack {
                                    Text(dep.name)
                                    Spacer()
                                    Text(dep.lockedVersion ?? "latest")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if let docset = app.library.docset(id: dep.lockedVersion.map { "rs-\(dep.name)@\($0)" } ?? "rs-\(dep.name)") {
                                        Text("installed \(docset.version ?? "")").foregroundStyle(ThemeColors.swatch(.green))
                                    }
                                }
                                .font(.app(.callout))
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                .frame(minHeight: 200, maxHeight: 380)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Build \(selected.count) crate\(selected.count == 1 ? "" : "s")") {
                    for dep in list.dependencies where selected.contains(dep.name) {
                        app.crates.build(.init(crate: dep.name, version: dep.lockedVersion, pinned: dep.lockedVersion != nil))
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 480)
        .themed(ThemeStore.shared.current)
    }
}
