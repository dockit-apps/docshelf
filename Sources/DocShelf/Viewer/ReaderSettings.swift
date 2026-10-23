import AppKit
import Observation

/// Reading options shared by every tab (persisted).
@Observable
@MainActor
final class ReaderSettings {
    static let shared = ReaderSettings()

    var showOutline = UserDefaults.standard.object(forKey: "reader.showOutline") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOutline, forKey: "reader.showOutline") }
    }
    var enhancedStyling = UserDefaults.standard.object(forKey: "reader.enhanced") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enhancedStyling, forKey: "reader.enhanced"); onChange?() }
    }
    /// Recolor light doc pages to the theme.
    var themePages = UserDefaults.standard.object(forKey: "reader.themePages") as? Bool ?? true {
        didSet { UserDefaults.standard.set(themePages, forKey: "reader.themePages"); onChange?() }
    }
    /// Rustdoc's own left sidebar (crate docs and the Rust standard library). Hidden by default.
    var showRustdocSidebar = UserDefaults.standard.object(forKey: "reader.rustdocSidebar") as? Bool ?? false {
        didSet { UserDefaults.standard.set(showRustdocSidebar, forKey: "reader.rustdocSidebar"); onChange?() }
    }
    private(set) var zoom: CGFloat = UserDefaults.standard.object(forKey: "reader.zoom") as? CGFloat ?? 1

    /// Called when styling or zoom changes, so open tabs can re-apply.
    @ObservationIgnored var onChange: (() -> Void)?

    private init() {}

    func zoom(by delta: CGFloat) { setZoom(zoom + delta) }
    func resetZoom() { setZoom(1) }

    private func setZoom(_ value: CGFloat) {
        zoom = max(0.5, min(3, (value * 10).rounded() / 10))
        UserDefaults.standard.set(zoom, forKey: "reader.zoom")
        onChange?()
    }
}
