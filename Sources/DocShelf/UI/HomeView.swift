import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app

    private static let suggestedNames = [
        "Python", "JavaScript", "TypeScript", "Swift", "Rust", "Go", "React",
        "NodeJS", "HTML", "CSS", "Bash", "Docker", "PostgreSQL", "Git",
    ]

    private var suggestions: [CatalogEntry] {
        Self.suggestedNames.compactMap(app.catalog.entry(named:)).filter { app.installed($0) == nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                hero

                if !app.library.docsets.isEmpty {
                    section("Your Library") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                            ForEach(app.library.docsets) { docset in
                                LibraryTile(docset: docset)
                            }
                        }
                    }
                }

                if !suggestions.isEmpty {
                    section(app.library.docsets.isEmpty ? "Popular docsets to get started" : "Popular docsets") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                            ForEach(suggestions.prefix(8)) { entry in
                                CatalogCard(entry: entry)
                            }
                        }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 1300)
            .frame(maxWidth: .infinity)
        }
        .background(AmbientBackground())
        .navigationTitle("Library")
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DocShelf")
                        .font(.app(size: 38, weight: .bold, design: .rounded))
                    Text("All your documentation, available offline.")
                        .font(.app(.title3))
                        .foregroundStyle(.secondary)
                }
            }

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button { app.focusSearch() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                            Text("Search \(Format.number(app.search.totalEntries)) entries")
                            Spacer()
                            Text("⌘K").font(.app(.callout).monospaced()).foregroundStyle(.secondary)
                        }
                        .font(.app(.title3))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: 460)
                    }
                    .neutralButton()
                    .disabled(app.library.docsets.isEmpty)

                    Button { app.route = .catalog } label: {
                        Label("Get Docsets", systemImage: "arrow.down.circle")
                            .font(.app(.title3))
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                    }
                    .neutralButton(prominent: true)
                }
            }

            HStack(spacing: 8) {
                Chip(text: "\(app.library.docsets.count) docsets", systemImage: "shippingbox.fill", tint: ThemeColors.swatch(.blue))
                Chip(text: "\(Format.number(app.search.totalEntries)) entries", systemImage: "list.bullet", tint: ThemeColors.swatch(.purple))
                if app.search.isIndexing {
                    Chip(text: "Indexing…", systemImage: "hourglass", tint: ThemeColors.swatch(.orange))
                }
                Chip(text: "Works offline", systemImage: "wifi.slash", tint: ThemeColors.swatch(.green))
            }
        }
        .padding(.top, 8)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.app(.title2).weight(.semibold))
            content()
        }
    }
}

private struct LibraryTile: View {
    @Environment(AppModel.self) private var app
    let docset: Docset
    @ViewState private var hovering = false

    var body: some View {
        Button { app.open(docset) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    DocsetIconView(image: app.icon(for: docset), size: 44)
                    Spacer()
                    if app.library.hasUpdate(docset, in: app.catalog) {
                        Chip(text: "Update", tint: ThemeColors.swatch(.orange))
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(docset.title)
                        .font(.app(.headline))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if let version = docset.version, !version.isEmpty { Text(version) }
                        if let count = app.search.entryCounts[docset.id] {
                            Text("·")
                            Text("\(Format.number(count)) entries")
                        }
                    }
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .scaleEffect(hovering ? 1.03 : 1)
        .shadow(color: .black.opacity(hovering ? 0.12 : 0), radius: 14, y: 6)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu { DocsetContextMenu(docset: docset) }
    }
}
