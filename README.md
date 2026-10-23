# DocShelf

An offline documentation browser for macOS, in the spirit of Dash and Zeal. It uses the same docsets.

## Build & run

```bash
scripts/build-app.sh release --install # builds, copies to /Applications and launches
scripts/build-app.sh release --open    # builds build/DocShelf.app and launches it
swift scripts/make-icon.swift Resources/AppIcon.icns  # regenerate the app icon
swift run                              # quick debug run
.build/debug/DocShelf --selftest Bash  # headless end-to-end check (download → index → search → render)
.build/debug/DocShelf --features-test  # versions, tabs, split view, bookmarks, history
```

Requires macOS 26+. Only the Command Line Tools are needed. Full Xcode is not
(see `Support/ViewState.swift` for why `@ViewState` is used instead of `@State`).

## Look

Nine color themes (`UI/Theme.swift`): Shelf (default), Gruvbox Dark Hard, Gruvbox Light, Catppuccin Mocha and Latte,
Tokyo Night, Nord, Rosé Pine and Everforest. Switch in Settings (`⌘,`) or View → Theme. The app font is
CaskaydiaCove Nerd Font Mono (`UI/AppFont.swift`). Docs always keep their original colors. The only fix is for
Kapeli's Rust docset, which forces a white background that breaks rustdoc's and mdBook's dark themes.

## Updates

When the app starts, it refreshes the catalog if the cached copy is more than an hour old, and it checks again every 6 hours while open.
Installed docsets with a newer version are downloaded and swapped in automatically. A short "Updated X to Y" notice appears in the sidebar.
To turn this off or check right away, use the app menu: **Automatically Update Docsets** / **Check for Docset Updates** (`⇧⌘U`).
Test it with `.build/debug/DocShelf --autoupdate-test`.

## Where the docs come from

| Kind | Source |
|---|---|
| Official | [`Kapeli/feeds`](https://github.com/Kapeli/feeds), one XML per docset, downloaded as a single tarball; archives come from the `*.kapeli.com` mirrors |
| Community | `kapeli.com/feeds/zzz/user_contributed/build/index.json` |
| Cheatsheets | `kapeli.com/feeds/zzz/cheatsheets/cheat.json` |
| Metadata | `api.zealdocs.org/v1/docsets`, used only for titles, icons and sizes (its version info is stale) |

Everything is stored in `~/Library/Application Support/DocShelf/`.

## Layout

```
Sources/DocShelf/
  App/        entry point, AppModel (root state, navigation)
  Catalog/    feed parsing + merged catalog cache
  Downloads/  URLSession downloads with mirror fallback, tar extraction
  Library/    installed docsets, docSet.dsidx reader (searchIndex + Core Data layouts)
  Search/     in-memory fuzzy search across all docsets, `keyword:` scoping
  Viewer/     WKWebView + docshelf:// scheme handler (serves files from disk, blocks network)
  UI/         SwiftUI views (Liquid Glass)
```

## Shortcuts

- `⌘K`: search. Use `↑`/`↓` to move through results and `↩` to open one.
- Type `py:join` to search only the Python docset.
- `⌘T` / `⌘W`: new / close tab, `⌃Tab` / `⌃⇧Tab`: next / previous tab
- `⌘↩` / `⌥↩` on a search result: open in a new tab / split view. `⌘`-click links to open them in a new tab.
- `⌘\`: split view (two pages side by side)
- `⌘D`: bookmark the page. Bookmarks and recently viewed pages appear on Home.
- Backspace in the empty search field removes the language filter.
- The clock button on a catalog card installs a specific older version next to the latest one. Pinned versions are never auto-updated.
- `⌘[` / `⌘]`: back / forward
- `⌘+` / `⌘-` / `⌘0`: zoom
- `⌘1` / `⌘2`: Library / Get Docsets
