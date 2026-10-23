import SwiftUI

@main
struct DocShelfApp: App {
    @ViewState private var app = AppModel()

    init() {
        // Lets `swift run` behave like a normal app (dock icon, key window).
        NSApplication.shared.setActivationPolicy(.regular)
        // AppKit chrome (menus, scroll views, web views) follows the theme's light/dark mode.
        ThemeStore.shared.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(app)
                .frame(minWidth: 960, minHeight: 620)
                .task { await app.start() }
        }
        .defaultSize(width: 1320, height: 860)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { app.newTab() }
                    .keyboardShortcut("t")
                Button("Close Tab") { app.closeTabOrWindow() }
                    .keyboardShortcut("w")
            }
            CommandGroup(after: .appInfo) {
                Toggle("Automatically Update Docsets", isOn: Binding(
                    get: { app.autoUpdate },
                    set: { app.autoUpdate = $0 }
                ))
                Button("Check for Docset Updates") { Task { await app.checkForUpdates(force: true) } }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
            }
            CommandGroup(after: .textEditing) {
                Button("Search Documentation") { app.focusSearch() }
                    .keyboardShortcut("k")
                Divider()
                Button("Find in Page") { app.reader.showFind() }
                    .keyboardShortcut("f")
                    .disabled(app.route != .reader)
                Button("Find Next") { app.reader.find() }
                    .keyboardShortcut("g")
                    .disabled(app.route != .reader || app.reader.findText.isEmpty)
                Button("Find Previous") { app.reader.find(backwards: true) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(app.route != .reader || app.reader.findText.isEmpty)
                Divider()
                Button(ReaderSettings.shared.showOutline ? "Hide Page Outline" : "Show Page Outline") { ReaderSettings.shared.showOutline.toggle() }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    .disabled(app.route != .reader)
            }
            CommandMenu("Tabs") {
                Button("Next Tab") { app.tabs.selectNext(1) }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Previous Tab") { app.tabs.selectNext(-1) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                Divider()
                Button(app.tabs.isSplit ? "Close Split View" : "Split View") { app.tabs.toggleSplit(); app.route = .reader }
                    .keyboardShortcut("\\")
                Divider()
                Button(app.userData.isBookmarked(app.reader.currentPage) ? "Remove Bookmark" : "Bookmark Page") {
                    if let page = app.reader.currentPage { app.userData.toggleBookmark(page) }
                }
                .keyboardShortcut("d")
                .disabled(!app.reader.hasPage)
            }
            CommandMenu("Navigate") {
                Button("Back") { app.reader.goBack() }
                    .keyboardShortcut("[")
                    .disabled(!app.reader.canGoBack)
                Button("Forward") { app.reader.goForward() }
                    .keyboardShortcut("]")
                    .disabled(!app.reader.canGoForward)
                Divider()
                Button("Library") { app.route = .home }
                    .keyboardShortcut("1")
                Button("Get Docsets") { app.route = .catalog }
                    .keyboardShortcut("2")
            }
            CommandGroup(after: .toolbar) {
                Picker("Theme", selection: Binding(
                    get: { ThemeStore.shared.current.id },
                    set: { ThemeStore.shared.select(id: $0) }
                )) {
                    ForEach(Theme.all) { Text($0.name).tag($0.id) }
                }
                Divider()
                Button("Zoom In") { ReaderSettings.shared.zoom(by: 0.1) }
                    .keyboardShortcut("+")
                Button("Zoom Out") { ReaderSettings.shared.zoom(by: -0.1) }
                    .keyboardShortcut("-")
                Button("Actual Size") { ReaderSettings.shared.resetZoom() }
                    .keyboardShortcut("0")
                Divider()
            }
        }

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}
