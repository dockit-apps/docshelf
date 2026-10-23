import AppKit
import SwiftUI

/// A per-docset accent color so a language is recognisable at a glance. The raw hue comes
/// from the language's brand color or its icon, then snaps to the nearest Gruvbox color
/// (Python/Go → blue, Rust → red, Spring → green…) so everything matches the theme.
@MainActor
enum DocsetPalette {
    private static var cache: [String: Color] = [:]

    static func color(for id: String, icon: NSImage?) -> Color {
        // Keyed by theme too: colors snap to the current theme's palette.
        let key = ThemeStore.shared.current.id + "|" + id
        if let cached = cache[key] { return cached }
        let raw = brandColor(for: id)
            ?? icon.flatMap(dominantColor).map(Color.init(nsColor:))
            ?? fallback(for: id)
        let color = snapToTheme(raw)
        cache[key] = color
        return color
    }

    /// Official colors for common languages, where an icon's dominant hue would mislead
    /// (Python's logo is half yellow, Rust's is gray).
    private static let brand: [String: UInt32] = [
        "python": 0x3776AB, "rust": 0xCE422B, "go": 0x00ADD8, "javascript": 0xD4B106, "typescript": 0x3178C6,
        "swift": 0xF05138, "java": 0xE76F00, "kotlin": 0x7F52FF, "ruby": 0xCC342D, "ruby_on_rails": 0xCC0000,
        "php": 0x777BB4, "c": 0x5C6BC0, "c++": 0x00599C, "cpp": 0x00599C, "c#": 0x9B4F96, "net_framework": 0x512BD4,
        "react": 0x149ECA, "nodejs": 0x5FA04E, "html": 0xE34F26, "css": 0x1572B6, "bash": 0x4EAA25,
        "docker": 0x2496ED, "git": 0xF05032, "postgresql": 0x336791, "mysql": 0x4479A1, "sqlite": 0x0F80CC,
        "mongodb": 0x47A248, "redis": 0xDC382D, "vuejs": 0x42B883, "angular": 0xDD0031, "django": 0x2BA977,
        "flask": 0x3BABC3, "spring_framework": 0x6DB33F, "laravel": 0xFF2D20, "dart": 0x0175C2, "flutter": 0x02569B,
        "elixir": 0x6E4A7E, "haskell": 0x5D4F85, "lua": 0x4E5AC8, "scala": 0xDC322F, "r": 0x276DC3,
        "perl": 0x39457E, "kubernetes": 0x326CE5, "terraform": 0x7B42BC, "svelte": 0xFF3E00, "tailwindcss": 0x06B6D4,
        "bootstrap": 0x7952B3, "jquery": 0x0769AD, "qt": 0x41CD52, "nginx": 0x009639, "ansible": 0xEE0000,
        "numpy": 0x4D77CF, "pandas": 0x150458, "pytorch": 0xEE4C2C, "tensorflow": 0xFF6F00, "zig": 0xF7A41D,
        "ocaml": 0xEC6813, "erlang": 0xA90533, "clojure": 0x5881D8, "julia": 0x9558B2, "vim": 0x019733,
        "emacs_lisp": 0x7F5AB6, "express": 0x6E6E6E, "nextjs": 0x5E5E5E, "sass": 0xCC6699, "less": 0x1D365D,
    ]

    private static func brandColor(for id: String) -> Color? {
        var key = id.lowercased()
        for suffix in ["_contrib", "_cheatsheet"] where key.hasSuffix(suffix) {
            key.removeLast(suffix.count)
        }
        let hex = brand[key] ?? brand.first { key.hasPrefix($0.key + "_") }?.value
        return hex.map {
            Color(red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255, blue: Double($0 & 0xFF) / 255)
        }
    }

    /// Nominal hue (degrees) of each palette color; a raw color takes the closest one.
    private static let anchors: [(hue: Double, swatch: Swatch)] = [
        (0, .red), (28, .orange), (48, .yellow), (75, .green), (130, .aqua), (205, .blue), (290, .purple), (360, .red),
    ]

    private static func snapToTheme(_ color: Color) -> Color {
        let theme = ThemeStore.shared.current
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return color }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        if s < 0.15 { return theme.color(.gray) }
        let hue = Double(h) * 360
        let nearest = anchors.min { abs($0.hue - hue) < abs($1.hue - hue) }!
        return theme.color(nearest.swatch)
    }

    private static func fallback(for id: String) -> Color {
        var hash: UInt64 = 5381
        for byte in id.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.78)
    }

    private static func dominantColor(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Hue histogram weighted by saturation × brightness; average the winning bucket.
        let bucketCount = 12
        var weight = [CGFloat](repeating: 0, count: bucketCount)
        var opaque: CGFloat = 0
        var sums = [(h: CGFloat, s: CGFloat, b: CGFloat)](repeating: (0, 0, 0), count: bucketCount)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = CGFloat(pixels[i + 3]) / 255
            guard a > 0.5 else { continue }
            opaque += 1
            let color = NSColor(
                srgbRed: CGFloat(pixels[i]) / 255 / a,
                green: CGFloat(pixels[i + 1]) / 255 / a,
                blue: CGFloat(pixels[i + 2]) / 255 / a,
                alpha: 1
            )
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            guard s > 0.25, b > 0.25 else { continue }
            let bucket = min(Int(h * CGFloat(bucketCount)), bucketCount - 1)
            let w = s * b
            weight[bucket] += w
            sums[bucket].h += h * w
            sums[bucket].s += s * w
            sums[bucket].b += b * w
        }
        // Mostly gray icons get the id-based fallback instead of a muddy tint.
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }),
              weight[best] > max(1, opaque * 0.06) else { return nil }
        let w = weight[best]
        return NSColor(
            hue: sums[best].h / w,
            saturation: max(sums[best].s / w, 0.55),
            brightness: min(max(sums[best].b / w, 0.6), 0.88),
            alpha: 1
        )
    }
}

extension AppModel {
    func color(forDocsetID id: String) -> Color {
        // Pinned versions share their language's color.
        DocsetPalette.color(for: library.docset(id: id)?.catalogName ?? id, icon: icon(forDocsetID: id))
    }
}
