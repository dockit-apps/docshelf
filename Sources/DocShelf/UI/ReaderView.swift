import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    private var reader: ReaderModel { app.reader }
    private var docset: Docset? { reader.currentDocsetID.flatMap(app.library.docset(id:)) }

    var body: some View {
        @Bindable var reader = app.reader
        ZStack {
            AmbientBackground()

            DocWebView(reader: reader)
                .overlay(alignment: .top) {
                    if reader.isLoading {
                        LoadingBar(progress: reader.progress)
                            .transition(.opacity)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.separator.opacity(0.7), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 18, y: 6)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .padding(.top, 4)
                .overlay(alignment: .topTrailing) {
                    if reader.isFindVisible {
                        FindBar()
                            .padding(.top, 16)
                            .padding(.trailing, 28)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
        }
        .animation(.easeOut(duration: 0.2), value: reader.isLoading)
        .animation(.snappy(duration: 0.25), value: reader.isFindVisible)
        .inspector(isPresented: $reader.showOutline) {
            OutlinePanel()
                .inspectorColumnWidth(min: 200, ideal: 250, max: 360)
        }
        .navigationTitle(docset?.title ?? "Documentation")
        .navigationSubtitle(reader.pageTitle)
        .onAppear { reader.setSystemDark(colorScheme == .dark) }
        .onChange(of: colorScheme) { _, scheme in reader.setSystemDark(scheme == .dark) }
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
                Button { reader.isFindVisible ? reader.hideFind() : reader.showFind() } label: {
                    Label("Find in Page", systemImage: "text.page.badge.magnifyingglass")
                }
                .help("Find in page (⌘F)")
                ReadingMenu()
                Button { reader.showOutline.toggle() } label: {
                    Label("Outline", systemImage: "sidebar.right")
                }
                .help("Show page outline (⌥⌘O)")
            }
        }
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
        @Bindable var reader = app.reader
        Menu {
            Picker("Style", selection: $reader.enhancedStyling) {
                Label("Polished", systemImage: "sparkles").tag(true)
                Label("Original", systemImage: "doc.richtext").tag(false)
            }
            .pickerStyle(.inline)

            Toggle(isOn: $reader.themePages) {
                Label("Match Pages to Theme", systemImage: "paintpalette")
            }

            Divider()

            Button { reader.zoom(by: 0.1) } label: { Label("Larger Text", systemImage: "textformat.size.larger") }
            Button { reader.zoom(by: -0.1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
            Button { reader.resetZoom() } label: {
                Label("Actual Size (\(Int((reader.zoom * 100).rounded()))%)", systemImage: "1.magnifyingglass")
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
