import Foundation
import Observation

/// The reader's tabs, plus an optional second pane for side-by-side reading.
@Observable
@MainActor
final class ReaderTabs {
    private(set) var tabs: [ReaderModel] = []
    /// Tab shown in the left (or only) pane.
    private(set) var primaryID: UUID
    /// Tab shown in the right pane when split view is on.
    private(set) var secondaryID: UUID?
    /// Pane that receives "open" actions and toolbar commands.
    private(set) var focusedID: UUID

    @ObservationIgnored private let library: DocsetLibrary
    /// Called whenever a tab finishes loading a page.
    @ObservationIgnored var onPageLoaded: ((PageRef) -> Void)?

    init(library: DocsetLibrary) {
        self.library = library
        let first = ReaderModel(library: library)
        tabs = [first]
        primaryID = first.id
        focusedID = first.id
        wire(first)
        ReaderSettings.shared.onChange = { [weak self] in self?.tabs.forEach { $0.applySettings() } }
    }

    var current: ReaderModel { tab(focusedID) ?? tabs[0] }
    var primary: ReaderModel { tab(primaryID) ?? tabs[0] }
    var secondary: ReaderModel? { secondaryID.flatMap(tab) }
    var isSplit: Bool { secondary != nil }

    func tab(_ id: UUID) -> ReaderModel? { tabs.first { $0.id == id } }
    func isVisible(_ tab: ReaderModel) -> Bool { tab.id == primaryID || tab.id == secondaryID }

    // MARK: Tabs

    /// Creates a tab right after the focused one and shows it in the focused pane.
    @discardableResult
    func newTab() -> ReaderModel {
        let tab = ReaderModel(library: library)
        wire(tab)
        let index = (tabs.firstIndex { $0.id == focusedID } ?? tabs.count - 1) + 1
        tabs.insert(tab, at: min(index, tabs.count))
        show(tab)
        return tab
    }

    func openInNewTab(_ url: URL) {
        newTab().load(url)
    }

    /// Shows `tab` in the focused pane.
    func show(_ tab: ReaderModel) {
        if tab.id == secondaryID || tab.id == primaryID {
            focusedID = tab.id
            return
        }
        if secondaryID != nil && focusedID == secondaryID {
            secondaryID = tab.id
        } else {
            primaryID = tab.id
        }
        focusedID = tab.id
    }

    /// Closes a tab. Returns false when it was the last one (its page is cleared instead).
    @discardableResult
    func close(_ tab: ReaderModel) -> Bool {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == tab.id }) else {
            tab.clear()
            return false
        }
        tabs.remove(at: index)
        let neighbor = tabs[min(index, tabs.count - 1)]
        if secondaryID == tab.id {
            secondaryID = nil
            focusedID = primaryID
        } else if primaryID == tab.id {
            if let secondaryID, tabs.count == 1 || neighbor.id == secondaryID {
                // Collapse split: the right pane becomes the only pane.
                primaryID = secondaryID
                self.secondaryID = nil
            } else {
                primaryID = neighbor.id
            }
            focusedID = primaryID
        }
        if self.tab(focusedID) == nil { focusedID = primaryID }
        return true
    }

    func selectNext(_ step: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == focusedID }) else { return }
        show(tabs[(index + step + tabs.count) % tabs.count])
    }

    // MARK: Split view

    /// Toggles a second pane. Opening it shows the next tab, or a copy of the current page.
    func toggleSplit() {
        if secondaryID != nil {
            focusedID = primaryID
            secondaryID = nil
            return
        }
        let other = tabs.first { $0.id != primaryID } ?? {
            let tab = ReaderModel(library: library)
            wire(tab)
            tabs.append(tab)
            if let url = primary.currentURL { tab.load(url) }
            return tab
        }()
        secondaryID = other.id
        focusedID = other.id
    }

    /// Opens `url` in the other pane, turning split view on if needed.
    func openInSplit(_ url: URL) {
        if secondaryID == nil {
            let tab = ReaderModel(library: library)
            wire(tab)
            tabs.append(tab)
            secondaryID = tab.id
            focusedID = tab.id
            tab.load(url)
        } else {
            let other = focusedID == primaryID ? secondary! : primary
            focusedID = other.id
            other.load(url)
        }
    }

    func focus(_ tab: ReaderModel) {
        if isVisible(tab) { focusedID = tab.id }
    }

    private func wire(_ tab: ReaderModel) {
        tab.onOpenInNewTab = { [weak self] url in self?.openInNewTab(url) }
        tab.onFocus = { [weak self, weak tab] in if let tab { self?.focus(tab) } }
        tab.onPageLoaded = { [weak self] page in self?.onPageLoaded?(page) }
    }
}
