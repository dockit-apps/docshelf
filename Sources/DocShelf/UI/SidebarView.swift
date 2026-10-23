import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @FocusState private var searchFocused: Bool
    @ViewState private var backspaceMonitor = MonitorBox()

    final class MonitorBox { var value: Any? }

    private var isSearching: Bool { !app.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            SearchField(query: $app.query, focused: $searchFocused, onMove: moveSelection, onSubmit: { submit() },
                        onSubmitTarget: { submit(in: $0) })
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)

            if !app.library.docsets.isEmpty {
                ScopeBar()
                    .padding(.bottom, 6)
            }

            if isSearching {
                ResultsList()
            } else if let id = app.searchScope, let docset = app.library.docset(id: id) {
                ScopeHint(docset: docset)
            } else {
                LibraryList()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DownloadsTray()
        }
        // The theme's window color rather than the system sidebar material.
        .background(ThemeColors.deep.ignoresSafeArea())
        .animation(.snappy(duration: 0.22), value: app.searchScope)
        .onChange(of: app.searchFocusRequest) { searchFocused = true }
        .onChange(of: searchFocused) { _, focused in app.isSearchFieldFocused = focused }
        .onAppear {
            searchFocused = true
            installBackspaceMonitor()
        }
        .onDisappear {
            if let monitor = backspaceMonitor.value { NSEvent.removeMonitor(monitor) }
            backspaceMonitor.value = nil
        }
    }

    /// Backspace in the empty search field removes the language token. The text field
    /// swallows Backspace before SwiftUI's key handlers see it, so watch key events directly.
    private func installBackspaceMonitor() {
        guard backspaceMonitor.value == nil else { return }
        backspaceMonitor.value = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [app] event in
            let isBackspace = event.keyCode == 51
            guard isBackspace, app.isSearchFieldFocused, app.query.isEmpty, app.searchScope != nil else { return event }
            app.searchScope = nil
            return nil
        }
    }

    private func moveSelection(_ delta: Int) {
        let hits = app.search.hits
        guard !hits.isEmpty else { return }
        let current = hits.firstIndex { $0.id == app.selectedHitID } ?? (delta > 0 ? -1 : hits.count)
        let next = min(max(current + delta, 0), hits.count - 1)
        app.selectedHitID = hits[next].id
    }

    private func submit(in target: AppModel.OpenTarget = .current) {
        if app.selectedHitID == nil { moveSelection(1) }
        if let hit = app.search.hits.first(where: { $0.id == app.selectedHitID }) { app.open(hit, in: target) }
    }
}

// MARK: - Search field

private struct SearchField: View {
    @Environment(AppModel.self) private var app
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onSubmitTarget: (AppModel.OpenTarget) -> Void

    private var scope: Docset? { app.searchScope.flatMap(app.library.docset(id:)) }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.app(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)

            if let scope {
                ScopeToken(docset: scope) { app.searchScope = nil }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            TextField(scope.map { "Search \($0.title)" } ?? "Search all docs", text: $query)
                .textFieldStyle(.plain)
                .font(.app(size: 14))
                .focused(focused)
                .onSubmit(onSubmit)
                .onKeyPress(keys: [.return]) { press in
                    // ⌘↩ opens the selected result in a new tab, ⌥↩ in split view.
                    if press.modifiers.contains(.command) { onSubmitTarget(.newTab); return .handled }
                    if press.modifiers.contains(.option) { onSubmitTarget(.split); return .handled }
                    return .ignored
                }
                .onKeyPress(.downArrow) { onMove(1); return .handled }
                .onKeyPress(.upArrow) { onMove(-1); return .handled }
                .onKeyPress(.escape) {
                    if !query.isEmpty { query = ""; return .handled }
                    if app.searchScope != nil { app.searchScope = nil; return .handled }
                    return .ignored
                }

            if query.isEmpty && scope == nil {
                Text("⌘K")
                    .font(.app(.caption).weight(.medium).monospaced())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
            } else if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.2), value: scope?.id)
    }
}

/// The selected language shown inside the search field.
private struct ScopeToken: View {
    @Environment(AppModel.self) private var app
    let docset: Docset
    let onClear: () -> Void

    var body: some View {
        let color = app.color(forDocsetID: docset.id)
        HStack(spacing: 5) {
            DocsetIconView(image: app.icon(for: docset), size: 16)
            Text(docset.title)
                .font(.app(size: 12, weight: .semibold))
                .lineLimit(1)
            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.app(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("Search all docs")
        }
        .foregroundStyle(color)
        .padding(.leading, 3)
        .padding(.trailing, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 0.5))
        .fixedSize()
    }
}

// MARK: - Language picker

/// Horizontal row of installed docsets; picking one limits search to it.
private struct ScopeBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ScopePill(
                        title: "All",
                        icon: nil,
                        color: ThemeColors.accent,
                        isSelected: app.searchScope == nil
                    ) { app.searchIn(nil) }
                        .id("all")

                    ForEach(app.library.orderedDocsets) { docset in
                        ScopePill(
                            title: docset.title,
                            icon: app.icon(for: docset),
                            color: app.color(forDocsetID: docset.id),
                            isSelected: app.searchScope == docset.id
                        ) {
                            app.searchIn(app.searchScope == docset.id ? nil : docset)
                        }
                        .id(docset.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
            }
            .onChange(of: app.searchScope) { _, id in
                withAnimation(.smooth) { proxy.scrollTo(id ?? "all", anchor: .center) }
            }
        }
    }
}

private struct ScopePill: View {
    let title: String
    let icon: NSImage?
    let color: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    DocsetIconView(image: icon, size: 16)
                } else {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.app(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.app(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? color : .primary)
            .padding(.leading, icon == nil ? 9 : 4)
            .padding(.trailing, 9)
            .padding(.vertical, 4)
            // The whole capsule is clickable, not just the icon and text glyphs.
            .contentShape(Capsule())
            // Glass is purely visual here; an interactive glass layer swallows some clicks.
            .glassEffect(isSelected ? .regular.tint(color.opacity(0.28)) : .regular, in: .capsule)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: isSelected)
        .help(icon == nil ? "Search all docs" : "Search only \(title)")
    }
}

/// Shown when a language is picked but nothing has been typed yet.
private struct ScopeHint: View {
    @Environment(AppModel.self) private var app
    let docset: Docset

    var body: some View {
        let color = app.color(forDocsetID: docset.id)
        VStack(spacing: 14) {
            DocsetIconView(image: app.icon(for: docset), size: 56)
                .shadow(color: color.opacity(0.35), radius: 14, y: 4)
            VStack(spacing: 4) {
                Text("Searching \(docset.title)")
                    .font(.app(.headline))
                Text("\(Format.number(app.search.entryCounts[docset.id] ?? 0)) entries · start typing")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            }
            Button { app.open(docset) } label: {
                Label("Open \(docset.title)", systemImage: "book")
            }
            .neutralButton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
        .transition(.opacity)
    }
}

// MARK: - Library list (no query)

private struct LibraryList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                NavRow(title: "Library", systemImage: "books.vertical.fill", isSelected: app.route == .home) {
                    app.route = .home
                }
                NavRow(
                    title: "Get Docsets",
                    systemImage: "arrow.down.circle.fill",
                    isSelected: app.route == .catalog,
                    badge: app.updatableEntries.count
                ) {
                    app.route = .catalog
                }
            }

            if app.library.docsets.isEmpty {
                Section("Installed") {
                    Text("Nothing installed yet")
                        .foregroundStyle(.secondary)
                        .font(.app(.callout))
                }
            }
            // Languages and frameworks, then cheatsheets, then Rust crates.
            ForEach(app.library.groups) { group in
                Section(group.title) {
                    ForEach(group.docsets) { docset in
                        DocsetRow(docset: docset)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }
}

private struct NavRow: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                    .symbolRenderingMode(.hierarchical)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.app(.caption2).weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ThemeColors.accent, in: Capsule())
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? ThemeColors.accent.opacity(0.18) : .clear)
                .padding(.horizontal, 8)
        )
    }
}

private struct DocsetRow: View {
    @Environment(AppModel.self) private var app
    let docset: Docset

    private var isCurrent: Bool { app.route == .reader && app.reader.currentDocsetID == docset.id }

    var body: some View {
        Button { app.open(docset) } label: {
            HStack(spacing: 10) {
                DocsetIconView(image: app.icon(for: docset), size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(docset.title).lineLimit(1)
                    if let version = docset.version, !version.isEmpty {
                        Text(version).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if app.library.hasUpdate(docset, in: app.catalog) {
                    Circle().fill(ThemeColors.swatch(.orange)).frame(width: 7, height: 7).help("Update available")
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? ThemeColors.accent.opacity(0.18) : .clear)
                .padding(.horizontal, 8)
        )
        .contextMenu { DocsetContextMenu(docset: docset) }
    }
}

struct DocsetContextMenu: View {
    @Environment(AppModel.self) private var app
    let docset: Docset

    var body: some View {
        Button("Open") { app.open(docset) }
        Button("Open in New Tab") { app.open(docset, in: .newTab) }
        Button("Search in \(docset.title)") { app.searchIn(docset) }
        if let entry = app.catalog.entry(named: docset.id), app.hasUpdate(entry) {
            Button("Update to \(entry.version)") { app.downloads.download(entry) }
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([docset.bundleURL]) }
        Button("Move to Trash", role: .destructive) { app.remove(docset) }
    }
}

// MARK: - Search results

private struct ResultsList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let search = app.search
        Group {
            if search.hits.isEmpty {
                ContentUnavailableView {
                    Label(app.library.docsets.isEmpty ? "No docsets installed" : "No matches",
                          systemImage: "text.magnifyingglass")
                } description: {
                    Text(app.library.docsets.isEmpty
                         ? "Download a docset to start searching."
                         : app.searchScope == nil
                            ? "Tip: pick a language above, or type py: to search only Python."
                            : "Try another term, or search all docs.")
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $app.selectedHitID) {
                        if search.isGrouped {
                            ForEach(search.groups) { group in
                                Section {
                                    ForEach(group.hits) { hit in
                                        ResultRow(hit: hit, query: app.query, showsDocset: true)
                                            .tag(hit.id)
                                            .id(hit.id)
                                    }
                                    if group.total > group.hits.count {
                                        ShowAllRow(group: group)
                                    }
                                } header: {
                                    GroupHeader(group: group)
                                }
                            }
                        } else {
                            ForEach(search.hits) { hit in
                                ResultRow(hit: hit, query: app.query, showsDocset: app.searchScope == nil)
                                    .tag(hit.id)
                                    .id(hit.id)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .onChange(of: app.selectedHitID) { _, id in
                        guard let id, let hit = search.hits.first(where: { $0.id == id }) else { return }
                        app.open(hit)
                        withAnimation(.snappy) { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if !search.scopedDocsetIDs.isEmpty {
                MultiScopeBanner(ids: search.scopedDocsetIDs)
            }
        }
    }
}

/// Language header above each group of results.
private struct GroupHeader: View {
    @Environment(AppModel.self) private var app
    let group: ResultGroup

    var body: some View {
        let docset = app.library.docset(id: group.docsetID)
        let color = app.color(forDocsetID: group.docsetID)
        HStack(spacing: 7) {
            DocsetIconView(image: app.icon(forDocsetID: group.docsetID), size: 18)
            Text(docset?.title ?? group.docsetID)
                .font(.app(size: 12, weight: .bold))
                .foregroundStyle(color)
                .textCase(nil)
            if let version = docset?.version, !version.isEmpty {
                Text(version)
                    .font(.app(size: 11))
                    .foregroundStyle(.tertiary)
                    .textCase(nil)
            }
            Spacer()
            Text("\(group.total)\(group.total >= 60 ? "+" : "")")
                .font(.app(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(color.opacity(0.14), in: Capsule())
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
}

private struct ShowAllRow: View {
    @Environment(AppModel.self) private var app
    let group: ResultGroup

    var body: some View {
        let title = app.library.docset(id: group.docsetID)?.title ?? group.docsetID
        Button { app.searchScope = group.docsetID } label: {
            HStack(spacing: 4) {
                Text("Show all in \(title)")
                Image(systemName: "arrow.right")
                    .font(.app(size: 9, weight: .bold))
            }
            .font(.app(.caption).weight(.medium))
            .foregroundStyle(app.color(forDocsetID: group.docsetID))
            .padding(.leading, 38)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .selectionDisabled()
    }
}

private struct MultiScopeBanner: View {
    @Environment(AppModel.self) private var app
    let ids: [String]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "scope")
            Text(ids.compactMap { app.library.docset(id: $0)?.title }.joined(separator: ", "))
                .lineLimit(1)
        }
        .font(.app(.caption).weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassEffect(.regular.tint(ThemeColors.accent.opacity(0.25)), in: .capsule)
        .padding(.top, 2)
    }
}

private struct ResultRow: View {
    @Environment(AppModel.self) private var app
    let hit: SearchHit
    let query: String
    /// Show which language the hit belongs to (off when searching inside one docset).
    let showsDocset: Bool

    var body: some View {
        let typeColor = EntryStyle.style(for: hit.type).color
        HStack(spacing: 10) {
            if showsDocset {
                DocsetIconView(image: app.icon(forDocsetID: hit.docsetID), size: 28)
                    .overlay(alignment: .bottomTrailing) {
                        EntryTypeBadge(type: hit.type, size: 14)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4.2, style: .continuous)
                                    .strokeBorder(.background, lineWidth: 1.5)
                            )
                            .offset(x: 4, y: 4)
                    }
                    .padding(.trailing, 2)
            } else {
                EntryTypeBadge(type: hit.type, size: 22)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(highlighted(hit.name, query: query))
                    .font(.app(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(hit.type)
                        .foregroundStyle(typeColor)
                    if showsDocset {
                        Circle()
                            .fill(.tertiary)
                            .frame(width: 2.5, height: 2.5)
                        Text(app.library.docset(id: hit.docsetID)?.title ?? hit.docsetID)
                            .foregroundStyle(app.color(forDocsetID: hit.docsetID))
                    }
                }
                .font(.app(size: 11, weight: .medium))
                .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("Open in New Tab") { app.open(hit, in: .newTab) }
            Button("Open in Split View") { app.open(hit, in: .split) }
        }
    }
}
