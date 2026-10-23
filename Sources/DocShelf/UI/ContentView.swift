import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let theme = ThemeStore.shared.current
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 270, ideal: 320, max: 460)
        } detail: {
            ZStack {
                switch app.route {
                case .home: HomeView().transition(.opacity)
                case .catalog: CatalogView().transition(.opacity)
                case .reader: ReaderView()
                }
            }
            .animation(.smooth(duration: 0.25), value: app.route)
        }
        .themed(theme)
    }
}

extension View {
    /// Applies the theme's appearance, accent, font, text color and window background.
    func themed(_ theme: Theme) -> some View {
        self
            .preferredColorScheme(theme.scheme)
            .tint(theme.accentColor)
            .font(.app(.body))
            .animation(.smooth(duration: 0.35), value: theme.id)
            .foregroundStyle(theme.textColor)
            .containerBackground(Color(hex: theme.deep), for: .window)
            .toolbarBackground(Color(hex: theme.deep), for: .windowToolbar)
    }
}
