import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                hero

                if !app.userData.recents.isEmpty {
                    section("Continue Reading", trailing: AnyView(
                        Button("Clear") { app.userData.clearRecents() }
                            .buttonStyle(.plain)
                            .font(.app(.callout))
                            .foregroundStyle(.secondary)
                    )) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                            ForEach(app.userData.recents.prefix(6)) { page in
                                PageCard(page: page, systemImage: "clock")
                            }
                        }
                    }
                }

                if !app.userData.bookmarks.isEmpty {
                    section("Bookmarks") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                            ForEach(app.userData.bookmarks) { page in
                                PageCard(page: page, systemImage: "bookmark.fill")
                            }
                        }
                    }
                }

                if !app.library.docsets.isEmpty {
                    ForEach(app.library.groups) { group in
                        section(group.title == "Docsets" ? "Your Library" : group.title) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                                ForEach(group.docsets) { docset in
                                    LibraryTile(docset: docset)
                                }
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

    private func section<Content: View>(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.app(.title2).weight(.semibold))
                Spacer()
                if let trailing { trailing }
            }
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
        .cardSurface(cornerRadius: 20, hovering: hovering)
        .shadow(color: .black.opacity(hovering ? 0.12 : 0), radius: 14, y: 6)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu { DocsetContextMenu(docset: docset) }
    }
}

/// A recently viewed or bookmarked page.
private struct PageCard: View {
    @Environment(AppModel.self) private var app
    let page: PageRef
    let systemImage: String
    @ViewState private var hovering = false

    var body: some View {
        let docset = app.library.docset(id: page.docsetID)
        Button { app.open(page) } label: {
            HStack(spacing: 12) {
                DocsetIconView(image: app.icon(forDocsetID: page.docsetID), size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(page.title)
                        .font(.app(.callout).weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Image(systemName: systemImage)
                        Text(docset?.title ?? page.docsetID)
                            .foregroundStyle(app.color(forDocsetID: page.docsetID))
                        Text("·")
                        Text(page.date, format: .relative(presentation: .named))
                    }
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .cardSurface(cornerRadius: 16, hovering: hovering)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
        .contextMenu {
            Button("Open in New Tab") { app.open(page, in: .newTab) }
            Button("Open in Split View") { app.open(page, in: .split) }
            Divider()
            if app.userData.isBookmarked(page) {
                Button("Remove Bookmark") { app.userData.toggleBookmark(page) }
            } else {
                Button("Bookmark") { app.userData.toggleBookmark(page) }
            }
        }
    }
}
