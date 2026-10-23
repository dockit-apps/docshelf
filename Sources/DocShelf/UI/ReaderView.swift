import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    private var reader: ReaderModel { app.reader }
    private var docset: Docset? { reader.currentDocsetID.flatMap(app.library.docset(id:)) }

    var body: some View {
        @Bindable var settings = ReaderSettings.shared
        let tabs = app.tabs
        ZStack {
            AmbientBackground()

            VStack(spacing: 8) {
                TabStrip()
                HStack(spacing: 10) {
                    ReaderPane(tab: tabs.primary, isFocused: tabs.focusedID == tabs.primaryID, showsFocus: tabs.isSplit)
                        .id(tabs.primary.id)
                    if let secondary = tabs.secondary {
                        ReaderPane(tab: secondary, isFocused: tabs.focusedID == secondary.id, showsFocus: true)
                            .id(secondary.id)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    // A card beside the page rather than a full-height inspector column,
                    // so nothing runs up into the toolbar.
                    if settings.showOutline {
                        OutlinePanel()
                            .frame(width: 250)
                            .frame(maxHeight: .infinity)
                            .cardSurface(cornerRadius: 14)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .padding(.top, 4)
        }
        .animation(.snappy(duration: 0.25), value: tabs.secondaryID)
        .animation(.snappy(duration: 0.25), value: settings.showOutline)
        .animation(.snappy(duration: 0.2), value: tabs.tabs.map(\.id))
        .navigationTitle(docset?.title ?? "Documentation")
        .navigationSubtitle(reader.pageTitle)
        .onAppear { tabs.tabs.forEach { $0.setSystemDark(colorScheme == .dark) } }
        .onChange(of: colorScheme) { _, scheme in tabs.tabs.forEach { $0.setSystemDark(scheme == .dark) } }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { reader.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(!reader.canGoBack)
                Button { reader.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!reader.canGoForward)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if let docset {
                    Button { app.open(docset) } label: { Label("Docset Home", systemImage: "house") }
                        .help("Go to the \(docset.title) start page")
                }
                Button {
                    if let page = reader.currentPage { app.userData.toggleBookmark(page) }
                } label: {
                    Label("Bookmark", systemImage: app.userData.isBookmarked(reader.currentPage) ? "bookmark.fill" : "bookmark")
                }
                .disabled(!reader.hasPage)
                .help("Bookmark this page (⌘D)")
                Button { reader.isFindVisible ? reader.hideFind() : reader.showFind() } label: {
                    Label("Find in Page", systemImage: "text.page.badge.magnifyingglass")
                }
                .help("Find in page (⌘F)")
                Button { tabs.toggleSplit() } label: {
                    Label("Split View", systemImage: tabs.isSplit ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                }
                .help("Show two pages side by side (⌘\\)")
                ReadingMenu()
                Button { settings.showOutline.toggle() } label: {
                    Label("Outline", systemImage: "sidebar.right")
                }
                .help("Show page outline (⌥⌘O)")
            }
        }
    }
}

// MARK: - Panes

/// One reading pane: a tab's web view in a rounded card (or an empty-tab placeholder).
private struct ReaderPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    let tab: ReaderModel
    let isFocused: Bool
    /// Highlight the focused pane (only meaningful in split view).
    let showsFocus: Bool

    var body: some View {
        let highlighted = showsFocus && isFocused
        Group {
            if tab.hasPage {
                DocWebView(reader: tab)
                    .overlay(alignment: .top) {
                        if tab.isLoading {
                            LoadingBar(progress: tab.progress)
                                .transition(.opacity)
                        }
                    }
            } else {
                EmptyTabView()
                    .background(Color(hex: 0x1D2021), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture { app.tabs.focus(tab) }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(highlighted ? ThemeColors.accent.opacity(0.75) : Color.primary.opacity(0.12),
                              lineWidth: highlighted ? 1.5 : 0.5)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 18, y: 6)
        .overlay(alignment: .topTrailing) {
            if tab.isFindVisible && isFocused {
                FindBar()
                    .padding(.top, 12)
                    .padding(.trailing, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: tab.isLoading)
        .animation(.snappy(duration: 0.25), value: tab.isFindVisible)
        .animation(.snappy(duration: 0.2), value: highlighted)
    }
}

/// Placeholder for a tab with no page yet.
private struct EmptyTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.app(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            VStack(spacing: 4) {
                Text("New Tab").font(.app(.title3).weight(.semibold))
                Text("Search with ⌘K, or pick a recent page")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(app.userData.recents.prefix(6)) { page in
                    Button { app.open(page) } label: {
                        HStack(spacing: 8) {
                            DocsetIconView(image: app.icon(forDocsetID: page.docsetID), size: 18)
                            Text(page.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .font(.app(.callout))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Tab strip

private struct TabStrip: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let tabs = app.tabs
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs.tabs) { tab in
                        TabChip(tab: tab, isVisible: tabs.isVisible(tab), isFocused: tabs.focusedID == tab.id)
                    }
                }
                .padding(.vertical, 2)
            }
            Button { app.newTab() } label: {
                Image(systemName: "plus")
                    .font(.app(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: .circle)
            .help("New tab (⌘T)")
        }
        .padding(.horizontal, 12)
    }
}

private struct TabChip: View {
    @Environment(AppModel.self) private var app
    let tab: ReaderModel
    let isVisible: Bool
    let isFocused: Bool
    @ViewState private var hovering = false

    var body: some View {
        let title = tab.hasPage ? (tab.pageTitle.isEmpty ? "Loading…" : tab.pageTitle) : "New Tab"
        HStack(spacing: 6) {
            if let id = tab.currentDocsetID {
                DocsetIconView(image: app.icon(forDocsetID: id), size: 16)
            } else {
                Image(systemName: "doc")
                    .font(.app(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.app(size: 12, weight: isFocused ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 170, alignment: .leading)
            Button {
                if !app.tabs.close(tab) { app.route = .home }
            } label: {
                Image(systemName: "xmark")
                    .font(.app(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || isFocused ? 1 : 0)
            .help("Close tab (⌘W)")
        }
        .foregroundStyle(isVisible ? Color.primary : Color.secondary)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(isVisible ? Color(hex: 0x3C3836) : Color.clear)
        )
        .overlay(
            Capsule().strokeBorder(isFocused && app.tabs.isSplit ? ThemeColors.accent.opacity(0.7) : .clear, lineWidth: 1)
        )
        .contentShape(Capsule())
        .onTapGesture { app.tabs.show(tab) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Close Tab") { if !app.tabs.close(tab) { app.route = .home } }
            Button("Close Other Tabs") {
                for other in app.tabs.tabs where other.id != tab.id { app.tabs.close(other) }
            }
            .disabled(app.tabs.tabs.count < 2)
            if let url = tab.currentURL {
                Divider()
                Button("Duplicate Tab") { app.open(url, in: .newTab) }
                Button("Open in Split View") { app.open(url, in: .split) }
            }
        }
        .animation(.snappy(duration: 0.15), value: hovering)
    }
}

// MARK: - Loading bar

private struct LoadingBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(LinearGradient(colors: [ThemeColors.accent.opacity(0.6), ThemeColors.accent], startPoint: .leading, endPoint: .trailing))
                .frame(width: max(24, geo.size.width * progress), height: 3)
                .shadow(color: ThemeColors.accent.opacity(0.5), radius: 4)
                .animation(.smooth, value: progress)
        }
        .frame(height: 3)
        .padding(.horizontal, 14)
        .padding(.top, 1)
    }
}

// MARK: - Reading options

private struct ReadingMenu: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = ReaderSettings.shared
        Menu {
            Picker("Style", selection: $settings.enhancedStyling) {
                Label("Polished", systemImage: "sparkles").tag(true)
                Label("Original", systemImage: "doc.richtext").tag(false)
            }
            .pickerStyle(.inline)

            Toggle(isOn: $settings.showRustdocSidebar) {
                Label("Show Rustdoc Sidebar", systemImage: "sidebar.left")
            }
            Toggle(isOn: $settings.themePages) {
                Label("Match Pages to Theme", systemImage: "paintpalette")
            }

            Divider()

            Button { settings.zoom(by: 0.1) } label: { Label("Larger Text", systemImage: "textformat.size.larger") }
            Button { settings.zoom(by: -0.1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
            Button { settings.resetZoom() } label: {
                Label("Actual Size (\(Int((settings.zoom * 100).rounded()))%)", systemImage: "1.magnifyingglass")
            }
        } label: {
            Label("Reading Options", systemImage: "textformat")
        }
        .help("Reading options")
    }
}

// MARK: - Find bar

private struct FindBar: View {
    @Environment(AppModel.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var reader = app.reader
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in page", text: $reader.findText)
                .textFieldStyle(.plain)
                .frame(width: 200)
                .focused($focused)
                .onSubmit { reader.find() }
                .onChange(of: reader.findText) { reader.find() }
                .onKeyPress(.escape) { reader.hideFind(); return .handled }
            if reader.findMatched == false {
                Text("Not found")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Divider().frame(height: 16)
            Button { reader.find(backwards: true) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .disabled(reader.findText.isEmpty)
            Button { reader.find() } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
                .disabled(reader.findText.isEmpty)
            Button { reader.hideFind() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: reader.findMatched)
        .onAppear { focused = true }
    }
}

// MARK: - Outline

private struct OutlinePanel: View {
    @Environment(AppModel.self) private var app

    private var reader: ReaderModel { app.reader }

    var body: some View {
        let items = reader.outline
        let minLevel = items.map(\.level).min() ?? 1
        VStack(alignment: .leading, spacing: 0) {
            Text("On This Page")
                .font(.app(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

            if items.isEmpty {
                Text(reader.isLoading ? "Loading…" : "No headings on this page")
                    .font(.app(.callout))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(items) { item in
                                OutlineRow(
                                    item: item,
                                    depth: item.level - minLevel,
                                    isActive: item.index == reader.activeHeading
                                ) {
                                    reader.scrollTo(item)
                                }
                                .id(item.index)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 16)
                    }
                    .onChange(of: reader.activeHeading) { _, index in
                        withAnimation(.smooth) { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct OutlineRow: View {
    let item: OutlineItem
    let depth: Int
    let isActive: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(isActive ? ThemeColors.accent : .clear)
                    .frame(width: 3, height: 14)
                Text(item.text)
                    .font(depth == 0 ? .app(.callout).weight(.semibold) : .app(.callout))
                    .foregroundStyle(isActive ? ThemeColors.accent : depth == 0 ? .primary : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(min(depth, 3)) * 12)
            .padding(.vertical, 5)
            .padding(.trailing, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.06) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: isActive)
    }
}
