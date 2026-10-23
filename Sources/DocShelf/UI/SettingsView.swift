import SwiftUI

/// Settings window (⌘,): theme picker, reading options and updates.
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = ReaderSettings.shared
        @Bindable var app = app
        let store = ThemeStore.shared
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("Theme", detail: "Colors for the whole app. Doc pages follow along when Match pages to theme is on.") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                        ForEach(Theme.all) { theme in
                            ThemeCard(theme: theme, isSelected: store.current == theme) {
                                withAnimation(.smooth(duration: 0.3)) { store.current = theme }
                            }
                        }
                    }
                }

                section("Reading", detail: nil) {
                    SettingToggle(
                        title: "Match pages to theme",
                        detail: "Recolors light docs into the theme's colors. Images keep their real colors, and docs with their own dark mode are left alone.",
                        isOn: $settings.themePages
                    )
                    SettingToggle(
                        title: "Polished styling",
                        detail: "Smoother type, the app font for code and rounded code blocks, without changing each docset's own design.",
                        isOn: $settings.enhancedStyling
                    )
                    SettingToggle(
                        title: "Show rustdoc sidebar",
                        detail: "Rustdoc's own left sidebar in Rust crates and the standard library.",
                        isOn: $settings.showRustdocSidebar
                    )
                }

                section("Updates", detail: nil) {
                    SettingToggle(
                        title: "Update docsets automatically",
                        detail: "Checks on launch and every 6 hours, then downloads newer versions of installed docsets and rebuilds Rust crates.",
                        isOn: $app.autoUpdate
                    )
                }
            }
            .padding(26)
        }
        .frame(width: 680, height: 640)
        .themed(store.current)
        .background(ThemeColors.deep)
    }

    private func section<Content: View>(_ title: String, detail: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(.title2).weight(.bold))
                if let detail {
                    Text(detail).font(.app(.callout)).foregroundStyle(.secondary)
                }
            }
            content()
        }
    }
}

private struct SettingToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .padding(12)
        .cardSurface(cornerRadius: 12)
    }
}

/// A miniature app window drawn in the theme's own colors.
private struct ThemeCard: View {
    let theme: Theme
    let isSelected: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                preview
                    .frame(height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color(hex: theme.border), lineWidth: 1)
                    )
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(theme.name).font(.app(.callout).weight(.semibold))
                        Text(theme.subtitle).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(ThemeColors.accent)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(hovering || isSelected ? ThemeColors.raised : ThemeColors.base)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? ThemeColors.accent : ThemeColors.border, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: hovering)
        .animation(.snappy(duration: 0.18), value: isSelected)
    }

    private var preview: some View {
        let p = theme.palette
        let swatches = [p.red, p.orange, p.yellow, p.green, p.aqua, p.blue, p.purple].map(Color.init(hex:))
        let text = Color(hex: theme.text)
        return HStack(spacing: 0) {
            // Sidebar: search pill and result rows.
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(Color(hex: theme.raised)).frame(height: 9)
                ForEach(0..<4, id: \.self) { i in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(swatches[(i * 2) % swatches.count]).frame(width: 7, height: 7)
                        Capsule().fill(text.opacity(i == 1 ? 0.85 : 0.35)).frame(width: i == 1 ? 34 : 28, height: 4)
                    }
                    .padding(3)
                    .background(i == 1 ? Color(hex: theme.accent).opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 3))
                }
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(width: 70)
            .background(Color(hex: theme.deep))

            // Page: heading, text, code block, palette.
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(text).frame(width: 60, height: 6)
                Capsule().fill(text.opacity(0.45)).frame(width: 80, height: 3.5)
                Capsule().fill(text.opacity(0.45)).frame(width: 66, height: 3.5)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: theme.raised))
                    .frame(height: 20)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 3) {
                            Capsule().fill(swatches[6]).frame(width: 14, height: 3)
                            Capsule().fill(swatches[3]).frame(width: 22, height: 3)
                            Capsule().fill(swatches[1]).frame(width: 10, height: 3)
                        }
                        .padding(.leading, 6)
                    }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    ForEach(swatches.indices, id: \.self) { i in
                        Circle().fill(swatches[i]).frame(width: 7, height: 7)
                    }
                    Spacer(minLength: 0)
                    Capsule().fill(Color(hex: theme.accent)).frame(width: 18, height: 7)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: theme.paper))
        }
    }
}
