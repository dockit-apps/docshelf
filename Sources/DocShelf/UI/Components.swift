import SwiftUI

/// Docset icon on a soft rounded tile.
struct DocsetIconView: View {
    let image: NSImage?
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(ThemeStore.shared.current.surface.map { Color(hex: $0) } ?? Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
                )
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.18)
            } else {
                Image(systemName: "book.closed.fill")
                    .font(.app(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Colored letter badge for an entry type (Class, Method, Function…).
struct EntryTypeBadge: View {
    let type: String
    var size: CGFloat = 20

    var body: some View {
        let style = EntryStyle.style(for: type)
        Text(style.letter)
            .font(.app(size: size * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(style.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .help(type)
    }
}

enum EntryStyle {
    @MainActor
    static func style(for type: String) -> (letter: String, color: Color) {
        let (letter, swatch) = raw(for: type)
        return (letter, ThemeColors.swatch(swatch))
    }

    private static func raw(for type: String) -> (String, Swatch) {
        switch type.lowercased() {
        case "class": ("C", .purple)
        case "struct", "record": ("S", .teal)
        case "protocol", "interface", "trait": ("P", .indigo)
        case "enum", "enumeration": ("E", .yellow)
        case "method", "instance method", "class method": ("M", .blue)
        case "function", "func", "procedure", "builtin": ("ƒ", .cyan)
        case "property", "attribute", "field", "member", "instp": ("P", .orange)
        case "variable", "global", "parameter": ("V", .green)
        case "constant", "value", "define": ("K", .pink)
        case "module", "package", "namespace", "library", "framework", "mixin": ("M", .brown)
        case "type", "typedef", "alias", "union": ("T", .mint)
        case "macro", "directive", "annotation", "decorator": ("#", .red)
        case "event", "hook", "signal", "callback": ("E", .orange)
        case "operator": ("±", .gray)
        case "guide", "section", "sample", "category", "entry", "word", "tag", "element": ("¶", .gray)
        case "keyword", "command", "option", "setting", "style": ("K", .gray)
        default: (String(type.prefix(1)).uppercased(), .gray)
        }
    }
}

/// Circular determinate / indeterminate progress.
struct ProgressRing: View {
    let progress: Double?
    var size: CGFloat = 22
    @ViewState private var spin = false

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress.map { max(0.02, $0) } ?? 0.25)
                .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(progress == nil && spin ? 270 : -90))
                .animation(progress == nil ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .smooth, value: spin)
                .animation(.smooth, value: progress)
        }
        .frame(width: size, height: size)
        .onAppear { spin = true }
    }
}

/// Small capsule label.
struct Chip: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.app(.caption2).weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

/// Soft, slowly drifting mesh gradient used behind the home, catalog and reader screens.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = ThemeStore.shared.current.meshColors(dark: scheme == .dark)
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let t = Float(context.date.timeIntervalSinceReferenceDate)
            let d: Float = 0.06
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.5 + d * sin(t * 0.25), 0.5 + d * cos(t * 0.2)], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: colors
            )
        }
        .ignoresSafeArea()
    }

    static let systemLight: [Color] = [
        .init(red: 0.93, green: 0.95, blue: 1.0), .init(red: 0.96, green: 0.94, blue: 1.0), .init(red: 1.0, green: 0.95, blue: 0.93),
        .init(red: 0.92, green: 0.97, blue: 1.0), .white, .init(red: 0.97, green: 0.94, blue: 1.0),
        .init(red: 0.95, green: 0.98, blue: 0.96), .init(red: 0.95, green: 0.96, blue: 1.0), .init(red: 0.93, green: 0.94, blue: 1.0),
    ]

    static let systemDark: [Color] = [
        .init(red: 0.08, green: 0.09, blue: 0.16), .init(red: 0.12, green: 0.08, blue: 0.18), .init(red: 0.16, green: 0.09, blue: 0.12),
        .init(red: 0.06, green: 0.11, blue: 0.16), .init(red: 0.09, green: 0.09, blue: 0.12), .init(red: 0.11, green: 0.08, blue: 0.17),
        .init(red: 0.06, green: 0.12, blue: 0.11), .init(red: 0.08, green: 0.09, blue: 0.15), .init(red: 0.07, green: 0.08, blue: 0.14),
    ]
}

/// Bolds the first occurrence of `query` inside `text`.
@MainActor
func highlighted(_ text: String, query: String) -> AttributedString {
    var attributed = AttributedString(text)
    let needle = query.split(separator: ":").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? query
    if !needle.isEmpty, let range = attributed.range(of: needle, options: .caseInsensitive) {
        attributed[range].font = .app(.body).weight(.bold)
        attributed[range].foregroundColor = ThemeColors.swatch(.yellow)
    }
    return attributed
}
